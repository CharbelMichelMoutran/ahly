// The browser version of ios/Elder's voice loop: listen, transcribe, ask Claude, speak the reply sentence by
// sentence, listen again. Same server functions (stt, chat, tts, see) as the iPhone app.
import { ANON_KEY, elderSession, HttpError, PROJECT_URL } from "../lib/supabase";

export type ChatMessage = { role: "user" | "assistant"; content: string };
export type Phase = "idle" | "listening" | "thinking" | "speaking";
export type ReplyEvent = { text: string } | { action: { name: string; input: Record<string, string> } };
export type ReplySource = (messages: ChatMessage[]) => AsyncGenerator<ReplyEvent>;

// ---------- Server calls ----------

export async function transcribe(audio: Blob): Promise<string> {
  const form = new FormData();
  const ext = audio.type.includes("mp4") ? "m4a" : audio.type.includes("ogg") ? "ogg" : "webm";
  form.append("audio", audio, `utterance.${ext}`);
  const headers = await elderSession.headers();
  delete headers["Content-Type"]; // the browser sets the multipart boundary
  const response = await fetch(`${PROJECT_URL}/functions/v1/stt`, { method: "POST", headers, body: form });
  if (!response.ok) throw new Error(`stt ${response.status}`);
  return ((await response.json()).text as string) ?? "";
}

/// ElevenLabs allows only a few requests at once on this plan, so at most three run together and a rate-limited
/// one is tried again shortly after.
const MAX_SPEECH = 3;
let speaking = 0;
const waiting: (() => void)[] = [];

export async function speech(text: string, signal?: AbortSignal): Promise<ArrayBuffer> {
  while (speaking >= MAX_SPEECH) await new Promise<void>((resolve) => waiting.push(resolve));
  speaking++;
  try {
    for (let attempt = 0; ; attempt++) {
      try {
        return await (await elderSession.function("tts", { text }, { signal })).arrayBuffer();
      } catch (e) {
        if (!(e instanceof HttpError && e.status === 429) || attempt >= 2 || signal?.aborted) throw e;
        await new Promise((r) => setTimeout(r, 400 * (attempt + 1)));
      }
    }
  } finally {
    speaking--;
    waiting.shift()?.();
  }
}

/// Wakes the functions a conversation uses, so the first reply does not wait for them to start. Each answers
/// a GET at once with "Method not allowed", which is enough. Same as the iPhone app's warm-up.
export function warmUp() {
  // The gateway turns away requests without a key before the function starts, so the public key goes along.
  const headers = { apikey: ANON_KEY, Authorization: `Bearer ${ANON_KEY}` };
  for (const name of ["stt", "chat", "tts"]) fetch(`${PROJECT_URL}/functions/v1/${name}`, { headers }).catch(() => {});
}

/// The browser's local date and time, so Claude knows what "tomorrow at 8" means. Same format as the iPhone.
export function localNow(): string {
  const d = new Date();
  const weekday = d.toLocaleDateString("en-US", { weekday: "long" });
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${weekday} ${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())} (${Intl.DateTimeFormat().resolvedOptions().timeZone})`;
}

/// Streams Claude's reply from the chat function as text chunks, then the abilities Claude used.
/// `platform: "web"` tells the server to leave out the abilities a browser cannot run.
export async function* chatReplies(messages: ChatMessage[], signal?: AbortSignal): AsyncGenerator<ReplyEvent> {
  const d = new Date();
  const today = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  const response = await elderSession.function("chat", { messages, now: localNow(), today, platform: "web" }, { signal });
  const reader = response.body!.pipeThrough(new TextDecoderStream()).getReader();
  let buffer = "";
  while (true) {
    const { value, done } = await reader.read();
    if (done) return;
    buffer += value;
    let newline: number;
    while ((newline = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, newline).trim();
      buffer = buffer.slice(newline + 1);
      if (!line.startsWith("data: ")) continue;
      const event = JSON.parse(line.slice(6));
      if (event.error) throw new Error(event.error);
      if (event.text) yield { text: event.text };
      if (event.action) yield { action: event.action };
      if (event.done) return;
    }
  }
}

/// Asks Claude about a camera photo. `history` is what was said at the camera before this question.
export async function see(question: string, jpeg: string, history: ChatMessage[]): Promise<string> {
  return (await (await elderSession.function("see", { question, jpeg, history })).json()).answer;
}

// ---------- Microphone ----------

/// Add ?debug to the address to log microphone levels while tuning speech detection on a new device.
const DEBUG = new URLSearchParams(location.search).has("debug");

/// Records one turn and stops by itself when the person goes quiet. Loudness is judged against the room's own
/// noise floor, since browsers and microphones differ far more than iPhones do.
export class Mic {
  private stream: MediaStream | null = null;
  private analyser: AnalyserNode | null = null;
  private floor = -60; // running estimate of the room's quiet level, in dB

  // Same timings as ios/Elder/Recorder.swift.
  private readonly silenceToStop = 1200;
  private readonly waitForSpeech = 8000;
  private readonly maxLength = 30_000;
  private readonly interruptSamples = 3; // of 100 ms

  async open(context: AudioContext) {
    if (this.stream) return;
    this.stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 },
    });
    this.analyser = context.createAnalyser();
    this.analyser.fftSize = 2048;
    context.createMediaStreamSource(this.stream).connect(this.analyser);
  }

  close() {
    this.stream?.getTracks().forEach((t) => t.stop());
    this.stream = null;
    this.analyser = null;
  }

  private level(): number {
    const data = new Float32Array(this.analyser!.fftSize);
    this.analyser!.getFloatTimeDomainData(data);
    let sum = 0;
    for (const v of data) sum += v * v;
    return 10 * Math.log10(sum / data.length + 1e-10);
  }

  /// Follows the quiet level quickly downward and slowly upward, so speech never raises it much.
  private track(level: number) {
    this.floor = level < this.floor ? level : this.floor + (level - this.floor) * 0.01;
    this.floor = Math.max(-80, Math.min(this.floor, -30));
  }

  /// Returns the recorded audio, or null when the person said nothing before the wait ran out.
  /// While `speaking()` is true (Ahly is talking) it only listens for the person cutting in, then calls `onInterrupt`.
  async recordTurn(signal: AbortSignal, speaking: () => boolean = () => false, onInterrupt?: () => void): Promise<Blob | null> {
    if (!this.stream) throw new Error("microphone is not open");
    const mime = ["audio/webm;codecs=opus", "audio/mp4", "audio/ogg;codecs=opus"].find((t) => MediaRecorder.isTypeSupported(t)) ?? "";
    let recorder = new MediaRecorder(this.stream, mime ? { mimeType: mime } : undefined);
    let chunks: Blob[] = [];
    const start = () => {
      chunks = [];
      recorder = new MediaRecorder(this.stream!, mime ? { mimeType: mime } : undefined);
      recorder.ondataavailable = (e) => e.data.size && chunks.push(e.data);
      recorder.start();
    };
    const finish = () =>
      new Promise<Blob>((resolve) => {
        recorder.onstop = () => resolve(new Blob(chunks, { type: recorder.mimeType }));
        recorder.stop();
      });

    let heard = false;
    let wasSpeaking = false;
    let loud = 0;
    let started = Date.now();
    let quietSince: number | null = null;
    let peak = -100;
    if (!speaking()) start();

    try {
      while (!signal.aborted) {
        await new Promise((r) => setTimeout(r, 100));
        const level = this.level();
        const now = Date.now();
        if (DEBUG) console.debug(`mic ${level.toFixed(0)} dB, floor ${this.floor.toFixed(0)}, heard ${heard}, speaking ${speaking()}`);

        if (!heard && speaking()) {
          // Ahly is talking: only louder, sustained sound counts, so the echo of its own voice does not.
          wasSpeaking = true;
          loud = level > this.floor + 28 ? loud + 1 : 0;
          if (loud >= this.interruptSamples) {
            heard = true;
            start();
            onInterrupt?.();
          }
          started = now;
          continue;
        }
        if (wasSpeaking && !heard) {
          // Ahly just finished without being cut off. Start a clean recording so its voice is not transcribed.
          wasSpeaking = false;
          start();
          started = now;
          continue;
        }

        // Quiet means well below this turn's loudest moment, or close to the room's floor, whichever is higher.
        const speechLevel = Math.max(this.floor + 15, -55);
        if (heard) peak = Math.max(peak, level);
        if (level > speechLevel) {
          heard = true;
          peak = Math.max(peak, level);
          quietSince = null;
        } else {
          if (!heard) this.track(level);
          if (heard && level < Math.max(this.floor + 9, peak - 25)) {
            quietSince ??= now;
            if (now - quietSince >= this.silenceToStop) return await finish();
          }
        }
        if (!heard && now - started >= this.waitForSpeech) return null;
        if (now - started >= this.maxLength) return heard ? await finish() : null;
      }
      return null;
    } finally {
      if (recorder.state === "recording") recorder.stop();
    }
  }
}

// ---------- Speaker ----------

/// Plays MP3 clips in order through one AudioContext, which the first tap unlocks (Safari needs that).
export class Speaker {
  private source: AudioBufferSourceNode | null = null;
  private context: AudioContext;
  constructor(context: AudioContext) {
    this.context = context;
  }

  async play(mp3: ArrayBuffer): Promise<void> {
    const buffer = await this.context.decodeAudioData(mp3);
    await new Promise<void>((resolve) => {
      const source = this.context.createBufferSource();
      source.buffer = buffer;
      source.connect(this.context.destination);
      source.onended = () => resolve();
      this.source = source;
      source.start();
    });
    this.source = null;
  }

  stop() {
    try {
      this.source?.stop();
    } catch {
      // already stopped
    }
    this.source = null;
  }
}

// ---------- Sentences ----------

const ABBREVIATIONS = new Set(["dr", "mr", "mrs", "ms", "st", "ave", "rd", "blvd", "jr", "sr", "vs", "etc", "mt", "ft", "apt", "no", "a.m", "p.m", "e.g", "i.e", "u.s", "inc", "co"]);

function isAbbreviation(before: string): boolean {
  const word = (before.trim().split(/\s+/).pop() ?? "").replace(/^[^\w.]+|[^\w.]+$/g, "");
  return ABBREVIATIONS.has(word.toLowerCase()) || /^[A-Z]$/.test(word);
}

/// Where the first complete sentence ends, so speech can start before the reply is done. Same rules as the
/// iPhone: a full stop counts only once a space follows it, and the first piece may be cut at a comma.
export function sentenceEnd(text: string, eager = false): number | null {
  for (let i = 0; i < text.length; i++) {
    if (text[i] === "\n") return i;
    if (".!?؟…".includes(text[i])) {
      if (i + 1 >= text.length) return null;
      if (/\s/.test(text[i + 1]) && !isAbbreviation(text.slice(0, i))) return i;
    }
  }
  const comma = /[,،]/;
  if (eager) {
    const first = text.search(comma);
    if (first >= 20) return first;
  }
  if (text.length > 80) {
    for (let i = text.length - 1; i >= 0; i--) if (comma.test(text[i])) return i;
  }
  return null;
}

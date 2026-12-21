import { chatReplies, Mic, sentenceEnd, Speaker, speech, transcribe, type ChatMessage, type Phase, type ReplyEvent, type ReplySource } from "./voice";

/// Runs an ability Claude used and returns the result Claude hears next, or null when the conversation ends
/// there (an emergency call, for example).
export type ActionHandler = (name: string, input: Record<string, string>) => Promise<string | null>;

/// The voice loop, ported from ios/Elder/Conversation.swift without the early-reply guess: each reply is spoken
/// while the mic already listens, so the person can cut in at any time. Silence ends the conversation.
export class Conversation {
  phase: Phase = "idle";
  caption = "";
  error: string | null = null;
  onChange: () => void = () => {};
  onAction: ActionHandler = async () => null;
  /// Where replies come from: the chat by default, the camera while the camera screen is open.
  replySource: ReplySource = (messages) => chatReplies(messages, this.abort?.signal);

  private history: ChatMessage[] = [];
  private context: AudioContext | null = null;
  private mic = new Mic();
  private speaker: Speaker | null = null;
  private abort: AbortController | null = null;
  private interrupted = false;
  private ahlysTurn = false;
  private clipCache = new Map<string, Promise<ArrayBuffer | null>>();

  private set(phase: Phase) {
    this.phase = phase;
    this.onChange();
  }

  /// Must run inside a tap: browsers only allow sound and the microphone after one.
  async unlock(): Promise<boolean> {
    try {
      this.context ??= new AudioContext();
      await this.context.resume();
      this.speaker ??= new Speaker(this.context);
      await this.mic.open(this.context);
      this.error = null;
      return true;
    } catch (e) {
      this.error = e instanceof DOMException && e.name === "NotAllowedError"
        ? "Ahly needs the microphone. Allow it in the browser's address bar, then try again."
        : "The microphone could not be opened on this device.";
      this.onChange();
      return false;
    }
  }

  /// Downloads the voice for a fixed line ahead of time, so Ahly answers the tap at once.
  prepare(line: string) {
    for (const piece of pieces(line)) {
      if (!this.clipCache.has(piece)) this.clipCache.set(piece, speech(piece).catch(() => null));
    }
  }

  /// Starts with a fixed opening line (or stops whatever is going on and restarts with it), keeping the history.
  async start(opening: string, event = "[pressed the talk button]") {
    this.stop();
    if (!(await this.unlock())) return;
    const abort = new AbortController();
    this.abort = abort;
    const line: ReplySource = async function* () {
      yield { text: opening };
    };
    try {
      let utterance = await this.respond(event, abort.signal, line);
      while (!abort.signal.aborted) {
        if (!utterance) break; // silence ends the conversation
        this.set("thinking");
        let text: string;
        try {
          text = (await transcribe(utterance)).trim();
        } catch (e) {
          this.report(e);
          utterance = await this.listen(abort.signal);
          continue;
        }
        if (abort.signal.aborted) break;
        if (!text) {
          utterance = await this.listen(abort.signal);
          continue;
        }
        this.caption = text;
        utterance = await this.respond(text, abort.signal);
      }
    } finally {
      if (this.abort === abort) {
        this.abort = null;
        this.set("idle");
      }
    }
  }

  stop() {
    this.abort?.abort();
    this.abort = null;
    this.speaker?.stop();
    if (this.phase !== "idle") this.set("idle");
  }

  /// Turns the microphone off completely, for when the page goes away.
  shutdown() {
    this.stop();
    this.mic.close();
  }

  private async listen(signal: AbortSignal): Promise<Blob | null> {
    this.set("listening");
    try {
      return await this.mic.recordTurn(signal);
    } catch {
      return null;
    }
  }

  /// Says Claude's reply while listening for the person. If they start talking, Ahly stops at once.
  /// Returns what the person says next.
  private async respond(userText: string, signal: AbortSignal, source?: ReplySource): Promise<Blob | null> {
    this.history.push({ role: "user", content: userText });
    this.set("thinking");
    this.interrupted = false;
    this.ahlysTurn = true;

    // Its own abort, so an ability that takes over can end this listener without ending the conversation.
    const listen = new AbortController();
    signal.addEventListener("abort", () => listen.abort(), { once: true });
    const listening = this.mic
      .recordTurn(listen.signal, () => this.ahlysTurn, () => this.interrupt())
      .catch(() => null);

    // Each finished sentence starts its speech request at once; playback keeps sentence order.
    const clips: Promise<ArrayBuffer | null>[] = [];
    let wake: (() => void) | null = null;
    let streamDone = false;
    const playback = (async () => {
      for (let i = 0; ; i++) {
        while (i >= clips.length && !streamDone) await new Promise<void>((r) => (wake = r));
        if (i >= clips.length) return;
        const audio = await clips[i];
        if (this.interrupted || signal.aborted || !audio) continue;
        this.set("speaking");
        await this.speaker!.play(audio).catch(() => {});
      }
    })();
    const speak = (sentence: string) => {
      sentence = sentence.trim();
      if (!sentence || this.interrupted) return;
      const cached = this.clipCache.get(sentence);
      this.clipCache.delete(sentence);
      // A clip that failed to download ahead of time is asked for again rather than skipped.
      const fresh = () => speech(sentence, signal).catch(() => null);
      clips.push(cached ? cached.then((audio) => audio ?? fresh()) : fresh());
      wake?.();
    };

    let reply = "";
    let pending = "";
    const done: string[] = []; // abilities used, noted in the history so Claude does not offer them again
    const actions: { name: string; input: Record<string, string> }[] = [];
    try {
      for await (const event of (source ?? this.replySource)(this.history) as AsyncGenerator<ReplyEvent>) {
        if (this.interrupted || signal.aborted) break;
        if ("action" in event) {
          const { name, input } = event.action;
          if (name === "tell_family") done.push("[used tell_family: the family was sent an urgent alert]");
          else if (name === "call_red_cross") done.push("[used call_red_cross: the page is offering to call 911, and the family was alerted]");
          else done.push(`[used ${name}: ${Object.entries(input).map(([k, v]) => `${k}: ${v}`).sort().join("; ")}]`);
          actions.push(event.action);
          continue;
        }
        reply += event.text;
        pending += event.text;
        this.caption = reply;
        let end: number | null;
        while ((end = sentenceEnd(pending, reply === pending)) !== null) {
          speak(pending.slice(0, end + 1));
          pending = pending.slice(end + 1);
        }
      }
      speak(pending);
      if (!reply && done.some((d) => d.includes("tell_family"))) {
        // Claude should say this itself; if it stayed silent, the person still hears that help is on the way.
        reply = "I've let your family know.";
        speak(reply);
      }
      // Claude knows when it was cut off, so it does not repeat itself or carry on as if it was heard.
      let said = this.interrupted ? `${reply} [the person interrupted you here]` : reply;
      if (done.length) said += " " + done.join(" ");
      this.history.push({ role: "assistant", content: said.trim() });
    } catch (e) {
      this.history.pop();
      if (!signal.aborted) this.report(e);
    }
    streamDone = true;
    (wake as (() => void) | null)?.();
    await playback;
    if (signal.aborted) return null;

    for (const { name, input } of actions) {
      if (this.interrupted || name === "tell_family") continue;
      // The page runs the ability, then Claude hears the result and says what happened.
      listen.abort();
      this.ahlysTurn = false;
      this.set("thinking");
      const result = await this.onAction(name, input);
      if (result === null) {
        this.stop();
        return null;
      }
      return this.respond(result, signal);
    }

    this.ahlysTurn = false;
    this.set("listening");
    return listening;
  }

  private interrupt() {
    this.interrupted = true;
    this.speaker?.stop();
    this.set("listening");
  }

  private report(e: unknown) {
    console.error("Conversation error:", e);
    this.error = e instanceof Error ? e.message : String(e);
    this.onChange();
  }
}

/// Cuts a fixed line into the same pieces the reply path speaks, so prepared clips are found again.
function pieces(line: string): string[] {
  const out: string[] = [];
  let pending = line;
  let first = true;
  let end: number | null;
  while ((end = sentenceEnd(pending, first)) !== null) {
    out.push(pending.slice(0, end + 1).trim());
    pending = pending.slice(end + 1);
    first = false;
  }
  out.push(pending.trim());
  return out.filter(Boolean);
}

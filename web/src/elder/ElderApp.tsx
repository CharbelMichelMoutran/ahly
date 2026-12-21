import { useEffect, useMemo, useReducer, useRef, useState } from "react";
import { Camera, Check, Mic, Phone, Smartphone, Square } from "lucide-react";
import { elderSession } from "../lib/supabase";
import { Abilities, type ActionCard } from "./abilities";
import { Conversation } from "./conversation";
import { see, warmUp, type ChatMessage, type Phase, type ReplySource } from "./voice";

const NAME_KEY = "ahly.elder.name";
const CAMERA_QUESTION = "What would you like to show me?";
const CAMERA_EVENT = "[opened the camera]";

function storedName(): string {
  try {
    return localStorage.getItem(NAME_KEY) ?? "";
  } catch {
    return "";
  }
}

function title(phase: Phase, idle: string): string {
  return { idle, listening: "I'm listening…", thinking: "One moment…", speaking: "Talking…" }[phase];
}

/// Ahly, the elder app: a port of ios/Elder's home screen and "Show me" camera (design/DESIGN.md).
/// `onInvite` gets a family invite code once she is set up, so the split-screen demo can link the family side.
export default function ElderApp({ onInvite }: { onInvite?: (code: string) => void }) {
  const [name, setName] = useState(storedName);
  const conversation = useMemo(() => new Conversation(), []);
  const abilities = useMemo(() => new Abilities(), []);
  const [, rerender] = useReducer((n: number) => n + 1, 0);
  const [card, setCard] = useState<ActionCard | null>(null);
  const [camera, setCamera] = useState(false);

  const hello = name ? `Hello, ${name}!` : "Hello!";
  const opening = `${hello} Do you want some help, or should we chat about your day?`;
  const helpOpening = "Of course. What can I help you with?";

  useEffect(() => {
    conversation.onChange = rerender;
    conversation.onAction = (n, input) => abilities.run(n, input);
    abilities.show = setCard;
    // A reminder went off: Ahly says it out loud, even in the middle of a conversation.
    abilities.ring = (message) => conversation.start(message, `[a reminder went off: ${message}]`);
    return () => conversation.shutdown();
  }, [conversation, abilities]);

  useEffect(() => {
    if (!name) return;
    warmUp();
    conversation.prepare(opening);
    conversation.prepare(helpOpening);
    conversation.prepare(CAMERA_QUESTION);
  }, [conversation, name, opening]);

  // Existing visitors already have a profile; give the split screen a fresh invite on each load.
  useEffect(() => {
    if (name && onInvite) elderSession.rest<string>("rpc/create_invite", "POST", {}).then(onInvite).catch(() => {});
  }, [name, onInvite]);

  if (!name) return <Setup onDone={setName} />;

  if (camera) {
    return <CameraScreen conversation={conversation} onDone={() => setCamera(false)} />;
  }

  const chatting = conversation.phase !== "idle";
  return (
    <div className="screen elder">
      <h1 className="elder-title" aria-live="polite">{title(conversation.phase, conversation.error && !chatting ? "Let's try again" : hello)}</h1>
      <div className={`hero ${conversation.phase === "speaking" ? "talking" : ""}`}>
        <svg className="steam" width="120" height="70" viewBox="0 0 120 70" aria-hidden>
          <path d="M45 70 C30 50 60 40 45 20 C38 10 50 4 48 0" />
          <path d="M75 70 C60 50 90 40 75 20 C68 10 80 4 78 0" />
        </svg>
        <img src="/cup-only.png" alt="" />
      </div>
      {conversation.error && !chatting && <p className="elder-error" role="alert">{conversation.error}</p>}
      <div className="tiles">
        <button className="tile help" onClick={() => conversation.start(helpOpening, "[pressed Can you help me?]")}>
          <span className="ic"><Smartphone size={34} strokeWidth={2.4} aria-hidden /></span>
          <b>Can you help me?</b>
        </button>
        <button className="tile show" onClick={() => setCamera(true)}>
          <span className="ic"><Camera size={34} strokeWidth={2.4} aria-hidden /></span>
          <b>Show me</b>
        </button>
      </div>
      <button className={`tile wide ${chatting ? "stop" : "chat"}`} onClick={() => (chatting ? conversation.stop() : conversation.start(opening))}>
        <span className="ic">{chatting ? <Square size={30} fill="currentColor" aria-hidden /> : <Mic size={34} strokeWidth={2.4} aria-hidden />}</span>
        <b>{chatting ? "Stop chatting" : "Let's chat"}</b>
      </button>

      {card && (
        <div className="sheet-backdrop" onClick={() => setCard(null)}>
          <div className={`sheet action-card ${card.emergency ? "emergency" : ""}`} role="dialog" aria-modal="true" aria-labelledby="card-title" onClick={(e) => e.stopPropagation()}>
            <h2 id="card-title">{card.title}</h2>
            {card.detail && <p>{card.detail}</p>}
            <a className={`tile wide ${card.emergency ? "stop" : "chat"}`} href={card.href} target={card.href.startsWith("http") ? "_blank" : undefined} rel="noreferrer" onClick={() => setCard(null)}>
              <span className="ic"><Phone size={30} aria-hidden /></span>
              <b>{card.button}</b>
            </a>
            <button className="pill ghost" onClick={() => setCard(null)}>{card.emergency ? "I'm okay" : "Not now"}</button>
          </div>
        </div>
      )}
    </div>
  );
}

/// First visit: the iPhone app learns her name in a spoken setup; the web demo just asks for it.
function Setup({ onDone }: { onDone: (name: string) => void }) {
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const save = async () => {
    const trimmed = name.trim();
    if (!trimmed) return;
    setBusy(true);
    try {
      await elderSession.rest("elders", "POST", { name: trimmed, onboarded_at: new Date().toISOString() }, { Prefer: "resolution=merge-duplicates" });
      try {
        localStorage.setItem(NAME_KEY, trimmed);
      } catch {
        // storage blocked: the name lasts for this visit
      }
      onDone(trimmed);
    } catch {
      setError("Couldn't reach Ahly. Check your connection and try again.");
      setBusy(false);
    }
  };

  return (
    <div className="screen elder setup">
      <div className="wordmark"><span className="script">ahly</span></div>
      <form onSubmit={(e) => { e.preventDefault(); save(); }}>
        <label htmlFor="elder-name" className="elder-title small">What should Ahly call you?</label>
        <input id="elder-name" className="big-input" autoComplete="given-name" placeholder="For example Hoda" value={name} onChange={(e) => setName(e.target.value)} />
        {error && <p className="elder-error" role="alert">{error}</p>}
        <button type="submit" className="tile wide chat" disabled={!name.trim() || busy}>
          <span className="ic"><Check size={34} strokeWidth={2.6} aria-hidden /></span>
          <b>Start</b>
        </button>
      </form>
    </div>
  );
}

/// "Show me": Ahly asks what she wants to show, then answers each question about what the camera sees.
/// There is no shutter button: a photo is taken the moment she finishes asking.
function CameraScreen({ conversation, onDone }: { conversation: Conversation; onDone: () => void }) {
  const video = useRef<HTMLVideoElement>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let stream: MediaStream | null = null;
    let closed = false;
    navigator.mediaDevices
      .getUserMedia({ video: { facingMode: "environment", width: { ideal: 1600 } } })
      .then((s) => {
        if (closed) return s.getTracks().forEach((t) => t.stop());
        stream = s;
        if (video.current) video.current.srcObject = s;
      })
      .catch(() => setFailed(true));

    const answer: ReplySource = async function* (messages: ChatMessage[]) {
      const jpeg = snapshot(video.current);
      if (!jpeg) {
        yield { text: "I can't see through the camera right now." };
        return;
      }
      const opened = messages.map((m) => m.content).lastIndexOf(CAMERA_EVENT);
      const earlier = messages.slice(opened + 1, -1);
      yield { text: await see(messages[messages.length - 1].content, jpeg, earlier) };
    };
    const chat = conversation.replySource;
    conversation.replySource = answer;
    conversation.start(CAMERA_QUESTION, CAMERA_EVENT);

    return () => {
      closed = true;
      stream?.getTracks().forEach((t) => t.stop());
      conversation.replySource = chat;
      conversation.stop();
    };
  }, [conversation]);

  return (
    <div className="screen elder camera">
      <h1 className="camera-title">{CAMERA_QUESTION}</h1>
      <div className="viewfinder">
        {failed ? <p>The camera could not be opened. Allow it in the browser, then try again.</p> : <video ref={video} autoPlay playsInline muted aria-label="Camera view" />}
      </div>
      <button className="tile wide chat" onClick={onDone}>
        <span className="ic"><Check size={34} strokeWidth={2.6} aria-hidden /></span>
        <b>Done</b>
      </button>
    </div>
  );
}

/// The current camera frame as base64 JPEG, at most 1600 pixels on its long side (text stays readable).
function snapshot(video: HTMLVideoElement | null): string | null {
  if (!video || !video.videoWidth) return null;
  const scale = Math.min(1, 1600 / Math.max(video.videoWidth, video.videoHeight));
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(video.videoWidth * scale);
  canvas.height = Math.round(video.videoHeight * scale);
  canvas.getContext("2d")!.drawImage(video, 0, 0, canvas.width, canvas.height);
  return canvas.toDataURL("image/jpeg", 0.7).split(",")[1];
}

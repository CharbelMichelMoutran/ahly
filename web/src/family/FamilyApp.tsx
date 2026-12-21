import { useCallback, useEffect, useMemo, useState } from "react";
import { AlertTriangle, CheckCircle2, Clock, HelpCircle, MessageCircle, NotebookPen, Settings, SquarePen, Sun } from "lucide-react";
import { dayLabel, dayString, relative, Session } from "../lib/supabase";
import { describe, familyAPI, type Feed, type FamilyNote, type Link, type Memory } from "./api";

type Tab = "today" | "notes" | "settings";

/// The Ahly Family app: pairing, then Today, Notes and Settings. A port of family/Family (SwiftUI).
/// `pendingCode` prefills the pairing screen; the split-screen demo passes the code the elder side made.
export default function FamilyApp({ session, pendingCode = "", poll = false }: { session: Session; pendingCode?: string; poll?: boolean }) {
  const api = useMemo(() => familyAPI(session), [session]);
  const [phase, setPhase] = useState<"loading" | "unlinked" | "linked">("loading");
  const [feed, setFeed] = useState<Feed | null>(null);
  const [link, setLink] = useState<Link | null>(null);
  const [notes, setNotes] = useState<FamilyNote[]>([]);
  const [myID, setMyID] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [tab, setTab] = useState<Tab>("today");

  const elderID = feed?.elder?.id;
  const elderName = feed?.elder?.name ?? "your family member";

  const refresh = useCallback(async () => {
    try {
      const next = await api.feed();
      setFeed(next);
      if (!next.linked || !next.elder) return setPhase("unlinked");
      const [l, n, me] = await Promise.all([api.myLink(), api.notes(next.elder.id), session.userID()]);
      setLink(l);
      setNotes(n);
      setMyID(me);
      setPhase("linked");
      setError(null);
    } catch (e) {
      setError(describe(e));
      setPhase((p) => (p === "loading" ? "unlinked" : p));
    }
  }, [api, session]);

  useEffect(() => {
    refresh();
  }, [refresh]);

  // Refresh when the tab comes back, and every 15 s in the split-screen demo so new updates show up live.
  useEffect(() => {
    const onVisible = () => document.visibilityState === "visible" && refresh();
    document.addEventListener("visibilitychange", onVisible);
    const timer = poll && phase === "linked" ? setInterval(onVisible, 15_000) : undefined;
    return () => {
      document.removeEventListener("visibilitychange", onVisible);
      clearInterval(timer);
    };
  }, [refresh, poll, phase]);

  const run = async (work: () => Promise<unknown>) => {
    try {
      await work();
      setError(null);
      return true;
    } catch (e) {
      setError(describe(e));
      return false;
    }
  };

  if (phase === "loading") return <div className="screen center theme-family"><div className="spinner" aria-label="Loading" /></div>;

  if (phase === "unlinked") {
    return (
      <Pairing
        pendingCode={pendingCode}
        error={error}
        onJoin={async (code, name) => { if (await run(() => api.join(code, name))) await refresh(); }}
        onDemo={async (name) => { if (await run(() => api.joinDemo(name))) await refresh(); }}
      />
    );
  }

  return (
    <div className="screen tabbed theme-family">
      <div className="scroll">
        {tab === "today" && <Today feed={feed!} name={elderName} onRefresh={refresh} />}
        {tab === "notes" && (
          <Notes
            notes={notes}
            myID={myID}
            name={elderName}
            onAdd={async (content, tellHer) => {
              await run(() => api.addNote(content, tellHer, elderID!));
              setNotes(await api.notes(elderID!));
            }}
            onDelete={async (note) => {
              if (await run(() => api.deleteNote(note.id))) setNotes((all) => all.filter((n) => n.id !== note.id));
            }}
          />
        )}
        {tab === "settings" && (
          <SettingsScreen
            name={elderName}
            link={link}
            error={error}
            onRename={async (n) => {
              if (await run(() => api.rename(n, elderID!))) setLink(await api.myLink());
            }}
            onInvite={async () => {
              let code: string | null = null;
              await run(async () => (code = await api.createInvite(elderID!)));
              return code;
            }}
            onUnlink={async () => {
              if (await run(() => api.unlink(elderID!))) {
                session.signOut();
                setFeed(null);
                setLink(null);
                setNotes([]);
                setTab("today");
                setPhase("unlinked");
              }
            }}
          />
        )}
      </div>
      <nav className="tabbar" aria-label="Sections">
        {([
          ["today", "Today", Sun],
          ["notes", "Notes", NotebookPen],
          ["settings", "Settings", Settings],
        ] as const).map(([id, label, Icon]) => (
          <button key={id} className={tab === id ? "active" : ""} aria-current={tab === id ? "page" : undefined} onClick={() => setTab(id)}>
            <Icon size={24} strokeWidth={2.2} aria-hidden />
            <span>{label}</span>
          </button>
        ))}
      </nav>
    </div>
  );
}

function Wordmark() {
  return (
    <div className="wordmark" role="img" aria-label="Ahly family">
      <span className="script">ahly</span>
      <span className="sub">family</span>
    </div>
  );
}

/// First screen: enter the 6-digit code from the invite SMS, or try the labeled demo.
function Pairing({ pendingCode, error, onJoin, onDemo }: {
  pendingCode: string;
  error: string | null;
  onJoin: (code: string, name: string) => Promise<unknown>;
  onDemo: (name: string) => Promise<unknown>;
}) {
  const [code, setCode] = useState(pendingCode);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    if (pendingCode) setCode(pendingCode);
  }, [pendingCode]);

  const canJoin = code.length === 6 && name.trim() !== "" && !busy;
  const busyWhile = async (work: Promise<unknown>) => {
    setBusy(true);
    await work;
    setBusy(false);
  };

  return (
    <div className="screen theme-family">
      <div className="scroll">
        <Wordmark />
        <h1 className="title">Join your family</h1>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            if (canJoin) busyWhile(onJoin(code, name.trim()));
          }}
        >
          <h2 className="section-title">Enter the code from the SMS</h2>
          <div className="card">
            <label className="row field">
              <span>Code</span>
              <input
                inputMode="numeric"
                autoComplete="one-time-code"
                placeholder="6 digits"
                className="mono"
                value={code}
                onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
              />
            </label>
            <label className="row field">
              <span>Your name</span>
              <input autoComplete="given-name" placeholder="For example Rima" value={name} onChange={(e) => setName(e.target.value)} />
            </label>
          </div>
          <p className="footer">Your family member's companion sent you this code. It works once and lasts 7 days. They will be told that you joined.</p>

          {error && <div className="card"><p className="row error">{error}</p></div>}

          <div className="card">
            <button type="submit" className="row action" disabled={!canJoin}>
              Join {busy && <span className="spinner small" />}
            </button>
          </div>
        </form>

        <div className="card">
          <button className="row action" disabled={busy} onClick={() => busyWhile(onDemo(name.trim()))}>Try the demo</button>
        </div>
        <p className="footer">Shows Hoda, a demo elder with 30 days of simulated updates. No real person.</p>
      </div>
    </div>
  );
}

/// Alerts pinned at the top, today's summary, then earlier days back 30 days.
function Today({ feed, name, onRefresh }: { feed: Feed; name: string; onRefresh: () => Promise<void> }) {
  const [refreshing, setRefreshing] = useState(false);
  const days = feed.days ?? [];
  const today = days.find((d) => d.day === dayString());
  const earlier = days.filter((d) => d.day !== dayString());
  const weekAgo = Date.now() - 7 * 86_400_000;
  const alerts = (feed.alerts ?? []).filter((a) => new Date(a.created_at).getTime() > weekAgo);

  return (
    <>
      <div className="title-row">
        <h1 className="title">{name}</h1>
        <button
          className="icon-button"
          aria-label="Check for updates"
          disabled={refreshing}
          onClick={async () => {
            setRefreshing(true);
            await onRefresh();
            setRefreshing(false);
          }}
        >
          {refreshing ? <span className="spinner small" /> : "Refresh"}
        </button>
      </div>

      {alerts.length > 0 && (
        <section aria-live="polite">
          <h2 className="section-title">Needs your attention</h2>
          <div className="card">
            {alerts.map((a) => {
              const [Icon, color] = a.kind === "distress" ? [AlertTriangle, "var(--deep-red)"] : a.kind === "confusion" ? [HelpCircle, "var(--amber)"] : [MessageCircle, "var(--terracotta)"];
              return (
                <div className="row alert" key={a.id}>
                  <Icon size={22} color={color} fill={a.kind === "message" ? color : "none"} aria-hidden />
                  <div>
                    <p>{a.content}</p>
                    <p className="caption">{relative(a.created_at)}</p>
                  </div>
                </div>
              );
            })}
          </div>
        </section>
      )}

      {feed.memory && feed.memory.status !== "off" && <MemorySection memory={feed.memory} name={name} />}

      <section>
        <h2 className="section-title">Today</h2>
        <div className="card">
          {today ? <p className="row">{today.summary}</p> : <p className="row secondary">No update yet today. One appears after {name} talks with the companion.</p>}
        </div>
      </section>

      {earlier.length > 0 && (
        <section>
          <h2 className="section-title">Earlier</h2>
          <div className="card">
            {earlier.map((d) => (
              <div className="row" key={d.day}>
                <p className="day-label">{dayLabel(d.day)}</p>
                <p className="secondary">{d.summary}</p>
              </div>
            ))}
          </div>
        </section>
      )}
      <p className="footer">Updates arrive after {name} talks with Ahly. This page checks again whenever you come back to it.</p>
    </>
  );
}

/// What the daily memory chats noticed this week, compared with her own first two weeks. No scores, no diagnosis.
function MemorySection({ memory, name }: { memory: Memory; name: string }) {
  let body;
  if (memory.status === "baseline") {
    body = (
      <div className="row">
        <p>Getting to know {name}'s usual way of talking: {memory.done} of {memory.needed} daily chats.</p>
        <progress value={memory.done} max={memory.needed} />
      </div>
    );
  } else if (memory.status === "waiting") {
    body = <p className="row secondary">Not enough daily chats this week to compare with {name}'s usual.</p>;
  } else if (memory.status === "steady") {
    body = <p className="row accent"><CheckCircle2 size={20} aria-hidden /> {name}'s daily chats look as usual this week.</p>;
  } else {
    body = (
      <div className="row">
        <ul className="bullets">{memory.lines.map((line) => <li key={line}>{line}</li>)}</ul>
        {memory.doctor && <p className="callout">Several changes showed up together. It may be worth mentioning to {name}'s doctor at the next visit.</p>}
      </div>
    );
  }
  return (
    <section>
      <h2 className="section-title">Memory this week</h2>
      <div className="card">{body}</div>
      <p className="footer">Compared with {name}'s own first two weeks of daily chats. This notices changes; it is not a diagnosis.</p>
    </section>
  );
}

/// Notes for Claude. With "Tell her" on, Claude passes the note on next time the elder opens the app;
/// otherwise Claude only keeps it in mind.
function Notes({ notes, myID, name, onAdd, onDelete }: {
  notes: FamilyNote[];
  myID: string | null;
  name: string;
  onAdd: (content: string, tellHer: boolean) => Promise<void>;
  onDelete: (note: FamilyNote) => Promise<void>;
}) {
  const [composing, setComposing] = useState(false);
  return (
    <>
      <div className="title-row">
        <h1 className="title">Notes</h1>
        <button className="icon-button" aria-label="Write a note" onClick={() => setComposing(true)}><SquarePen size={22} aria-hidden /></button>
      </div>
      {notes.length === 0 ? (
        <div className="empty">
          <NotebookPen size={40} aria-hidden />
          <h2>No notes yet</h2>
          <p>Tell the companion something useful, like "She's allergic to penicillin" or "Remind her I'll call Sunday".</p>
          <button className="pill" onClick={() => setComposing(true)}>Write a note</button>
        </div>
      ) : (
        <div className="card">
          {notes.map((note) => {
            const mine = note.author_id === myID;
            return (
              <div className="row note" key={note.id}>
                <p>{note.content}</p>
                <div className="caption meta">
                  <span>{mine ? "You" : "Family"}</span>
                  <span>{relative(note.created_at)}</span>
                  {note.tell_her && (note.delivered_at
                    ? <span className="told"><CheckCircle2 size={14} aria-hidden /> Told her</span>
                    : <span className="told pending"><Clock size={14} aria-hidden /> Will tell her</span>)}
                  {mine && <button className="link danger" onClick={() => onDelete(note)}>Delete</button>}
                </div>
              </div>
            );
          })}
        </div>
      )}
      {composing && <ComposeNote name={name} onCancel={() => setComposing(false)} onSave={async (c, t) => { await onAdd(c, t); setComposing(false); }} />}
    </>
  );
}

function ComposeNote({ name, onCancel, onSave }: { name: string; onCancel: () => void; onSave: (content: string, tellHer: boolean) => Promise<void> }) {
  const [text, setText] = useState("");
  const [tellHer, setTellHer] = useState(false);
  const [saving, setSaving] = useState(false);
  const trimmed = text.trim();

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onCancel();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onCancel]);

  return (
    <div className="sheet-backdrop" onClick={onCancel}>
      <div className="sheet" role="dialog" aria-modal="true" aria-labelledby="new-note-title" onClick={(e) => e.stopPropagation()}>
        <div className="sheet-bar">
          <button className="link" onClick={onCancel}>Cancel</button>
          <strong id="new-note-title">New note</strong>
          <button className="link strong" disabled={!trimmed || saving} onClick={async () => { setSaving(true); await onSave(trimmed, tellHer); }}>Save note</button>
        </div>
        <h2 className="section-title">Note for the companion</h2>
        <div className="card">
          <textarea className="row" rows={5} autoFocus aria-label="Note" placeholder="Note" value={text} onChange={(e) => setText(e.target.value)} />
        </div>
        <div className="card">
          <label className="row toggle">
            <span>Tell {name}</span>
            <input type="checkbox" role="switch" checked={tellHer} onChange={(e) => setTellHer(e.target.checked)} />
          </label>
        </div>
        <p className="footer">
          {tellHer ? `The companion will pass this on the next time ${name} opens the app.` : "The companion keeps this in mind but won't bring it up on its own."}
        </p>
      </div>
    </div>
  );
}

/// Your name, inviting another family member, and unlinking.
function SettingsScreen({ name, link, error, onRename, onInvite, onUnlink }: {
  name: string;
  link: Link | null;
  error: string | null;
  onRename: (name: string) => Promise<void>;
  onInvite: () => Promise<string | null>;
  onUnlink: () => Promise<void>;
}) {
  const [myName, setMyName] = useState(link?.name ?? "");
  const [invite, setInvite] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const message = invite ? `Join me on the Ahly Family app to follow ${name}'s updates. Code: ${invite}` : "";

  return (
    <>
      <h1 className="title">Settings</h1>
      <h2 className="section-title">Your name</h2>
      <form className="card" onSubmit={(e) => { e.preventDefault(); onRename(myName.trim()); }}>
        <input className="row" aria-label="Your name" autoComplete="given-name" value={myName} onChange={(e) => setMyName(e.target.value)} onBlur={() => myName.trim() && myName.trim() !== link?.name && onRename(myName.trim())} />
      </form>
      <p className="footer">The companion uses this name when it passes on your notes.</p>

      <h2 className="section-title">Family</h2>
      <div className="card">
        {invite ? (
          <>
            <div className="row field"><span>Code</span><span className="mono">{invite}</span></div>
            <button
              className="row action"
              onClick={() => (navigator.share ? navigator.share({ text: message }).catch(() => {}) : navigator.clipboard?.writeText(message))}
            >
              Send invite
            </button>
          </>
        ) : (
          <button className="row action" disabled={creating} onClick={async () => { setCreating(true); setInvite(await onInvite()); setCreating(false); }}>
            Invite another family member {creating && <span className="spinner small" />}
          </button>
        )}
      </div>
      <p className="footer">The code works once and lasts 7 days. {name} will be told when someone new joins.</p>

      {error && <div className="card"><p className="row error">{error}</p></div>}

      <div className="card">
        {confirming ? (
          <div className="row">
            <p>You'll stop receiving updates. To link again, you'll need a new invite code.</p>
            <div className="confirm">
              <button className="pill danger" onClick={onUnlink}>Unlink from {name}</button>
              <button className="pill ghost" onClick={() => setConfirming(false)}>Keep</button>
            </div>
          </div>
        ) : (
          <button className="row action danger" onClick={() => setConfirming(true)}>Unlink from {name}</button>
        )}
      </div>
      <p className="footer">You'll need a new invite code to link again.</p>
    </>
  );
}

import { useEffect, useRef, useState, type ReactNode } from "react";
import ElderApp from "../elder/ElderApp";
import FamilyApp from "../family/FamilyApp";
import { familySession } from "../lib/supabase";
import PhoneShell from "../PhoneShell";
import "./story.css";
import { startMotion } from "./motion";
import { FEATURES, formatNumber, LIMIT_SOURCES, LIMITS, NEXT, PRINCIPLES, RESULTS, STATS, TIMELINE, type Stat } from "./content";

/// The portfolio story, told like STAR: the situation (isolation, and AI that leaves elders out), the task
/// (what Ahly had to be), the action (the product and a live demo), and the result (what works, the honest
/// limitation, what comes next), ending with the person who built it.
export default function Story() {
  const root = useRef<HTMLDivElement>(null);
  const [feature, setFeature] = useState(0);

  useEffect(() => startMotion(root.current!, setFeature), []);

  return (
    <div className="story-page" ref={root}>
      <div className="progress" aria-hidden />
      <nav className="topnav" aria-label="Sections">
        <a href="#top" className="topnav-brand"><img src="/AppIcon-1024.png" alt="" /><span>ahly</span></a>
        <div className="topnav-links">
          <a href="#problem">Problem</a>
          <a href="#origin">Origin</a>
          <a href="#product">Product</a>
          <a href="#try">Try it</a>
          <a href="#about">About</a>
        </div>
      </nav>

      {/* Hero */}
      <header className="s s-hero" id="top">
        <div className="wrap hero-grid">
          <div className="hero-copy">
            <p className="kicker" data-reveal>A voice companion for Lebanon's elders</p>
            <h1 data-reveal data-delay="0.1">No one should grow old alone.</h1>
            <p className="lede" data-reveal data-delay="0.2">
              Ahly talks with older people, helps with everyday tasks, and keeps their family close, even from the other side of the world.
            </p>
            <div className="hero-actions" data-reveal data-delay="0.3">
              <a className="btn" href="#try">Try the live demo</a>
              <a className="btn ghost" href="#problem">Read the story</a>
            </div>
          </div>
          <div className="hero-art" aria-hidden>
            <svg className="steam hero-steam" width="120" height="70" viewBox="0 0 120 70">
              <path d="M45 70 C30 50 60 40 45 20 C38 10 50 4 48 0" />
              <path d="M75 70 C60 50 90 40 75 20 C68 10 80 4 78 0" />
            </svg>
            <img src="/cup-only.png" alt="" />
          </div>
        </div>
        <a className="scroll-cue" href="#problem" aria-label="Scroll to the story"><span /></a>
      </header>

      {/* 01 Situation: isolation */}
      <section className="s s-problem" id="problem">
        <div className="wrap split">
          <div className="sticky-col">
            <Photo src="/photos/balcony.jpg" label="An older woman tending the flowers on her balcony" position="50% 40%" />
          </div>
          <div>
            <SectionLabel n="01" text="The problem" />
            <h2 data-reveal>Lebanon's elders are growing old in emptier homes.</h2>
            <p className="copy" data-reveal>
              Years of crisis sent a generation abroad for work. Their parents stayed. Many now spend most days with no one to talk to,
              and the people who love them are a time zone or an ocean away.
            </p>
            <div className="stats" data-stagger>
              {STATS.map((s) => <StatBlock key={s.label} stat={s} />)}
            </div>
          </div>
        </div>
      </section>

      {/* 02 Situation: AI leaves them out */}
      <section className="s s-gap">
        <div className="wrap narrow">
          <SectionLabel n="02" text="Left out of AI" />
          <p className="statement" data-words>
            <Words text="The AI boom is typed, in English, on small screens, for the young. The people who could use a patient companion most can't reach it." />
          </p>
        </div>
      </section>

      {/* 03 Task: where it came from and what it had to be */}
      <section className="s s-origin" id="origin">
        <div className="wrap split">
          <div>
            <SectionLabel n="03" text="How it started" />
            <h2 data-reveal>It started on Red Cross calls.</h2>
            <p className="copy" data-reveal>
              Much of my work in Lebanon involved helping older people, including as an EMT with the Lebanese Red Cross. What struck me most
              was how isolated so many of them were. Ahly is my attempt at the part an ambulance can't fix.
            </p>
            <div className="timeline">
              <span className="timeline-line" data-draw aria-hidden />
              {TIMELINE.map((t) => (
                <div className="timeline-item" key={t.title} data-reveal>
                  <span className="dot" aria-hidden />
                  <h3>{t.title}</h3>
                  <p>{t.text}</p>
                </div>
              ))}
            </div>
          </div>
          <div className="sticky-col">
            <Photo src="/photos/teta.jpg" label="An older woman smiling at home" position="64% 40%" />
          </div>
        </div>
        <div className="wrap">
          <h3 className="subhead" data-reveal>The rules we set</h3>
          <div className="principles" data-stagger>
            {PRINCIPLES.map((p) => (
              <div className="principle" key={p.title}>
                <h4>{p.title}</h4>
                <p>{p.text}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* 04 Action: the product */}
      <section className="s s-product" id="product">
        <div className="wrap">
          <SectionLabel n="04" text="Meet Ahly" />
          <h2 data-reveal>Three buttons. One voice. Nothing to learn.</h2>
        </div>
        <div className="wrap features">
          <div className="features-text">
            {FEATURES.map((f, i) => (
              <article className={`feature ${feature === i ? "active" : ""}`} data-feature key={f.title}>
                <span className="feature-n">{String(i + 1).padStart(2, "0")}</span>
                <h3>{f.title}</h3>
                <p>{f.text}</p>
              </article>
            ))}
          </div>
          <div className="features-phone">
            <div className="mock-phone">
              {FEATURES.map((f, i) => (
                <img key={f.shot} src={f.shot} alt={f.alt} className={feature === i ? "on" : ""} loading="lazy" />
              ))}
            </div>
          </div>
        </div>
      </section>

      {/* 05 Action: live demo */}
      <section className="s s-try" id="try">
        <div className="wrap">
          <SectionLabel n="05" text="Try it" />
          <h2 data-reveal>Talk to Ahly, then watch what reaches the family.</h2>
          <p className="copy" data-reveal>
            Both apps run live here, on the same backend as the iPhone apps.
          </p>
        </div>
        <Demo />
      </section>

      {/* 06 Result */}
      <section className="s s-results">
        <div className="wrap">
          <SectionLabel n="06" text="What works today" />
          <h2 data-reveal>Built, deployed, and tested end to end.</h2>
          <div className="results" data-stagger>
            {RESULTS.map((r) => (
              <div className="result" key={r.label}>
                <p className="result-value">
                  {r.prefix}<span data-count={r.value} data-decimals={r.decimals ?? 0}>{r.value}</span>{r.suffix}
                </p>
                <p className="result-label">{r.label}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* 07 Result: the honest limitation */}
      <section className="s s-limit">
        <div className="wrap split">
          <div>
            <SectionLabel n="07" text="The honest limitation" />
            <h2 data-reveal>Ahly doesn't speak Lebanese yet. Not well enough.</h2>
            <p className="copy" data-reveal>
              A companion for a teta in Zahle should sound like her neighbor, not a newsreader. Today's Arabic voices are formal, and speech
              recognition stumbles on dialect and on sentences that move between Arabic, French and English. So Ahly speaks English for now,
              and waits for a voice worth giving her.
            </p>
          </div>
          <div className="compare" data-stagger>
            {LIMITS.map((l) => (
              <div className={`compare-card ${l.kind}`} key={l.title}>
                <p className="compare-kind">{l.kind === "want" ? "What she deserves" : "What exists today"}</p>
                <h3>{l.title}</h3>
                <p>{l.text}</p>
              </div>
            ))}
            <p className="sources">Sources: {LIMIT_SOURCES.map((src, i) => <span key={src.url}>{i > 0 && ", "}<a href={src.url}>{src.label}</a></span>)}</p>
          </div>
        </div>
      </section>

      {/* 08 What comes next */}
      <section className="s s-next">
        <div className="wrap">
          <SectionLabel n="08" text="What comes next" />
          <h2 data-reveal>From a working demo to someone's daily routine.</h2>
          <div className="next" data-stagger>
            {NEXT.map((n, i) => (
              <div className="next-card" key={n.title}>
                <span className="next-n">{i + 1}</span>
                <h3>{n.title}</h3>
                <p>{n.text}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* About me */}
      <section className="s s-about" id="about">
        <div className="wrap split about">
          <Photo src="/photos/charbel.jpg" label="Charbel Moutran" round />
          <div>
            <SectionLabel n="" text="About me" />
            <h2 data-reveal>Charbel Moutran</h2>
            <p className="copy" data-reveal>
              Stanford student and former EMT with the Lebanese Red Cross. I build tools for the people in Lebanon who are easiest to forget.
              Before Ahly, I built <a href="https://zahleonrecord.org/">Zahle on Record</a>.
            </p>
          </div>
        </div>
        <footer className="foot">
          <span className="foot-mark">ahly</span>
          <span>Made by Charbel Moutran, 2026</span>
        </footer>
      </section>
    </div>
  );
}

function SectionLabel({ n, text }: { n: string; text: string }) {
  return <p className="eyebrow" data-reveal>{n && <span>{n}</span>}{text}</p>;
}

function Words({ text }: { text: string }) {
  return <>{text.split(" ").map((w, i) => <span className="word" key={i}>{w} </span>)}</>;
}

function StatBlock({ stat }: { stat: Stat }) {
  return (
    <figure className="stat">
      <p className="stat-value">{stat.prefix}<span data-count={stat.value} data-decimals={stat.decimals ?? 0}>{formatNumber(stat.value, stat.decimals)}</span>{stat.suffix}</p>
      <figcaption>
        <span>{stat.label}</span>
        <a href={stat.url} className="source">{stat.source}</a>
      </figcaption>
    </figure>
  );
}

/// A photo, or a labeled slot until the real one arrives.
function Photo({ src, label, tone, round, position }: { src?: string; label: string; tone?: "dark"; round?: boolean; position?: string }): ReactNode {
  return (
    <div className={`photo ${round ? "round" : ""} ${tone ?? ""}`} data-reveal>
      {src ? <img src={src} alt={label} style={{ objectPosition: position }} data-parallax /> : <span className="photo-slot">Photo to come: {label}</span>}
    </div>
  );
}

/// The two live phones, with the steps beside them on wide screens.
function Demo() {
  const [code, setCode] = useState("");
  const [shown, setShown] = useState<"elder" | "family">("elder");
  return (
    <div className="wrap demo">
      <div className="demo-steps">
        <div className="try">
          <h3>Try Ahly</h3>
          <ol>
            <li>Tap the <b>Ahly</b> icon, type a name, then tap <b>Let's chat</b> and allow the microphone.</li>
            <li>Talk about your day, say you feel dizzy, or ask Ahly to tell your family you miss them.</li>
            <li>Tap <b>Show me</b> and hold up a medicine box or a letter.</li>
          </ol>
        </div>
        <div className="try">
          <h3>Then open Ahly Family</h3>
          <ol>
            <li>{code ? <>The code <b className="mono-inline">{code}</b> is already filled in. Add your name and tap <b>Join</b>.</> : <>Set up Ahly first and its invite code appears here, or tap <b>Try the demo</b> for 30 days of sample updates.</>}</li>
            <li>Alerts arrive within seconds; the daily summary follows after a few exchanges.</li>
            <li>Leave a note with <b>Tell her</b> on, and Ahly passes it on the next time you chat.</li>
          </ol>
        </div>
        <p className="iphone-only">
          <b>The iPhone app does more.</b> It also reads and sends Gmail, walks people through their phone's own
          screens, finds places nearby, holds a daily memory chat, and rings reminders even when it's closed.
        </p>
      </div>
      <div className="stage">
        <div className="switcher" role="tablist" aria-label="Which app">
          <button role="tab" aria-selected={shown === "elder"} onClick={() => setShown("elder")}>Ahly</button>
          <button role="tab" aria-selected={shown === "family"} onClick={() => setShown("family")}>Ahly Family</button>
        </div>
        <div className="phones">
          <section className={`phone-column ${shown === "elder" ? "shown" : ""}`} aria-label="Ahly, the elder app">
            <div className="phone"><PhoneShell icon="/AppIcon-1024.png" label="Ahly"><ElderApp onInvite={setCode} /></PhoneShell></div>
            <p className="caption-under">Ahly <span>for the elder</span></p>
          </section>
          <section className={`phone-column ${shown === "family" ? "shown" : ""}`} aria-label="Ahly Family, the family app">
            <div className="phone"><PhoneShell icon="/AppIcon-family-1024.png" label="Ahly Family" theme="theme-family"><FamilyApp session={familySession} pendingCode={code} poll /></PhoneShell></div>
            <p className="caption-under">Ahly Family <span>for their family</span></p>
          </section>
        </div>
      </div>
    </div>
  );
}

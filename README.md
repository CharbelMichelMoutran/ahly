# Ahly

**A voice companion that keeps older people company, helps them with their phone, and keeps their family close, even from abroad.**

Live demo: [ahly-two.vercel.app](https://ahly-two.vercel.app) · Swift/SwiftUI (iPhone) · React + TypeScript (web) · Supabase Edge Functions · Claude Haiku and Sonnet · ElevenLabs speech

![The Ahly story page and live demo](docs/screenshots/story-home.png)

*Ahly means "my family" or "my people" in Arabic.*

## Why I built this

Much of my work in Lebanon involved helping older people, including as an EMT with the Lebanese Red Cross. **What struck me most was not the emergencies. It was how alone so many of the people were.**

Years of crisis sent a generation abroad for work. Their parents stayed. Many now spend most days with no one to talk to, and the children who love them are a time zone or an ocean away. The AI boom is typed, in English, on small screens, for the young. The people who could use a patient companion most can't reach it.

I wanted something that keeps someone company between visits, helps with the small phone tasks that make people feel left behind, and **tells the family when something is wrong.** Ahly is my attempt at the part an ambulance can't fix.

## What it does

Ahly is two apps that talk to one backend.

**Ahly, for the elder (iPhone).** Three big buttons and a voice. No typing, no menus.
- **Let's chat.** A spoken conversation. Ahly remembers her life from one day to the next, and she can interrupt it at any time.
- **Can you help me?** Ahly does phone tasks by voice: calls, texts and WhatsApp messages (she taps Send herself), reminders, places nearby, web look-ups, and reading and sending her Gmail.
- **Guided mode.** For what an app can't legally do for her, she shares her screen once. Ahly watches it and talks her through each tap ("Tap General.", "Scroll down.").
- **Show me.** She holds up a medicine box, a bill or a letter and asks about it. Ahly reads it out loud.
- **Emergency.** If she mentions pain, a fall or fear, even in passing, Ahly offers to call emergency services and alerts the family right away.
- **Daily memory chat (opt-in).** A short daily chat with the same steps every day (three words to remember, the date, a story, naming animals).

**Ahly Family, for her children.**
- **Alerts** within seconds when she says she feels unwell or asks Ahly to pass something on.
- **A short daily summary** of how she seems. Summaries only, never transcripts.
- **Notes** for Ahly. With "Tell her" on, Ahly passes the note on next time they talk.
- **"Memory this week."** Plain sentences about clear changes compared with her own first two weeks. No scores. **This is a wellness feature, not a diagnosis or a medical device.**

**The web demo** runs both apps side by side in one page, so anyone can try them without an iPhone. Gmail, places, guided mode and the daily chat stay iPhone-only.

<!-- App screenshots go here once the Supabase project is restored: elder home, a help card, Show me, family Today, family Notes. -->

## How it works

```mermaid
flowchart LR
  subgraph Phone["Elder's iPhone (SwiftUI)"]
    Mic[Mic + silence detection] --> STT1[Apple speech recognition<br/>on the phone]
    Speaker[Speaker]
    Abilities[Abilities: calls, texts,<br/>reminders, Maps, Gmail]
    Broadcast[ReplayKit screen broadcast] --> OCR[Vision OCR]
  end

  subgraph Supabase["Supabase"]
    Chat[chat function<br/>Claude Haiku 5.5, streaming]
    Guide[guide function<br/>Claude Sonnet 5.5]
    See[see function<br/>Claude Sonnet 5.5]
    TTS[tts function<br/>ElevenLabs v4 Turbo]
    STT2[stt function<br/>ElevenLabs Scribe v2, fallback]
    Memory[memory pass<br/>Claude Haiku, after each reply]
    Feed[family-feed<br/>daily summary + memory card]
    DB[(Postgres + row-level security)]
  end

  STT1 -->|text| Chat
  Mic -.->|audio, if on-phone fails| STT2 --> Chat
  Chat -->|sentences as they stream| TTS --> Speaker
  Chat -->|tool calls| Abilities
  Chat --> Memory --> DB
  OCR -->|screenshot + text| Guide --> TTS
  DB --> Feed --> Family[Ahly Family app]
```

The apps hold no API keys. **Every Claude and ElevenLabs call goes through a Supabase Edge Function.** Each user signs in anonymously, and row-level security keeps every elder's data readable only by her and her linked family.

### Design choices I'd defend in an interview

| Choice | Why | What I rejected |
|---|---|---|
| **Voice first, three buttons** | If she can talk, she can use it. Big targets suit older hands and eyes. | A chat UI with typing. Most of the people I met on calls would never use it. |
| **Haiku for conversation, Sonnet for screens** | In a spoken chat, delay is what people notice, so chat runs on Haiku with thinking off and low effort. Reading a screenshot and choosing the right tap needs the bigger model. | Haiku for guided mode. In my tests it was slower on screenshots and picked wrong steps. |
| **Stream and speak sentence by sentence** | The first sentence is spoken while Claude is still writing the rest. | Waiting for the full reply, which adds seconds of silence. |
| **Prepare the reply at a 0.5 s pause, commit at 1.2 s** | The app starts transcribing and asking Claude at a short pause but keeps listening. If she goes on, it drops the guess. The full 1.2 s silence wait stays, so slower speakers aren't cut off. | A shorter silence timeout. That is faster, but it interrupts older speakers. |
| **Memory pass after the reply, in the background** | A second Claude call saves or deletes facts and writes the family note, so memory never slows her answer. | Memory inside the main call, which adds latency to every turn. |
| **Summaries, not transcripts** | The family sees how she is doing, never what she said. She can ask Ahly to keep something private. | Showing conversations to the family. That breaks her trust, and it is surveillance. |
| **She sends, Ahly drafts** | Ahly opens WhatsApp or Messages with the text filled in, and she taps Send. Apple and Meta don't allow sending for her, and her yes matters anyway. | Unofficial WhatsApp libraries. They break Meta's terms, and an illegal workaround has no place in a project about trust. |
| **Guided mode instead of automation** | iOS forbids one app from tapping inside another. Ahly sees the screen and she does the tap. That is legal, and it works in any app. | Accessibility hacks or device supervision. |
| **Compare her only with herself** | The memory card uses her first 14 daily chats as a baseline. A change counts only when the last 7 days move the wrong way by more than her normal spread and by a minimum size. | Scores against population norms. That would look like a diagnosis, and her baseline is what matters. |
| **No App Store, free Apple ID** | It's a portfolio project. Apps install from Xcode and must be reinstalled every 7 days. | Paying $99 a year before a real elder uses it daily. |

## The hard technical part: making a voice conversation feel natural

This project trains no ML model. The hard part was **latency and judgment in a live voice loop**: getting from her last word to Ahly's voice fast enough to feel like a conversation, without cutting off someone who speaks slowly.

Each turn has four stages: wait for silence, speech to text, Claude's first sentence, first audio clip. I timed each stage with timestamped logs (`Log.event` in the iPhone app) and attacked the largest ones. The figures below are single hand-timed runs from my development notes, not averaged benchmarks.

| What I tried | Result | Kept? |
|---|---|---|
| Baseline: ElevenLabs speech to text, full reply, then voice | About 3 to 4.3 s from end of speech to voice | Replaced |
| Prepare the reply at a 0.5 s pause while still listening | Saved about 0.7 s per turn, with nobody cut off | **Yes** |
| Speak the first clause at a comma, warm the functions when the app opens | Shorter time to first sound (not measured separately) | **Yes** |
| Apple speech recognition on the phone instead of ElevenLabs | About 0.8 s faster per turn, and no audio uploaded | **Yes**, with ElevenLabs as fallback |
| Shorter silence wait than 1.2 s | Faster, but it cut older speakers off | **No** |
| ElevenLabs Flash voice, then Eleven v4 Turbo | Both start in about 0.3 s, and Turbo sounds far more human | **v4 Turbo** |
| Haiku 5.5 for guided mode | Slower on screenshots, and it picked wrong steps | **No**, Sonnet 5.5 |
| Memory pass at low effort | Skipped facts it should have saved | **No**, adaptive thinking at medium effort |
| Arabic-first conversation | Few Lebanese voices, and Levantine speech recognition makes far more errors (see below) | **No**, English for now |
| One voice for every sentence with the language forced to Arabic | English sounded foreign | **No**, voice picked per sentence by script |

Result on the iPhone: **about 2 s from her last word to Ahly's voice**, and 2.5 to 4 s per guided-mode step. The web demo is slower, about 5.5 s, because it still waits the full 1.2 s and doesn't prepare replies early yet.

### What I learned

- **Measure each stage before optimizing.** The silence wait was the biggest cost, and the right fix was to start work early, not to shorten it.
- **The right model depends on the task, not the brand.** The small model won the conversation. The large model won the screen.
- **Background work keeps the loop fast.** Moving memory to a second call after the reply was the simplest latency win.
- **Low effort isn't free.** The memory pass at low effort quietly skipped memories. The cost showed up days later, not in the reply.
- **Language support is a real equity gap.** I started in Arabic and switched to English, because the voices and recognizers for Lebanese Arabic aren't good enough yet.

## Results

Numbers come from my development logs and from the code. Where nothing was measured, the table says so.

| What | Value | Source |
|---|---|---|
| Last word to Ahly's voice, iPhone 16 | about 2 s | hand-timed from `Log.event` timestamps |
| Last word to Ahly's voice, web demo | about 5.5 s (1.2 s silence, 0.7 s transcription, 2.6 s to Claude's first words, 0.8 s first clip) | one live run, Chrome with a synthesized voice, 2026-12-13 |
| Guided-mode step, iPhone | 2.5 to 4 s | hand-timed |
| Interruptions caught while Ahly was speaking | 8 of 8 | iPhone test |
| Spoken "I feel dizzy" to alert in the family app (web) | about 10 s | same live run, 2026-12-13 |
| Daily call limits per user (chat / stt / tts / see) | 150 / 150 / 600 / 30 | `supabase/functions/_shared/web.ts` |
| Memory card baseline / comparison window | first 14 daily chats / last 7 days | `supabase/functions/family-feed/memory.ts` |
| Code size (Swift / TypeScript, CSS and SQL) | about 4,100 / 4,400 lines | `wc -l` |
| Cost per conversation | unmeasured | |
| Accuracy of the memory card | unmeasured: tested only on simulated data, never on real people | |
| Elders who have used it | none yet | |

## Honest bottlenecks

1. **Lebanese Arabic.** The people I built this for speak a Lebanese mix of Arabic, French and English. Azure has 2 basic Lebanese voices, and on a 31-dataset benchmark the best Levantine speech recognition made 23.5% word errors, against 10.2% for formal Arabic ([Sullivan et al., 2026](https://arxiv.org/html/2601.13319v2)). I built an Arabic version first, then switched to English. Next: test newer dialect models as they come out.
2. **No real users yet.** Everything has been tested by me, on my phone, and with simulated data. Before any real elder relies on it, it needs consent done properly, a small pilot, and the $99 developer account, so the app doesn't expire every 7 days.
3. **The memory card is unvalidated.** The thresholds are my own choices, tested only on a simulated 45-day history. It must stay "changes noticed", never a diagnosis, and it would need clinical input before anyone trusts it.
4. **Emergency number mismatch.** The iPhone app dials 140 (Lebanese Red Cross), but the current prompt tells Claude to offer 911, and the web demo shows 911. The number should follow her country. A call always needs one tap on Apple's confirmation box.
5. **No push notifications.** A free Apple ID can't use Apple's push service, so the family app relies on background refresh and refresh on open. Background refresh is built but I never saw it run during testing.
6. **The web demo is slower than the iPhone** (about 5.5 s against 2 s) because it doesn't prepare replies early yet.
7. **The free backend pauses.** The Supabase free plan pauses the project after inactivity, which takes the live demo down until it is restored.
8. **Guided mode loses the mic after a long silence** on the camera screen, and the speech permission dialog appears without a spoken explanation first.
9. **Automated tests are thin.** There is one UI test for the family app's demo flow, plus scripted end-to-end checks against the live backend that are not in this repo.

## Tech stack

| Tool | What it does in this project |
|---|---|
| Swift, SwiftUI | Both iPhone apps (elder and family) |
| XcodeGen | Generates the Xcode projects from `project.yml` |
| AVFoundation | Records her voice, detects silence, plays Ahly's voice, and keeps guided mode alive in the background |
| Speech (SFSpeechRecognizer) | Transcribes her speech on the phone |
| ReplayKit | The broadcast extension that shares her screen with guided mode |
| Vision | On-device OCR, so guided mode knows where each button's text sits |
| Network | Local TCP link between the broadcast extension and the app |
| MessageUI, Contacts | Messages box with the text filled in, and finding the person she names |
| MapKit, CoreLocation | Places nearby and directions |
| UserNotifications, BackgroundTasks | Reminders, the daily chat invitation, family alerts, and background refresh |
| AuthenticationServices, Security (Keychain) | Google sign-in for Gmail, and storing tokens on the phone |
| Gmail API | Reading and sending her email after she approves |
| Supabase (Postgres, Auth, Edge Functions on Deno) | Database with row-level security, anonymous sign-in, and the server functions that hold the API keys |
| Anthropic API: Claude Haiku 5.5 | Conversation, onboarding, the memory pass, and family summaries |
| Anthropic API: Claude Sonnet 5.5 | Guided mode (reading her screen) and "Show me" (reading the camera) |
| Anthropic web search tool | Live answers such as opening hours and news |
| `@anthropic-ai/sdk`, zod | Calling Claude, and structured output for guided steps and memory updates |
| ElevenLabs Scribe v2 | Speech to text on the server, as the fallback and for the web |
| ElevenLabs Eleven v4 Turbo | Ahly's voice |
| React 19, TypeScript, Vite 6 | The web demo and the story page |
| GSAP (ScrollTrigger), Lenis | Scroll animation on the story page |
| lucide-react | Icons in the web demo |
| Web Audio, MediaRecorder, getUserMedia | Mic, silence detection and camera in the browser |
| ESLint | Linting the web code |
| Vercel | Hosts the web demo |
| Pacifico (Google Fonts) | The handwritten "ahly" wordmark |
| Python, Pillow | `design/make_icon.py` builds the app icons |
| Playwright | Taking the README screenshots |
| Claude Code | AI coding assistant used to write much of the code |

## Repository layout

```
ios/                 Elder iPhone app (SwiftUI) and the screen-broadcast extension
  Elder/             App code: conversation loop, guided mode, abilities, Gmail, onboarding
  ElderBroadcast/    ReplayKit extension that sends screen frames to the app
  Shortcuts/         Builder for an older Shortcuts-based version (not used by the current app)
family/              Ahly Family iPhone app and its UI test
web/                 Web demo of both apps and the story page (React, Vite)
supabase/
  functions/         Edge Functions: chat, guide, see, stt, tts, onboard, family-feed, family-demo
  migrations/        Database schema, row-level security, quotas
design/              Design spec, icons and the icon script
archive/             Earlier Arabic and "agentic" versions, kept for reference
```

## Run it yourself

You need a Supabase project, an Anthropic API key and an ElevenLabs API key. Keys only ever live in Supabase secrets, never in the apps.

**Backend**

```sh
supabase link --project-ref <your-project-ref>
supabase db push
supabase secrets set ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY" ELEVENLABS_API_KEY="$ELEVENLABS_API_KEY"
supabase functions deploy
```

Turn on anonymous sign-ins in the Supabase dashboard (Authentication, then Sign In / Providers).

**Web demo**

Put your project URL and anon key in `web/src/lib/supabase.ts`, then:

```sh
cd web
npm install
npm run dev
```

**iPhone apps** (Xcode, iOS 18 or later)

Put your project URL and anon key in `ios/Elder/Config.swift` and `family/Family/Config.swift`, and set `DEVELOPMENT_TEAM` in each `project.yml` to your own team. Then:

```sh
brew install xcodegen
cd ios && xcodegen generate && open Elder.xcodeproj
```

The Supabase anon key is designed to be public. Row-level security and the daily quotas protect the data and the bills.

**Family app UI test** (needs the live backend):

```sh
xcodebuild test -project family/Family.xcodeproj -scheme Family -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

## Roadmap

- A small pilot with families in Lebanon and their children abroad, with clear consent.
- Lebanese Arabic once dialect speech models are good enough.
- Emergency number chosen by the elder's country.
- Prepare replies early on the web, as on the iPhone.
- The help agent: booking appointments and ordering groceries, always with her yes before anything is sent or paid.

## License and credits

Code is released under the [MIT License](LICENSE).

- **Pacifico** font by The Pacifico Project Authors, [SIL Open Font License 1.1](web/public/fonts/OFL.txt).
- **Cup illustration:** the finjan in the app icons comes from a low-resolution Shutterstock preview (image 2160484063) and is **not licensed**. It is a placeholder and will be replaced before the project is used beyond this portfolio.
- Libraries: React (MIT), Vite (MIT), GSAP (Standard "no charge" license), Lenis (MIT), lucide-react (ISC), supabase-js (MIT), Anthropic SDK (MIT), zod (MIT).
- Services: Anthropic Claude API, ElevenLabs, Supabase, Vercel, Google Gmail API. Each is used under its own terms.
- Statistics on the story page link their sources: UNFPA, Information International, Arab Barometer, ILO and HelpAge, Microsoft Learn, and Sullivan et al.

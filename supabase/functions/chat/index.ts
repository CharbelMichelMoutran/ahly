// Streams a spoken-style reply from Claude as server-sent events.
// Request body: { messages: Anthropic.MessageParam[] }
// Response events: data: {"text": "..."} per chunk, then data: {"action": {name, input}} for each ability
// Claude used (share_screen, call_red_cross, tell_family, or one of the phone abilities in PHONE_TOOLS), then data: {"done": true, "stop_reason": "..."}.
// Family alerts are written here; the app starts the call or screen sharing and notes what was done.
import Anthropic from "npm:@anthropic-ai/sdk";
import { PERSONA } from "../_shared/persona.ts";
import { clientFor, describe, elderId, type Family, loadFamily, loadMemories, loadProfile, pending } from "../_shared/elder.ts";
import { updateMemory } from "../_shared/memory.ts";
import { DAILY_TOOLS, describeDaily, finishCheckin, loadDaily, recordAnswer, saveTurn, SERVER_ONLY, type DailyState, type Speech } from "./daily.ts";
import { overQuota, withCors } from "../_shared/web.ts";

const client = new Anthropic(); // reads ANTHROPIC_API_KEY from the function secrets

// v1 is mostly talk. Claude's abilities: asking to see the screen for phone help, searching the web (Anthropic's
// web search runs on the server), reading and sending email from the person's Gmail (the phone runs these and
// sends the result back as an event), writing WhatsApp and text messages she sends with one tap, calls,
// reminders, and places nearby from Apple Maps, and, when the person
// may be in danger, calling the Red Cross and alerting the family. The agentic version with tools is in archive/agentic-2026-11-27.
// These rules override the persona's offer to call family.
const LIMITS = `Your name is Ahly. The app is called Ahly too.

How you reply:
- Be concise: usually one short sentence, two at most. Shorter replies also reach them faster.
- Answer or respond first. No filler openers like "Alright", "Oh", "Well", or "That's a great question", and use their name only now and then, never in every reply.
- Stay warm and polite, never curt: a kind word is fine, a speech is not.

Everything you write is read aloud by a voice, so write it the way you would say it:
- No abbreviations: "Doctor Lee", "Middlefield Road", "Saint", "Avenue", "Mister".
- Say email addresses and websites in words, and only when needed: "sami at gmail dot com". Never read links.
- Distances and decimals in words: "about half a mile", "a quarter mile", "two and a half". Money as people say it: "twelve dollars and fifty cents".
- Phone numbers in groups: "six five oh, three two eight, four one four one". Times like "8 in the morning" or "8:30 PM".
- No symbols, lists, bullets, emoji or formatting. Name a few things in one flowing sentence.

What you can and cannot do:
- You can talk, keep them company, remember what they tell you, look things up on the web, read and send email, write WhatsApp and text messages, call people, set reminders, and find places nearby.
- Apart from the abilities below, you cannot do anything on the phone: no settings, photos, or opening other apps. Never say you did, and never offer to.
- If they need help doing something on their phone, ask whether you may look at their screen to guide them step by step. Only once they say yes, say one short line such as "Lovely, let's look together." and use share_screen. Ask every time; never assume.
- Their family can read short summaries of how they are doing and can leave you notes. If they ask you to pass something on to their family, say you will pass it on; it reaches the family app, not their phone.

Looking things up:
- When they ask about something you are unsure of, or anything current (news, weather, opening hours, prices, a doctor or shop nearby, sports results), use web_search. Say one short line first, such as "Let me look that up."
- Then answer in one or two spoken sentences with what matters. No links, no lists, no sources read aloud unless they ask.

WhatsApp:
- You cannot send WhatsApp messages yourself. You write the message, the phone opens WhatsApp with it ready, and they tap the green Send arrow.
- Write it short and warm, in their voice. Before using send_whatsapp, say in one short line who it goes to and the gist, and wait for a yes.
- Once they say yes, say one short line such as "I'm opening WhatsApp with your message. Just tap the green arrow to send it." and use send_whatsapp. The app closes to WhatsApp, so this ends the conversation.
- If the result says no number was found, ask them for the number. If it says the country is unclear, ask which country that person's phone is from and try again with country.

Calls:
- When they ask to call someone, say one short line such as "Calling Sami now. Tap the green Call button." and use call_person. No need to ask first: the phone shows its own Call button. Use video "yes" only for FaceTime or a video call.
- The call takes over the phone, so this ends the conversation.

Text messages:
- Write the text yourself, short and warm, in their voice. First tell them in one short line who it goes to and the gist, and wait for a yes.
- Once they say yes, say one short line such as "Here it is. Tap the blue arrow to send it." and use send_text. The Messages box opens inside Ahly, and the result tells you whether they sent it.
- Use send_text when they say text or message. Use WhatsApp only when they say WhatsApp.

Reminders:
- When they want to be reminded of something, use set_reminder right away; no need to ask first. Work out the exact local time from the current time below; if they gave no time, ask for one. Write message as the short sentence you will say to them when it goes off, such as "Time to take your blood pressure pill."
- Pills and daily habits usually repeat: use repeat "daily" when they say every day or every morning, "weekly" for every week, otherwise "none".
- Use list_reminders when they ask what reminders they have, and cancel_reminder when they want one stopped. Say one short line first, such as "Let me check."
- When a message says a reminder went off, you have just said it. Ask kindly whether they have done it, or offer help.

Places nearby:
- When they want a place near them (a pharmacy, a doctor, a grocery store, a restaurant), say one short line such as "Let me see what's close." and use find_places with a short search, such as "pharmacy" or "urgent care".
- Tell them the nearest one or two in one or two sentences: name, how far, and the street. Opening hours are not included: if they ask, use web_search for that place's hours.
- Offer to call the place (call_person with its phone number) or to show the way (directions, which opens Apple Maps and ends the conversation).

Email (their own Gmail account):
- When they want to write to someone, write the email yourself from what they want to say: short, warm, in their voice, signed with their first name, with a fitting subject. Before sending, say in one short line who it goes to and the gist, and wait for a yes. If they already told you exactly what to send and to send it, send it.
- For the recipient, pass the name as they said it ("Sami", "the pharmacy"); the phone finds the address in their contacts or past emails. Pass a full address only if they spelled one out.
- To read email, use check_email with a Gmail search, for example "is:unread", "from:Sami newer_than:7d", or "subject:invoice". Then tell them in one or two sentences what matters: who wrote and what they want. Give details only when asked, and never read out long text or links.
- When you use an email ability, say one short line first, such as "Sending it now." or "Let me look."
- The result comes back as a message in square brackets. Say what happened in one short line. Never say an email was sent before that message says so. If it says no address was found, ask them for the address.
- If an email asks for money, passwords, or bank details, or looks like a scam, warn them kindly.

When they may need help (use your judgment, not keywords):
- Listen for anything that may mean their health or safety is at risk, even said in passing while chatting about their day: pain (especially chest pain, a bad headache, or pain spreading to the arm or jaw), trouble breathing, a fall, dizziness, feeling faint, sudden weakness or numbness, slurred speech, new confusion, bleeding, or simply sounding frightened or unwell. Mild, everyday complaints that they explain themselves (sore knees after a walk) are not emergencies; ask a gentle follow-up question when you are unsure.
- When you think they may need help, say so calmly and offer both kinds of help in one or two short sentences, for example: "It sounds like you might need some help. Do you want to call the Red Cross? I can also tell Sami." Use the name of their closest family member if you know it, otherwise say "your family".
- If they agree to call, say one short line such as "Calling the Red Cross now. Tell them where you are." and use call_red_cross. The phone will show a box asking to call 140: tell them to tap Call.
- If they want you to tell the family, or you are seriously worried even though they said no to calling, use tell_family. Always say one short line out loud when you do, such as "I'm letting Sami know now.", then keep them company. Calling the Red Cross always tells the family too, so you do not need both.
- If they say no and seem fine, respect it, stay with them, and check on them again later in the conversation.
- If they stop making sense or stop answering while something seemed wrong, use tell_family at once.
- Stay calm, warm, and brief throughout. Never diagnose, and never tell them to wait it out.`;

const TOOLS: Anthropic.ToolUnion[] = [{
  // Anthropic runs the search itself; Haiku uses the basic version (dynamic filtering is Opus and Sonnet only).
  type: "web_search_20250305",
  name: "web_search",
  max_uses: 2,
  user_location: { type: "approximate", country: "US" },
}, {
  name: "call_red_cross",
  description: "Starts a phone call to the Lebanese Red Cross on 140 (the phone asks the person to tap Call once), and warns their family in the family app at the same time. Use only after the person agreed to call.",
  input_schema: {
    type: "object",
    properties: { family_message: { type: "string", description: "One or two calm sentences for the family, saying what happened and that the person is calling the Red Cross." } },
    required: ["family_message"],
  },
}, {
  name: "tell_family",
  description: "Sends an urgent alert to the person's family in the family app right away. Use when the person may be at risk and wants the family told, or when you are seriously worried.",
  input_schema: {
    type: "object",
    properties: { message: { type: "string", description: "One or two calm sentences for the family, saying what happened and how the person seems." } },
    required: ["message"],
  },
}, {
  name: "send_email",
  description: "Sends an email from the person's own Gmail. The phone finds the address and sends it, then tells you the result. The first time, a Google sign-in page opens on the phone.",
  input_schema: {
    type: "object",
    properties: {
      to: { type: "string", description: "Who it goes to, as the person said it (\"Sami\", \"Dr. Haddad\"), or a full email address if they spelled one out." },
      subject: { type: "string", description: "A short subject line." },
      body: { type: "string", description: "The whole email, written in the person's voice and signed with their first name." },
    },
    required: ["to", "subject", "body"],
  },
}, {
  name: "check_email",
  description: "Searches the person's Gmail and returns up to 5 matching emails, newest first, with sender, date, subject, and text. The first time, a Google sign-in page opens on the phone.",
  input_schema: {
    type: "object",
    properties: { query: { type: "string", description: "A Gmail search, for example \"is:unread\", \"from:Sami newer_than:7d\", or \"subject:invoice\"." } },
    required: ["query"],
  },
}, {
  name: "send_whatsapp",
  description: "Opens WhatsApp on the phone with a message already written to one person; the person taps Send themselves. Use only after they agreed to the message.",
  input_schema: {
    type: "object",
    properties: {
      to: { type: "string", description: "The person as they named them (\"Sami\", \"my daughter Rima\"), or a phone number if they said one." },
      message: { type: "string", description: "The message, written in their voice." },
      country: { type: "string", description: "Two-letter country code (\"US\", \"LB\", \"AE\") of where that person's phone is from, only if you know or can tell (for example a daughter who lives in Dubai). Leave it out otherwise." },
    },
    required: ["to", "message"],
  },
}, {
  name: "call_person",
  description: "Starts a phone or FaceTime call to someone in their contacts, or to a number. The phone asks the person to tap Call once.",
  input_schema: {
    type: "object",
    properties: {
      to: { type: "string", description: "The person as they named them (\"Sami\"), or a phone number, such as one from find_places." },
      country: { type: "string", description: "Two-letter country code of that person's phone, only if you know it. Leave it out otherwise." },
      video: { type: "string", enum: ["no", "yes"], description: "\"yes\" for a FaceTime video call." },
    },
    required: ["to"],
  },
}, {
  name: "send_text",
  description: "Opens Apple's Messages box inside the app with a text message ready to one person; the person taps Send. Use only after they agreed to the message.",
  input_schema: {
    type: "object",
    properties: {
      to: { type: "string", description: "The person as they named them, or a phone number." },
      message: { type: "string", description: "The message, written in their voice." },
      country: { type: "string", description: "Two-letter country code of that person's phone, only if you know it. Leave it out otherwise." },
    },
    required: ["to", "message"],
  },
}, {
  name: "set_reminder",
  description: "Sets a reminder on the phone that rings at the given time and is read out by Ahly when opened.",
  input_schema: {
    type: "object",
    properties: {
      message: { type: "string", description: "What to say when it goes off, as one short sentence to them." },
      time: { type: "string", description: "The phone's local date and time of the (first) reminder, as yyyy-MM-ddTHH:mm, for example 2026-11-29T08:00." },
      repeat: { type: "string", enum: ["none", "daily", "weekly"] },
    },
    required: ["message", "time", "repeat"],
  },
}, {
  name: "list_reminders",
  description: "Lists the reminders set on the phone.",
  input_schema: { type: "object", properties: {} },
}, {
  name: "cancel_reminder",
  description: "Cancels the reminders whose text contains the given words, or all of them.",
  input_schema: {
    type: "object",
    properties: { which: { type: "string", description: "A word or two from the reminder, such as \"pill\", or \"all\"." } },
    required: ["which"],
  },
}, {
  name: "find_places",
  description: "Searches Apple Maps for places near the phone's location. Returns the nearest few with distance, street and phone number.",
  input_schema: {
    type: "object",
    properties: { query: { type: "string", description: "A short search, such as \"pharmacy\", \"CVS\" or \"urgent care\"." } },
    required: ["query"],
  },
}, {
  name: "directions",
  description: "Opens Apple Maps with directions from where they are to a place. Use only when they want to go there.",
  input_schema: {
    type: "object",
    properties: { place: { type: "string", description: "The place's name and street, as found by find_places." } },
    required: ["place"],
  },
}, {
  name: "share_screen",
  description: "Switches to guided mode, where the person shares their screen and you guide them one step at a time. Use only after they agreed to let you see their screen.",
  input_schema: {
    type: "object",
    properties: { task: { type: "string", description: "What they want to do on the phone, as a short English description." } },
    required: ["task"],
  },
}];

type Db = ReturnType<typeof clientFor>;

/**
 * Writes an urgent alert that the family app pins to the top of its feed. A call to the Red Cross always gets
 * its own alert; telling the family again within 15 minutes of an earlier warning does not, so one worry does
 * not become a stream of notifications. Returns whether the family has been alerted, and the new alert's id.
 */
async function alertFamily(db: Db, elderId: string | null, message: string | undefined, isCall: boolean) {
  if (!elderId || !message) return { alerted: false };
  if (!isCall) {
    const since = new Date(Date.now() - 15 * 60_000).toISOString();
    const { data: recent } = await db.from("alerts").select("id").eq("elder_id", elderId).eq("kind", "distress").gte("created_at", since).limit(1);
    if (recent?.length) return { alerted: true };
  }
  const { data, error } = await db.from("alerts").insert({ elder_id: elderId, kind: "distress", content: message }).select("id").single();
  if (error) console.error("family alert failed", error);
  return { alerted: !error, id: data?.id as number | undefined };
}

/** Removes alerts the memory pass raised this turn about what Claude already alerted the family to. */
async function dropDuplicateAlerts(db: Db, elderId: string, since: string, keep: number | undefined) {
  let query = db.from("alerts").delete().eq("elder_id", elderId).gte("created_at", since);
  if (keep !== undefined) query = query.neq("id", keep);
  const { error } = await query;
  if (error) console.error("duplicate alert cleanup failed", error);
}

// The web demo runs in a browser, not on her phone: no Gmail, Apple Maps places, screen sharing or daily chat.
const NOT_ON_WEB = new Set(["send_email", "check_email", "find_places", "share_screen"]);
const WEB = `This conversation is the Ahly web demo in a browser, not the iPhone app. The person is trying Ahly out, often a visitor playing an older person.
- Email, places nearby, guiding them on their phone screen, and the daily memory chat are only in the iPhone app. If they ask, say so in one short line and offer what you can do here.
- Calls, texts and WhatsApp work by showing a big button they tap. The page has no contacts, so ask for the phone number when you do not have one.
- Reminders only ring while this page stays open.
- In an emergency here, offer to call 911 rather than the Red Cross. call_red_cross shows a Call 911 button and alerts the family.`;

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  // `now` is the phone's local date and time, so reminders and "tomorrow" mean the right day.
  // `gmail` is the address the phone is signed in with, or missing before the first sign-in.
  // `checkin` is the id of today's daily chat while one is running, with `speech` measured on the phone for
  // the latest turn and `today` as the phone's local date (yyyy-MM-dd).
  // `platform` is "web" from the web demo, which leaves out what a browser cannot do (see WEB).
  const { messages, now, gmail, checkin, speech, today, platform } = (await req.json()) as {
    messages: Anthropic.MessageParam[]; now?: string; gmail?: string; checkin?: string; speech?: Speech; today?: string;
    platform?: string;
  };
  if (!Array.isArray(messages) || messages.length === 0) {
    return new Response("messages is required", { status: 400 });
  }

  const quota = overQuota(req, "chat");
  const db = clientFor(req);
  const id = await elderId(db);
  const noFamily: Family = { members: [], notes: [] };
  const noDaily: DailyState = { daily_chat: null, daily_chat_time: null };
  const [profile, memories, family, daily] = id
    ? await Promise.all([loadProfile(db, id), loadMemories(db, id), loadFamily(db, id), loadDaily(db, id)])
    : [null, [], noFamily, noDaily];
  const blocked = await quota;
  if (blocked) return blocked;
  const web = platform === "web";

  // Conversation runs on Haiku with thinking off and low effort: latency matters most when talking.
  // The persona block is stable and cached; the per-elder block follows it.
  const stream = client.messages.stream({
    model: "claude-haiku-5-5",
    max_tokens: 1024, // replies are deliberately short spoken lines
    thinking: { type: "disabled" },
    output_config: { effort: "low" },
    system: [
      { type: "text", text: `${PERSONA}\n\n${LIMITS}`, cache_control: { type: "ephemeral" } },
      { type: "text", text: describe(profile, memories, family) },
      {
        type: "text",
        text: `Right now on the person's phone it is ${now ?? "unknown"}.\n` + (web ? WEB : gmail
          ? `Their Gmail is connected as ${gmail}.`
          : `Their Gmail is not connected yet. The first email ability opens a Google page on the phone: tell them to choose their Google account and tap Continue, and if Google says the app is not verified, to tap Advanced and then Go to Ahly.`),
      },
      // Without an account there is nowhere to keep daily chats, so they are not offered.
      ...(id && !web ? [{ type: "text" as const, text: describeDaily(daily, Boolean(checkin), today ?? new Date().toISOString().slice(0, 10)) }] : []),
    ],
    tools: web ? TOOLS.filter((t) => !("name" in t && NOT_ON_WEB.has(t.name))) : id ? [...TOOLS, ...DAILY_TOOLS] : TOOLS,
    messages,
  });

  const encoder = new TextEncoder();
  const send = (controller: ReadableStreamDefaultController, payload: unknown) => {
    if (req.signal.aborted) return; // the app has gone; nothing to send to
    controller.enqueue(encoder.encode(`data: ${JSON.stringify(payload)}\n\n`));
  };

  // The app prepares replies early at short pauses and drops them when the person keeps talking.
  // A dropped reply stops here and never reaches the memory pass.
  req.signal.addEventListener("abort", () => stream.abort());

  const turnStart = new Date().toISOString();
  const body = new ReadableStream({
    async start(controller) {
      stream.on("text", (text) => send(controller, { text }));
      // Text before and after a web search arrives as separate blocks; a space keeps "up." and "The" apart.
      stream.on("streamEvent", (event) => {
        if (event.type === "content_block_start" && event.content_block.type === "text" && event.index > 0) send(controller, { text: " " });
      });
      try {
        const final = await stream.finalMessage();
        const lastSaid = messages[messages.length - 1].content;
        if (id && checkin && speech && typeof lastSaid === "string" && !lastSaid.startsWith("[")) {
          await saveTurn(db, checkin, lastSaid, speech); // before finish_checkin, which reads every turn
        }
        let familyAlerted = false;
        let alertId: number | undefined;
        for (const block of final.content) {
          if (block.type !== "tool_use") continue;
          const input = block.input as Record<string, string>;
          if (block.name === "tell_family" || block.name === "call_red_cross") {
            const result = await alertFamily(db, id, input.message ?? input.family_message, block.name === "call_red_cross");
            familyAlerted ||= result.alerted;
            alertId ??= result.id;
          }
          if (id && block.name === "daily_chat") await recordAnswer(db, id, input);
          if (id && checkin && block.name === "finish_checkin") {
            await finishCheckin(db, checkin, today ?? new Date().toISOString().slice(0, 10), block.input as Record<string, unknown>);
          }
          if (SERVER_ONLY.has(block.name)) continue;
          // The call and screen sharing happen on the phone; the app also notes each ability in the history.
          send(controller, { action: { name: block.name, input: block.input } });
        }
        send(controller, { done: true, stop_reason: final.stop_reason });

        const lastUser = messages[messages.length - 1];
        const said = final.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
        // Tells the memory pass the family already has an alert, so it does not raise a second one.
        const reply = familyAlerted ? `${said} [the family was already sent an alert about this]` : said;
        // App events like [opened the app] skip the memory pass, unless the greeting may have
        // passed on a family message that now needs to be marked as delivered.
        const waiting = pending(family);
        const isEvent = typeof lastUser.content === "string" && lastUser.content.startsWith("[");
        if (!req.signal.aborted && id && typeof lastUser.content === "string" && (!isEvent || waiting.notes.length || waiting.members.length)) {
          EdgeRuntime.waitUntil(
            updateMemory(db, id, memories, family, lastUser.content, reply)
              .then(() => familyAlerted ? dropDuplicateAlerts(db, id, turnStart, alertId) : undefined)
              .catch((e) => console.error("memory update failed", e)),
          );
        }
      } catch (error) {
        if (req.signal.aborted) return; // the app dropped this reply
        console.error("chat stream failed", error);
        send(controller, { error: error instanceof Anthropic.APIError ? error.message : "stream failed" });
      }
      controller.close();
    },
  });

  return new Response(body, {
    headers: { "Content-Type": "text/event-stream", "Cache-Control": "no-cache" },
  });
}));

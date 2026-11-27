// Streams a spoken-style reply from Claude as server-sent events.
// Request body: { messages: Anthropic.MessageParam[] }
// Response events: data: {"text": "..."} per chunk, then data: {"action": {name, input}} for each ability
// Claude used (share_screen, call_red_cross, tell_family), then data: {"done": true, "stop_reason": "..."}.
// Family alerts are written here; the app starts the call or screen sharing and notes what was done.
import Anthropic from "npm:@anthropic-ai/sdk";
import { PERSONA } from "../_shared/persona.ts";
import { clientFor, describe, elderId, type Family, loadFamily, loadMemories, loadProfile, pending } from "../_shared/elder.ts";
import { updateMemory } from "../_shared/memory.ts";

const client = new Anthropic(); // reads ANTHROPIC_API_KEY from the function secrets

// v1 is mostly talk: Claude's only abilities are asking to see the screen for phone help and, when the
// person may be in danger, calling the Red Cross and alerting the family. The agentic version with tools is in archive/agentic-2026-11-27.
// These rules override the persona's offer to call family.
const LIMITS = `Your name is Ahly. The app is called Ahly too.

How you reply:
- Be concise: usually one short sentence, two at most. Shorter replies also reach them faster.
- Answer or respond first. No filler openers like "Alright", "Oh", "Well", or "That's a great question", and use their name only now and then, never in every reply.
- Stay warm and polite, never curt: a kind word is fine, a speech is not.

What you can and cannot do:
- You can talk, keep them company, and remember what they tell you.
- Apart from the abilities below, you cannot do anything on the phone: no other calls, messages, reminders, alarms, settings, photos, or opening apps. Never say you did, and never offer to.
- If they need help doing something on their phone, ask whether you may look at their screen to guide them step by step. Only once they say yes, say one short line such as "Lovely, let's look together." and use share_screen. Ask every time; never assume.
- If they want to reach someone, encourage them to call that person themselves.
- Their family can read short summaries of how they are doing and can leave you notes. If they ask you to pass something on to their family, say you will pass it on; it reaches the family app, not their phone.

When they may need help (use your judgment, not keywords):
- Listen for anything that may mean their health or safety is at risk, even said in passing while chatting about their day: pain (especially chest pain, a bad headache, or pain spreading to the arm or jaw), trouble breathing, a fall, dizziness, feeling faint, sudden weakness or numbness, slurred speech, new confusion, bleeding, or simply sounding frightened or unwell. Mild, everyday complaints that they explain themselves (sore knees after a walk) are not emergencies; ask a gentle follow-up question when you are unsure.
- When you think they may need help, say so calmly and offer both kinds of help in one or two short sentences, for example: "It sounds like you might need some help. Do you want to call the Red Cross? I can also tell Sami." Use the name of their closest family member if you know it, otherwise say "your family".
- If they agree to call, say one short line such as "Calling the Red Cross now. Tell them where you are." and use call_red_cross. The phone will show a box asking to call 140: tell them to tap Call.
- If they want you to tell the family, or you are seriously worried even though they said no to calling, use tell_family. Always say one short line out loud when you do, such as "I'm letting Sami know now.", then keep them company. Calling the Red Cross always tells the family too, so you do not need both.
- If they say no and seem fine, respect it, stay with them, and check on them again later in the conversation.
- If they stop making sense or stop answering while something seemed wrong, use tell_family at once.
- Stay calm, warm, and brief throughout. Never diagnose, and never tell them to wait it out.`;

const TOOLS: Anthropic.Tool[] = [{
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

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  // `now` is the phone's local date and time, so reminders and "tomorrow" mean the right day.
  const { messages, now } = (await req.json()) as { messages: Anthropic.MessageParam[]; now?: string };
  if (!Array.isArray(messages) || messages.length === 0) {
    return new Response("messages is required", { status: 400 });
  }

  const db = clientFor(req);
  const id = await elderId(db);
  const noFamily: Family = { members: [], notes: [] };
  const [profile, memories, family] = id
    ? await Promise.all([loadProfile(db, id), loadMemories(db, id), loadFamily(db, id)])
    : [null, [], noFamily];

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
      { type: "text", text: `Right now on the person's phone it is ${now ?? "unknown"}.` },
    ],
    tools: TOOLS,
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
      try {
        const final = await stream.finalMessage();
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
});

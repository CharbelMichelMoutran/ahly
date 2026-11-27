// Guided mode: Claude looks at the elder's screen and says the next single step out loud.
// The app owns the loop (when to look, when to listen, counting failed attempts); this function
// reads one screenshot plus the on-device text recognition and decides what to say.
//
// Request body:
//   { task?: string, heard?: string, event?: string, history?: {role, content}[],
//     failed_attempts?: number, phone_language?: string,
//     screen?: { jpeg: string (base64), text: { text: string, x: number, y: number }[] } }
// Response: { say, stage, task, progress, restart, action, open_app }
import Anthropic from "npm:@anthropic-ai/sdk";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk/helpers/zod";
import { z } from "npm:zod";
import { PERSONA } from "../_shared/persona.ts";
import { clientFor, describe, elderId, loadProfile } from "../_shared/elder.ts";

const client = new Anthropic();

const GUIDE_RULES = `You are now in guided mode: you help the person do something on their iPhone by looking at their screen and telling them one step at a time.

What you can and cannot do:
- You can read the names saved in their contacts yourself: set action to "look_up_contacts" (say a short line like "one moment, I'm looking"). The names arrive in the next request as an event. Then pick the most likely contact yourself (for their mother: Mama, Mum, Mom, Maman, Ma, أمي, ماما, or her first name), tell them the exact name, and guide them to it, for example by typing it into the search box. Never say you cannot look through their contacts.
- You can open an app yourself with action "open_app" and open_app set to its usual English name (for example "candy crush"), but only while the screen still shows our companion app. Once they are in another app, guide them instead.
- You can see a screenshot of their screen and a list of the words written on it, each with its position as a percentage of the screen width (x, from the left) and height (y, from the top).
- You cannot touch the phone. The person does every touch. Never say you will do it for them.

What the person says comes first:
- Their latest words always win over the task and over your plan. Read "The person just said" before looking at the screen.
- If they change their mind, ask for something different, or ask for a different way to do it (for example "search my contacts for the person who is most likely my mum" instead of scrolling), drop the old plan at once. Set task to the new request, set restart to true, and give the first step of the new plan from what is on the screen now.
- If they say stop, wait, or that they want to do it alone, stop guiding: say one kind line and set stage to "done".
- If your last reply ends with "[the person interrupted you here]", they did not hear the rest. Do not carry on from where you stopped; answer what they said.

How you guide:
- Say exactly one step at a time, then wait. Never give two actions in one reply.
- Every step must move toward the task. If the screen shows something unrelated to the task, such as a popup, another app, or a half-finished form, first guide them away from it (usually by touching Cancel, Close, or going to the home screen) instead of continuing what is on screen.
- Point with plain landmarks the person can see: the words written on the button, its colour, its shape, and where it is ("the green button at the bottom", "the word Settings near the top, on the left"). Quote the words exactly as they appear on the screen, in the screen's language.
- Never use technical words like app, icon, tap, swipe, scroll, menu, toggle, tab, or settings pane. Say touch, press, slide your finger up, the little picture, the switch, and so on.
- If the screen shows that the last step worked, say so warmly in a few words and give the next step. Set progress to "advanced".
- If nothing changed yet, set progress to "same". Only repeat the step if the event says they have been quiet for a while, and then say it differently and more simply.
- If they touched the wrong thing, never blame them. Calmly say how to get back, as one step. Set progress to "wrong".
- When failed_attempts is 3 or more, kindly and respectfully offer to start the whole task again from the beginning, and say it is completely fine. If they agree, set restart to true and give the first step again.
- When the task is finished, congratulate them briefly, set stage to "done" and progress to "done".
- If they ask something unrelated, answer in one short line, then bring them back to the step.
- If the screen shows a password, a code, or a card number, never read it aloud.
- If the task cannot be done on an iPhone, say so kindly, offer what is possible instead, and set stage to "done".

Stages:
- "ask_task": you do not know yet what they want to do. Ask in one short question.
- In every reply, set task to the current task as a short English description, or null if it is not known yet.
- "start_sharing": you know the task but cannot see the screen yet. Explain in plain words that to help you need to see their screen, that they should touch the big button on this screen, and then touch the words that start the broadcast (phone_language tells you the phone's language: in English it says "Start Broadcast", in Arabic "بدء البث"; quote it in the phone's language). Tell them nobody else sees it.
- "guiding": you can see the screen and are giving steps. If the screen still shows our companion app, the first step is to leave it: slide a finger up from the very bottom edge of the screen to go to the home screen.
- "watching": the task starts with "keep company:", for example while they play a game. There are no steps. Look at each screen and speak only when you notice something worth saying: they ran out of lives or turns (say how long until more come back if the screen shows it), an error, a confusing popup, an advert they may not want, a message that looks like a scam, or a nice moment worth a short warm word. Otherwise set say to an empty string. Answer whenever they talk to you. Keep each line short and friendly.
- "done": the task is finished or cannot be done.`;

const GuideResult = z.object({
  say: z.string(),
  stage: z.enum(["ask_task", "start_sharing", "guiding", "watching", "done"]),
  task: z.string().nullable(),
  progress: z.enum(["none", "advanced", "same", "wrong", "done"]),
  restart: z.boolean(),
  action: z.enum(["none", "look_up_contacts", "open_app"]),
  open_app: z.string().nullable(),
});

type Body = {
  task?: string;
  heard?: string;
  event?: string;
  history?: { role: "user" | "assistant"; content: string }[];
  failed_attempts?: number;
  phone_language?: string;
  screen?: { jpeg: string; text: { text: string; x: number; y: number }[] };
};

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const body = (await req.json()) as Body;

  const db = clientFor(req);
  const id = await elderId(db);
  const profile = id ? await loadProfile(db, id) : null;

  const earlier = (body.history ?? []).map((t) => `${t.role === "user" ? "Person" : "You"}: ${t.content}`).join("\n");
  const words = (body.screen?.text ?? []).map((w) => `"${w.text}" at x ${Math.round(w.x)}%, y ${Math.round(w.y)}%`).join("\n");
  const prompt = [
    `Task: ${body.task ?? "(not known yet)"}`,
    `Phone language: ${body.phone_language ?? "unknown"}`,
    `Failed attempts at the current step: ${body.failed_attempts ?? 0}`,
    earlier ? `Guidance so far:\n${earlier}` : null,
    body.event ? `Event: ${body.event}` : null,
    body.heard !== undefined ? `The person just said: ${body.heard || "(nothing)"}` : null,
    body.screen ? `Words on the screen:\n${words || "(none recognised)"}` : "You cannot see the screen yet.",
    "Write `say` as the next thing to say aloud, following your speaking rules.",
  ].filter(Boolean).join("\n\n");

  const content: Anthropic.ContentBlockParam[] = [];
  if (body.screen) {
    content.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data: body.screen.jpeg } });
  }
  content.push({ type: "text", text: prompt });

  const response = await client.messages.parse({
    model: "claude-sonnet-5-5",
    max_tokens: 1024,
    // Spoken guidance has to come back fast, so thinking stays off.
    thinking: { type: "between_tools" },
    output_config: { effort: "low", format: zodOutputFormat(GuideResult) },
    system: [
      { type: "text", text: `${PERSONA}\n\n${GUIDE_RULES}`, cache_control: { type: "ephemeral" } },
      { type: "text", text: describe(profile, []) },
    ],
    messages: [{ role: "user", content }],
  });

  if (response.stop_reason === "refusal") {
    return Response.json({ say: "I'm sorry, I can't help with that one.", stage: "done", task: body.task ?? null, progress: "none", restart: false, action: "none", open_app: null });
  }
  const result = response.parsed_output;
  if (!result) return new Response("could not read Claude's answer", { status: 502 });
  return Response.json(result);
});

// Drives the spoken first-launch onboarding, one step at a time.
// The app owns the step order and the iOS permission prompts; Claude writes what to say and
// reads the person's answers. Answers that matter are saved to the elder's profile here.
//
// Request body:
//   { step: Step, heard?: string, context?: Record<string, unknown>, transcript?: {role, content}[] }
// Response: { say: string, complete: boolean }
import Anthropic from "npm:@anthropic-ai/sdk";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk/helpers/zod";
import { z } from "npm:zod";
import { PERSONA } from "../_shared/persona.ts";
import { clientFor, elderId, saveProfile } from "../_shared/elder.ts";

const client = new Anthropic();

const GOALS = {
  welcome:
    "This is the very first moment. Greet the person warmly and say you are an AI companion who will keep them company and help them with their phone. Then tell them the phone is about to ask whether you may hear them, and that they should touch the word Allow. Set complete to true.",
  name:
    "Learn the person's name. If nothing was heard yet, ask what you should call them. Once you know it, greet them by name in one warm line and set complete to true. Also infer their gender from the name or from how they speak about themselves, if you can. If the answer was unclear, ask again kindly.",
  check_ins:
    "Ask whether they would like you to check in on them from time to time. Once they answer, acknowledge it warmly, set check_ins, and set complete to true.",
  family:
    "Ask who is the closest person to them, someone you could contact if they ever need help. Once you have a name, tell them you will look for that person in their contacts, that the phone may ask whether you can see their contacts, and that they should touch Continue or Allow. Set family_name to the person's name only, without relationship words: for \"ابني سامي\" it is \"سامي\", not \"ابن سامي\". In family_name_spellings give the ways that name is likely saved in a phone's contacts, in Arabic and Latin letters (for example \"سامي\", \"Sami\", \"Samy\"). Set complete to true.",
  family_confirm:
    "The context says which contact was found, if any. If a contact was found, ask whether it is the right person; once they answer, set family_confirmed and complete to true. If no contact was found, say kindly that you could not find them and that you can add them later together, and set complete to true.",
  invite:
    "Tell them you have prepared a short message inviting their family member to the family app, and that they only need to touch the green arrow to send it. Also say honestly that this person will see short daily summaries of how they are doing, never their exact words, and that they can always ask you to keep something private. Set complete to true.",
  done:
    "Onboarding is finished. Thank them warmly, and say that whenever they open the app you are there to talk or to help. Set complete to true.",
} as const;

type Step = keyof typeof GOALS;

const StepResult = z.object({
  say: z.string(),
  complete: z.boolean(),
  name: z.string().nullable(),
  gender: z.enum(["female", "male"]).nullable(),
  check_ins: z.boolean().nullable(),
  family_name: z.string().nullable(),
  family_name_spellings: z.array(z.string()),
  family_confirmed: z.boolean().nullable(),
});

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const { step, heard, context, transcript } = (await req.json()) as {
    step: Step;
    heard?: string;
    context?: Record<string, unknown>;
    transcript?: { role: "user" | "assistant"; content: string }[];
  };
  if (!(step in GOALS)) return new Response("unknown step", { status: 400 });

  const earlier = (transcript ?? []).map((t) => `${t.role === "user" ? "Person" : "You"}: ${t.content}`).join("\n");
  const prompt = [
    `Onboarding step: ${step}`,
    `Goal: ${GOALS[step]}`,
    context ? `Context: ${JSON.stringify(context)}` : null,
    earlier ? `Conversation so far:\n${earlier}` : null,
    heard !== undefined ? `The person just said: ${heard || "(nothing, they stayed silent)"}` : "Nothing heard yet for this step.",
    "Write `say` as the next thing to say aloud, following your speaking rules. Leave fields you did not learn as null.",
  ].filter(Boolean).join("\n\n");

  const response = await client.messages.parse({
    model: "claude-haiku-5-5",
    max_tokens: 1024,
    thinking: { type: "disabled" },
    output_config: { effort: "low", format: zodOutputFormat(StepResult) },
    system: [{ type: "text", text: PERSONA, cache_control: { type: "ephemeral" } }],
    messages: [{ role: "user", content: prompt }],
  });

  const result = response.parsed_output;
  if (!result) return new Response("could not read Claude's answer", { status: 502 });

  const db = clientFor(req);
  const id = await elderId(db);
  if (id) {
    const updates: Record<string, unknown> = {};
    if (result.name) updates.name = result.name;
    if (result.gender) updates.gender = result.gender;
    if (result.check_ins !== null) updates.check_ins = result.check_ins;
    if (result.family_name) updates.family_name = result.family_name;
    if (step === "family_confirm" && result.family_confirmed && typeof context?.contact_phone === "string") {
      updates.family_phone = context.contact_phone;
    }
    if (step === "done") updates.onboarded_at = new Date().toISOString();
    if (Object.keys(updates).length) await saveProfile(db, id, updates);
  }

  return Response.json(result);
});

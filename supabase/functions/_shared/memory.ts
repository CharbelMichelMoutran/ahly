// After each exchange, a second, cheap Claude call decides what is worth remembering or forgetting.
// It also writes the line the family's daily summary is built from, raises alerts for the family,
// and records which family messages the reply passed on.
// It runs after the reply has been streamed, so it never slows the conversation down.
import Anthropic from "npm:@anthropic-ai/sdk";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk/helpers/zod";
import { z } from "npm:zod";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { type Family, type Memory, pending } from "./elder.ts";

const client = new Anthropic();

const MemoryUpdate = z.object({
  add: z.array(z.string()),
  remove: z.array(z.number().int()),
  note: z.string().nullable(),
  share: z.boolean(),
  alert: z.object({ kind: z.enum(["distress", "confusion", "message"]), content: z.string() }).nullable(),
  passed_on: z.array(z.string()),
});

const INSTRUCTIONS = `You maintain the long-term memory of a voice companion for an elderly person in Lebanon.
Given the known memories and the latest exchange, decide what changes.

What matters most is what helps you help her next time:
- Things she struggles with on her phone or in daily life, especially when they come back, and what finally worked. Keep the struggle and what worked in one memory, with a count. For example "She has run out of lives in Candy Crush 3 times; waiting for them to refill worked each time." When a known struggle happens again, remove the old memory and add an updated one with the count raised, so repeats stay visible.
- How she likes to be helped, for example slower steps or no English words.
- A few lasting facts about her life: family members and their names, health issues, routines, important events, and worries.

- add: new memories, each one short English sentence in the third person. Do not repeat what is already known. Small talk adds nothing.
- remove: ids of known memories the person asked to forget, that the new information makes wrong, or that you are replacing with an updated version.

Keep memory small. Most exchanges change nothing: return empty lists.

Her family follows her through short, warm daily summaries written from your notes. They never see her words.
- note: one short third-person English line about how she is or what happened, for that summary, or null for small talk and app events. For example "Enjoyed talking about her granddaughter's wedding." or "Needed help again turning up the phone volume; the side button worked." Never quote her and never include more detail than a caring relative needs.
- share: whether the family should see this note. False when she asked to keep it private or it is nobody's business. Always true when she may be at risk, whatever she asked.
- alert: only when the family should know now, otherwise null. kind "distress" when she seems in danger, unwell, or very upset; "confusion" when she seems disoriented in a way that is new or worrying; "message" when she asked you to pass something on to them. content is one or two warm sentences addressed to the family.
- passed_on: the tags, such as "note 12" or "member 3f2a...", of waiting family messages and new members whose content the companion's reply above actually says in words. A greeting that does not mention them does not count. When unsure, leave it out: it will be passed on next time.

note is for the family and add is for you: a struggle or a lasting fact belongs in add as well, even when it also gets a note.`;

export async function updateMemory(
  db: SupabaseClient,
  elderId: string,
  known: Memory[],
  family: Family,
  personSaid: string,
  companionSaid: string,
) {
  const knownText = known.length ? known.map((m) => `${m.id}: ${m.content}`).join("\n") : "(none)";
  const waiting = pending(family);
  const waitingText = [
    ...waiting.notes.map((n) => `note ${n.id}: ${n.content}`),
    ...waiting.members.map((m) => `member ${m.family_id}: ${m.name} joined the family app`),
  ].join("\n") || "(none)";
  const response = await client.messages.parse({
    model: "claude-haiku-5-5",
    max_tokens: 8000,
    // Runs after the reply, so it can afford to think: it judges privacy, risk, and what was passed on.
    thinking: { type: "adaptive" },
    output_config: { effort: "medium", format: zodOutputFormat(MemoryUpdate) },
    system: INSTRUCTIONS,
    messages: [{
      role: "user",
      content: `Known memories:\n${knownText}\n\nFamily messages waiting to be passed on:\n${waitingText}\n\nThe person said (text in square brackets is an app event, not speech): ${personSaid}\nThe companion replied: ${companionSaid}`,
    }],
  });

  const update = response.parsed_output;
  if (!update) return;

  if (update.add.length) {
    const { error } = await db.from("memories").insert(update.add.map((content) => ({ elder_id: elderId, content })));
    if (error) console.error("memory insert failed", error);
  }
  const removable = update.remove.filter((id) => known.some((m) => m.id === id));
  if (removable.length) {
    const { error } = await db.from("memories").delete().in("id", removable);
    if (error) console.error("memory delete failed", error);
  }

  if (update.note) {
    const { error } = await db.from("day_notes").insert({ elder_id: elderId, content: update.note, shared: update.share });
    if (error) console.error("day note insert failed", error);
  }
  if (update.alert) {
    const { error } = await db.from("alerts").insert({ elder_id: elderId, ...update.alert });
    if (error) console.error("alert insert failed", error);
  }

  const now = new Date().toISOString();
  const notes = waiting.notes.filter((n) => update.passed_on.includes(`note ${n.id}`)).map((n) => n.id);
  const members = waiting.members.filter((m) => update.passed_on.includes(`member ${m.family_id}`)).map((m) => m.family_id);
  if (notes.length) {
    const { error } = await db.from("family_notes").update({ delivered_at: now }).in("id", notes);
    if (error) console.error("note delivery update failed", error);
  }
  if (members.length) {
    const { error } = await db.from("family_links").update({ announced_at: now }).eq("elder_id", elderId).in("family_id", members);
    if (error) console.error("member announcement update failed", error);
  }
}

// Builds the family app's Today feed: who the elder is, recent alerts, and one warm summary per day.
// Family never sees raw memories or day notes. Each day's shared notes are condensed by Claude into
// one summary, cached in `summaries`, and regenerated only when new notes arrived since.
//
// Request: POST {} with the family member's access token.
// Response: { linked: false } or
//   { linked: true, demo, elder: { id, name }, alerts: [{ id, kind, content, created_at }], days: [{ day, summary }],
//     memory: { status, done, needed, lines, doctor } } (see memory.ts)
import Anthropic from "npm:@anthropic-ai/sdk";
import { createClient } from "npm:@supabase/supabase-js@2";
import { clientFor } from "../_shared/elder.ts";
import { type Checkin, memoryCard } from "./memory.ts";
import { withCors } from "../_shared/web.ts";

const client = new Anthropic();
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const DAYS = 30;
const MAX_REGENERATED = 3; // per request, newest first, so one open never fans out into many Claude calls
const TIME_ZONE = "Asia/Beirut"; // every elder is in Lebanon for now

const INSTRUCTIONS = `You write a short daily update for the family of an elderly person who talks with an AI companion.
You get the companion's notes from that day. Write at most four warm sentences in English about how the day went. Do not open with a greeting and do not address anyone by name: several relatives may read it.

- Be kind and reassuring, but honest. If they struggled with something, say so gently and say what helped.
- Never add detail beyond the notes, never quote them, and never reveal anything private. The goal is warmth, not surveillance.
- No medical judgments. Describe what was noticed, never a diagnosis.
- Refer to them by name. Plain text only, no lists or headings.`;

const dayOf = (timestamp: string) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: TIME_ZONE }).format(new Date(timestamp));

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const { data: auth } = await clientFor(req).auth.getUser();
  if (!auth.user) return new Response("Sign in first", { status: 401 });

  const { data: link } = await admin
    .from("family_links")
    .select("elder_id")
    .eq("family_id", auth.user.id)
    .order("created_at")
    .limit(1)
    .maybeSingle();
  if (!link) return Response.json({ linked: false });
  const elderId = link.elder_id as string;

  const since = new Date(Date.now() - DAYS * 86_400_000).toISOString();
  const sinceDay = dayOf(since);
  const [{ data: elder }, { data: elderUser }, { data: alerts }, { data: cached }, { data: notes }, { data: checkins }] = await Promise.all([
    admin.from("elders").select("name, gender, daily_chat").eq("id", elderId).maybeSingle(),
    admin.auth.admin.getUserById(elderId),
    admin.from("alerts").select("id, kind, content, created_at").eq("elder_id", elderId)
      .gte("created_at", since).order("created_at", { ascending: false }),
    admin.from("summaries").select("day, content, note_count").eq("elder_id", elderId).gte("day", sinceDay),
    admin.from("day_notes").select("content, created_at").eq("elder_id", elderId).eq("shared", true)
      .gte("created_at", since).order("created_at"),
    admin.from("checkins")
      .select("day, orientation, recall, fluency, word_finding, repeated, words_per_minute, pauses_per_100_words, lexical_diversity")
      .eq("elder_id", elderId).order("day").order("id"),
  ]);

  const name = elder?.name ?? "your family member";
  const summaries = new Map((cached ?? []).map((s) => [s.day as string, s]));

  const notesByDay = new Map<string, string[]>();
  for (const note of notes ?? []) {
    const day = dayOf(note.created_at);
    notesByDay.set(day, [...(notesByDay.get(day) ?? []), note.content]);
  }

  const stale = [...notesByDay.entries()]
    .filter(([day, lines]) => (summaries.get(day)?.note_count ?? -1) < lines.length)
    .sort(([a], [b]) => b.localeCompare(a))
    .slice(0, MAX_REGENERATED);

  await Promise.all(stale.map(async ([day, lines]) => {
    try {
      const content = await summarize(name, elder?.gender ?? null, day, lines);
      const row = { elder_id: elderId, day, content, note_count: lines.length, generated_at: new Date().toISOString() };
      const { error } = await admin.from("summaries").upsert(row);
      if (error) console.error("summary save failed", error);
      summaries.set(day, row);
    } catch (error) {
      console.error("summary failed", day, error); // keep the cached version, if any
    }
  }));

  const days = [...summaries.values()]
    .map((s) => ({ day: s.day as string, summary: s.content as string }))
    .sort((a, b) => b.day.localeCompare(a.day));

  return Response.json({
    linked: true,
    demo: elderUser?.user?.app_metadata?.demo === true,
    elder: { id: elderId, name: elder?.name ?? null },
    alerts: alerts ?? [],
    days,
    memory: memoryCard(
      (checkins ?? []) as Checkin[], elder?.daily_chat === "yes", name,
      elder?.gender === "male" ? "He" : elder?.gender === "female" ? "She" : name, dayOf(new Date().toISOString()),
    ),
  });
}));

async function summarize(name: string, gender: string | null, day: string, notes: string[]) {
  const who = gender === "male" ? `${name} (a man, so use he/him)` : gender === "female" ? `${name} (she/her)` : name;
  const response = await client.messages.create({
    model: "claude-haiku-5-5",
    max_tokens: 1024,
    thinking: { type: "disabled" },
    output_config: { effort: "low" },
    system: INSTRUCTIONS,
    messages: [{ role: "user", content: `Person: ${who}\nDay: ${day}\n\nNotes:\n${notes.map((n) => `- ${n}`).join("\n")}` }],
  });
  return response.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("").trim();
}

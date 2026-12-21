// Links the caller to a clearly labeled demo elder with 30 days of simulated summaries and alerts, and
// 45 days of simulated daily chats whose last week shows a few memory changes for the family card,
// so the family app can be shown before a real elder has used the companion for weeks.
// The demo elder is a separate auth user marked with app_metadata.demo, and never mixes with real data.
// Its history is re-dated to end today whenever it has gone stale.
//
// Request: POST { name?: string } with the family member's access token. Response: { elder_id }
import { createClient } from "npm:@supabase/supabase-js@2";
import { clientFor } from "../_shared/elder.ts";
import { withCors } from "../_shared/web.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const DEMO_EMAIL = "demo-elder@demo.invalid";
const TIME_ZONE = "Asia/Beirut";

// Simulated days, newest first. Repeats cycle to fill 30 days.
const SUMMARIES = [
  "Hoda had a calm, cheerful morning. She talked about the jasmine on her balcony finally blooming and seemed proud of it. In the afternoon she asked for help finding a recipe for mloukhieh, and we went through it step by step.",
  "A quiet day for Hoda. She ran out of lives in Candy Crush again and felt a little annoyed, but waiting a while worked, as it did last time. She sounded relaxed by the evening.",
  "Hoda was in good spirits today. She mentioned that her neighbour Mona came by for coffee, and they had a long chat. She took her time getting ready for church tomorrow.",
  "Hoda seemed a bit tired today and said she slept poorly. She still enjoyed listening to some old Fairuz songs together, which lifted her mood.",
  "A lovely day. Hoda looked at the photos the family sent and talked warmly about the grandchildren. She asked how to make the pictures bigger on her phone, and now she knows how.",
  "Hoda spent the morning on the phone with her sister in Zahle and sounded happy afterwards. Later she wanted help reading the electricity bill, and we went through it together.",
  "Hoda had an easy day. She made kibbeh and was pleased with how it turned out. She asked about the weather for the weekend.",
  "Hoda was a little worried about a pain in her knee today. She said she would mention it to her doctor at her next visit. Otherwise she was her usual warm self.",
  "A good day for Hoda. She went for a short walk with Mona and talked about the old days in Achrafieh. She asked to be reminded to water the plants tomorrow.",
  "Hoda found the volume on her phone too low today; we fixed it together and she was relieved. She spent the evening watching the news and chatting about it.",
];

const ALERTS = [
  { daysAgo: 3, kind: "message", content: "Hoda asked me to tell you she loved the photos of the kids and misses you." },
  { daysAgo: 9, kind: "confusion", content: "This morning Hoda seemed unsure what day it was. She settled after a short, calm chat and was herself again by noon." },
];

const dayOf = (date: Date) => new Intl.DateTimeFormat("en-CA", { timeZone: TIME_ZONE }).format(date);
const daysAgo = (n: number) => new Date(Date.now() - n * 86_400_000);

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const { data: auth } = await clientFor(req).auth.getUser();
  if (!auth.user) return new Response("Sign in first", { status: 401 });
  const { name } = (await req.json().catch(() => ({}))) as { name?: string };

  try {
    const elderId = await demoElder();
    await refreshHistory(elderId);

    const { error } = await admin.from("family_links")
      .upsert({ family_id: auth.user.id, elder_id: elderId, name: name?.trim() || "Guest" });
    if (error) throw error;
    return Response.json({ elder_id: elderId });
  } catch (error) {
    console.error("demo setup failed", error);
    return new Response("Demo setup failed", { status: 500 });
  }
}));

async function demoElder(): Promise<string> {
  const created = await admin.auth.admin.createUser({
    email: DEMO_EMAIL,
    email_confirm: true,
    app_metadata: { demo: true },
  });
  let id = created.data.user?.id;
  if (!id) {
    // Already created on an earlier call: find it.
    for (let page = 1; !id; page++) {
      const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
      if (error) throw error;
      id = data.users.find((u) => u.email === DEMO_EMAIL)?.id;
      if (data.users.length < 1000) break;
    }
    if (!id) throw created.error ?? new Error("demo elder missing");
  }
  const { error } = await admin.from("elders")
    .upsert({ id, name: "Hoda", gender: "female", check_ins: true, daily_chat: "yes", daily_chat_time: "10:00", onboarded_at: new Date().toISOString() });
  if (error) throw error;
  return id;
}

/// Rewrites the simulated history so its newest day is today.
async function refreshHistory(elderId: string) {
  const today = dayOf(new Date());
  await refreshCheckins(elderId, today);
  const { data: latest } = await admin.from("summaries").select("day").eq("elder_id", elderId)
    .order("day", { ascending: false }).limit(1).maybeSingle();
  if (latest?.day === today) return;

  await admin.from("summaries").delete().eq("elder_id", elderId);
  await admin.from("alerts").delete().eq("elder_id", elderId);

  const summaries = Array.from({ length: 30 }, (_, i) => ({
    elder_id: elderId,
    day: dayOf(daysAgo(i)),
    content: SUMMARIES[i % SUMMARIES.length],
    note_count: 0, // no day notes behind these, so family-feed never regenerates them
  }));
  const alerts = ALERTS.map((a) => ({
    elder_id: elderId,
    kind: a.kind,
    content: a.content,
    created_at: daysAgo(a.daysAgo).toISOString(),
  }));

  const [s, a] = await Promise.all([
    admin.from("summaries").insert(summaries),
    admin.from("alerts").insert(alerts),
  ]);
  if (s.error) throw s.error;
  if (a.error) throw a.error;
}

/// Simulated daily chats: a steady baseline, then a last week with more pauses, fewer words remembered, and more
/// searching for words, so the family card shows what a change looks like. Noise is fixed, so reloads match.
async function refreshCheckins(elderId: string, today: string) {
  const { data: latest } = await admin.from("checkins").select("day").eq("elder_id", elderId)
    .order("day", { ascending: false }).limit(1).maybeSingle();
  if (latest?.day === today) return;
  await admin.from("checkins").delete().eq("elder_id", elderId);

  const noise = (i: number, salt: number) => (Math.sin(i * 12.9898 + salt * 78.233) * 43758.5453) % 1; // -1 to 1
  const rows = Array.from({ length: 45 }, (_, n) => {
    const i = 44 - n; // days ago
    const changed = i < 7;
    return {
      elder_id: elderId,
      session: `demo-${i}`,
      day: dayOf(daysAgo(i)),
      orientation: noise(i, 1) > 0.85 ? 1 : 2,
      recall: changed ? (noise(i, 2) > 0 ? 2 : 1) : noise(i, 2) > 0.7 ? 2 : 3,
      fluency: Math.round(15 + 2 * noise(i, 3) - (changed ? 1 : 0)),
      word_finding: changed ? 2 + (noise(i, 4) > 0.3 ? 1 : 0) : noise(i, 4) > 0.5 ? 1 : 0,
      repeated: false,
      words_per_minute: 128 + 6 * noise(i, 5) - (changed ? 4 : 0),
      pauses_per_100_words: (changed ? 9.5 : 6) + 1.2 * noise(i, 6),
      lexical_diversity: 0.8 + 0.02 * noise(i, 7),
      words_per_turn: 14 + 3 * noise(i, 8),
      note: null,
    };
  });
  const { error } = await admin.from("checkins").insert(rows);
  if (error) throw error;
}

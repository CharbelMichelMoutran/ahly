// Loads and saves the elder's profile and memories, always as the signed-in user so row-level security applies.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

export type Profile = {
  name: string | null;
  gender: "female" | "male" | null;
  check_ins: boolean | null;
  family_name: string | null;
  family_phone: string | null;
  onboarded_at: string | null;
};

export type Memory = { id: number; content: string };

/// What the family app has sent: members (and whether Claude has told the elder they joined) and notes.
export type Family = {
  members: { family_id: string; name: string; announced_at: string | null }[];
  notes: { id: number; author_id: string; content: string; tell_her: boolean; delivered_at: string | null }[];
};

/// Notes Claude should still pass on, and members Claude should still announce.
export function pending(family: Family) {
  return {
    notes: family.notes.filter((n) => n.tell_her && !n.delivered_at),
    members: family.members.filter((m) => !m.announced_at),
  };
}

export function clientFor(req: Request): SupabaseClient {
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
}

/// Returns the signed-in elder's id, or null when the request only carries the public anon key.
export async function elderId(db: SupabaseClient): Promise<string | null> {
  const { data } = await db.auth.getUser();
  return data.user?.id ?? null;
}

export async function loadProfile(db: SupabaseClient, id: string): Promise<Profile | null> {
  const { data } = await db
    .from("elders")
    .select("name, gender, check_ins, family_name, family_phone, onboarded_at")
    .eq("id", id)
    .maybeSingle();
  return data;
}

export async function saveProfile(db: SupabaseClient, id: string, updates: Partial<Profile>) {
  const { error } = await db.from("elders").upsert({ id, ...updates });
  if (error) console.error("profile save failed", error);
}

export async function loadMemories(db: SupabaseClient, id: string): Promise<Memory[]> {
  const { data } = await db
    .from("memories")
    .select("id, content")
    .eq("elder_id", id)
    .order("created_at");
  return data ?? [];
}

export async function loadFamily(db: SupabaseClient, id: string): Promise<Family> {
  const [{ data: members }, { data: notes }] = await Promise.all([
    db.from("family_links").select("family_id, name, announced_at").eq("elder_id", id).order("created_at"),
    db.from("family_notes").select("id, author_id, content, tell_her, delivered_at").eq("elder_id", id)
      .order("created_at", { ascending: false }).limit(30),
  ]);
  return { members: members ?? [], notes: (notes ?? []).reverse() };
}

/// Describes the elder for the system prompt.
export function describe(profile: Profile | null, memories: Memory[], family?: Family): string {
  const lines = ["What you know about the person you are talking to:"];
  if (profile?.name) lines.push(`- Their name is ${profile.name}.`);
  if (profile?.gender) lines.push(`- They are a ${profile.gender === "female" ? "woman" : "man"}. Use the matching Arabic forms.`);
  if (profile?.family_name) lines.push(`- Their closest family member is ${profile.family_name}.`);
  for (const memory of memories) lines.push(`- ${memory.content}`);
  if (lines.length === 1) lines.push("- Nothing yet.");
  if (family) lines.push(...describeFamily(family));
  return lines.join("\n");
}

function describeFamily(family: Family): string[] {
  if (!family.members.length) return [];
  const nameOf = (id: string) => family.members.find((m) => m.family_id === id)?.name ?? "Their family";
  const waiting = pending(family);
  const lines = [
    "",
    `Family on the family app: ${family.members.map((m) => m.name).join(", ")}. They see short, warm daily summaries of how the person is doing, never their exact words. If the person asks you to keep something from the family, respect it, unless they may be at risk. If the person asks you to tell the family something, say warmly that you will pass it on: it reaches them through the family app.`,
  ];

  const quiet = family.notes.filter((n) => !n.tell_her);
  if (quiet.length) {
    lines.push("Notes the family left for you. Use them to help; bring one up only when it fits naturally:");
    for (const note of quiet) lines.push(`- ${nameOf(note.author_id)}: ${note.content}`);
  }

  if (waiting.notes.length || waiting.members.length) {
    lines.push("To pass on, warmly and in your own words, one at a time. When the person has just opened the app, pass on the first one in your greeting itself:");
    for (const note of waiting.notes) lines.push(`- [note ${note.id}] A message from ${nameOf(note.author_id)}: ${note.content}`);
    for (const member of waiting.members) {
      lines.push(`- [member ${member.family_id}] ${member.name} just joined the family app and will see the short daily summaries. Tell the person kindly.`);
    }
  }
  return lines;
}

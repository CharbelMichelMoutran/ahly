// The daily memory chat. Ahly asks once whether the person wants it; if yes, the app sends a notification
// at the time they picked, and each day's chat runs the same steps with rotating words and stories, so
// her answers and speech can be compared with her own baseline (see family-feed for the weekly card).
import type Anthropic from "npm:@anthropic-ai/sdk";
import type { clientFor } from "../_shared/elder.ts";

type Db = ReturnType<typeof clientFor>;

export type DailyState = { daily_chat: "yes" | "no" | null; daily_chat_time: string | null };
/** Speech measured on the phone for the person's latest turn. */
export type Speech = { words: number; seconds: number; pauses: number };

// Rotated by day, so the questions stay alike from day to day without repeating word for word.
const WORDS = [
  "apple, garden, blue", "chair, river, bread", "window, lemon, green", "dog, church, yellow",
  "coffee, bridge, red", "book, ocean, orange", "hat, market, white",
];
const STORIES = [
  "the house they grew up in", "their favorite meal and how they make it", "a trip they remember well",
  "their best friend when they were young", "a typical Sunday when their children were small",
  "their first job", "a holiday or celebration they loved",
];

export async function loadDaily(db: Db, id: string): Promise<DailyState> {
  const { data } = await db.from("elders").select("daily_chat, daily_chat_time").eq("id", id).maybeSingle();
  return { daily_chat: data?.daily_chat ?? null, daily_chat_time: data?.daily_chat_time ?? null };
}

/** The system block for this turn: the daily chat's steps during a check-in, otherwise its consent state. */
/** Which words and story the daily chat uses on a given day (the phone's local date, yyyy-MM-dd). */
function rotation(today: string) {
  const day = Math.floor(Date.parse(`${today}T00:00:00Z`) / 86_400_000);
  return { words: WORDS[day % WORDS.length], story: STORIES[day % STORIES.length] };
}

export function describeDaily(state: DailyState, checkin: boolean, today: string): string {
  if (checkin) {
    const { words, story } = rotation(today);
    return `This conversation is today's daily chat. They agreed to it so you can notice changes in how they talk and remember over time. Keep it warm and light, like a friend's visit, never a test, and keep your own lines short. Ask one thing at a time and wait for each answer, in this order:
1. The opening line already asked how they are feeling. Respond to that.
2. The little memory game: say you will tell them three words to remember for later: ${words}. Ask them to say the words back once.
3. Casually ask what day of the week it is, and then the date. If they are unsure, tell them kindly.
4. Ask what they did yesterday, or what they had for breakfast.
5. Ask them to tell you about ${story}. Let them talk, and add at most one short follow-up question.
6. The word game: ask them to name as many animals as they can. After each answer say only something like "Lovely, any more?" until they say they are done or have had three tries. Never name animals yourself.
7. Ask for the three words from the memory game. Give no hints; if they miss some, say that's perfectly fine.
8. Thank them warmly, say you will chat again tomorrow, and use finish_checkin with what you observed.
If they seem upset, tired, or unwell, stop the steps kindly, keep them company, and still use finish_checkin with what you have. Never mention scores, tests, or decline. The emergency rules above still come first.`;
  }
  if (state.daily_chat === "yes") {
    return `They agreed to a short daily chat at ${state.daily_chat_time ?? "a set time"}, so you can notice changes in how they talk and share a weekly note with their family. If they want a different time, use daily_chat with answer "yes" and the new time. If they want to stop it, use daily_chat with "no". If they want what was noticed deleted, use daily_chat with "delete".`;
  }
  if (state.daily_chat === "no") {
    return `They said no to a daily chat. Do not bring it up again. Only if they ask for one, use daily_chat with answer "yes" and the time they want.`;
  }
  return `Daily chat, to ask once: you have not yet asked whether they want a short daily chat. Within your first two or three replies, at a natural moment and not while they are in the middle of a task, ask in one or two short sentences, for example: "Would you like a short chat with me every day? It helps me notice changes in how you talk and remember, and I'd send your family a short note each week." Always say plainly that it helps you notice changes in how they talk and remember, and that their family gets a short weekly note. If they say yes, ask what time of day suits them, then use daily_chat with answer "yes" and that time. If they say no, use daily_chat with answer "no". Ask only once.`;
}

export const DAILY_TOOLS: Anthropic.Tool[] = [{
  name: "daily_chat",
  description: "Records their answer about the daily chat. \"yes\" with a time turns it on (the phone rings at that time every day), \"no\" turns it off, \"delete\" turns it off and deletes everything noticed so far.",
  input_schema: {
    type: "object",
    properties: {
      answer: { type: "string", enum: ["yes", "no", "delete"] },
      time: { type: "string", description: "With yes: the phone's local time of day as HH:mm, for example 10:00 or 17:30." },
    },
    required: ["answer"],
  },
}, {
  name: "finish_checkin",
  description: "Saves what you observed in today's daily chat. Use once, at the end of the daily chat. Use -1 for anything that was not done.",
  input_schema: {
    type: "object",
    properties: {
      orientation: { type: "integer", description: "0 to 2: one point for the right weekday, one for the right date (day and month)." },
      recall: { type: "integer", description: "0 to 3: how many of the three words they remembered at the end." },
      fluency: { type: "integer", description: "How many different real animals they named, across all tries." },
      word_finding: { type: "integer", description: "How many times they clearly searched for a word, described a thing instead of naming it, or used the wrong word." },
      repeated: { type: "boolean", description: "Whether they told something again as if new, from earlier in this chat or from what you know about them." },
      note: { type: "string", description: "One neutral sentence on anything else worth noting, such as mood or tiredness. Empty if nothing." },
    },
    required: ["orientation", "recall", "fluency", "word_finding", "repeated"],
  },
}];

/** Tools that are handled here and never sent to the phone. */
export const SERVER_ONLY = new Set(["finish_checkin"]);

export async function saveTurn(db: Db, session: string, content: string, speech: Speech) {
  const { error } = await db.from("checkin_turns").insert({ session, content, ...speech });
  if (error) console.error("check-in turn save failed", error);
}

/** Writes their daily chat answer. The phone schedules or cancels the notification itself. */
export async function recordAnswer(db: Db, id: string, input: { answer?: string; time?: string }) {
  const answer = input.answer === "yes" ? "yes" : "no";
  // Upsert, since an elder who skipped onboarding has no profile row yet.
  const { error } = await db.from("elders").upsert({
    id,
    daily_chat: answer,
    daily_chat_asked_at: new Date().toISOString(),
    daily_chat_time: answer === "yes" ? input.time ?? null : null,
  });
  if (error) console.error("daily chat answer save failed", error);
  if (input.answer === "delete") {
    await Promise.all([db.from("checkins").delete().eq("elder_id", id), db.from("checkin_turns").delete().eq("elder_id", id)]);
  }
}

/** Saves the day's check-in: Claude's observations plus speech measures from every turn of this chat. */
export async function finishCheckin(db: Db, session: string, day: string, input: Record<string, unknown>) {
  const { data: turns } = await db.from("checkin_turns").select("content, words, seconds, pauses").eq("session", session).order("id");
  const all = turns ?? [];
  const words = all.reduce((sum, t) => sum + t.words, 0);
  const seconds = all.reduce((sum, t) => sum + t.seconds, 0);
  const pauses = all.reduce((sum, t) => sum + t.pauses, 0);
  // Recall is counted here rather than by Claude, which is not reliable at it: the three words in their last answer.
  const lastAnswer = all.at(-1)?.content.toLowerCase() ?? "";
  const recalled = rotation(day).words.split(", ").filter((word) => new RegExp(`\\b${word}\\b`).test(lastAnswer)).length;
  const score = (key: string) => (typeof input[key] === "number" && (input[key] as number) >= 0 ? input[key] : null);
  const { error } = await db.from("checkins").upsert({
    session,
    day,
    orientation: score("orientation"),
    recall: score("recall") === null ? null : recalled,
    fluency: score("fluency"),
    word_finding: score("word_finding"),
    repeated: typeof input.repeated === "boolean" ? input.repeated : null,
    words_per_minute: seconds > 5 ? (words / seconds) * 60 : null,
    pauses_per_100_words: words >= 20 ? (pauses / words) * 100 : null,
    lexical_diversity: movingTypeTokenRatio(all.map((t) => t.content).join(" ")),
    words_per_turn: all.length ? words / all.length : null,
    note: typeof input.note === "string" && input.note.trim() ? input.note.trim() : null,
  }, { onConflict: "session" });
  if (error) console.error("check-in save failed", error);
}

/** Share of different words in each 20-word window, averaged: a vocabulary measure that does not depend on length. */
function movingTypeTokenRatio(text: string, window = 20): number | null {
  const words = text.toLowerCase().match(/[a-z']+/g) ?? [];
  if (words.length < window) return null;
  let total = 0;
  for (let start = 0; start + window <= words.length; start++) {
    total += new Set(words.slice(start, start + window)).size / window;
  }
  return total / (words.length - window + 1);
}

// The family's weekly "changes noticed" card, built from the elder's daily chats (see chat/daily.ts).
// Her first 14 daily chats are her baseline. Each measure from the last 7 days is compared with that
// baseline, never with other people, and only clear changes become a plain sentence. No scores and no
// diagnosis: this is a wellness tool, not a medical device.

export type Checkin = {
  day: string;
  orientation: number | null;
  recall: number | null;
  fluency: number | null;
  word_finding: number | null;
  repeated: boolean | null;
  words_per_minute: number | null;
  pauses_per_100_words: number | null;
  lexical_diversity: number | null;
};

export type MemoryCard = {
  status: "off" | "baseline" | "waiting" | "steady" | "changes";
  done: number;   // daily chats so far
  needed: number; // daily chats that make up the baseline
  lines: string[];
  doctor: boolean; // several clear changes at once: suggest mentioning it to her doctor
};

const BASELINE = 14;
const RECENT_DAYS = 7;
const MIN_RECENT = 3;

type Measure = {
  value: (c: Checkin) => number | null;
  worse: 1 | -1;     // the direction that is a change for the worse
  threshold: (baseline: number) => number;
  line: (who: string, usual: number, recent: number) => string;
};

const MEASURES: Measure[] = [
  { value: (c) => c.words_per_minute, worse: -1, threshold: (b) => 0.1 * b, line: (who) => `${who} spoke more slowly than usual.` },
  { value: (c) => c.pauses_per_100_words, worse: 1, threshold: (b) => Math.max(1, 0.25 * b), line: (who) => `${who} paused more often in the middle of sentences.` },
  { value: (c) => c.lexical_diversity, worse: -1, threshold: (b) => 0.06 * b, line: (who) => `${who} used a narrower range of words.` },
  {
    value: (c) => c.recall, worse: -1, threshold: () => 0.75,
    line: (who, usual, recent) => `${who} remembered fewer of the three daily words (about ${Math.round(recent)} of 3, usually ${Math.round(usual)}).`,
  },
  {
    value: (c) => c.fluency, worse: -1, threshold: (b) => Math.max(2, 0.2 * b),
    line: (who, usual, recent) => `${who} named fewer animals in the word game (about ${Math.round(recent)}, usually ${Math.round(usual)}).`,
  },
  { value: (c) => c.orientation, worse: -1, threshold: () => 0.5, line: (who) => `${who} was unsure of the day or date more often.` },
  { value: (c) => c.word_finding, worse: 1, threshold: () => 1, line: (who) => `${who} searched for words more often.` },
  { value: (c) => (c.repeated === null ? null : c.repeated ? 1 : 0), worse: 1, threshold: () => 0.3, line: (who) => `${who} retold things as if they were new more often.` },
];

/** `checkins` in date order; `today` as yyyy-MM-dd. */
export function memoryCard(checkins: Checkin[], agreed: boolean, name: string, pronoun: string, today: string): MemoryCard {
  const card = (status: MemoryCard["status"], lines: string[] = [], doctor = false): MemoryCard =>
    ({ status, done: checkins.length, needed: BASELINE, lines, doctor });
  if (!agreed && checkins.length === 0) return card("off");
  if (checkins.length < BASELINE) return card("baseline");

  const baseline = checkins.slice(0, BASELINE);
  const since = new Date(Date.parse(`${today}T00:00:00Z`) - RECENT_DAYS * 86_400_000).toISOString().slice(0, 10);
  const recent = checkins.slice(BASELINE).filter((c) => c.day > since);
  if (recent.length < MIN_RECENT) return card("waiting");

  const changed: string[] = [];
  for (const measure of MEASURES) {
    const usual = values(baseline, measure);
    const now = values(recent, measure);
    if (usual.length < BASELINE / 2 || now.length < MIN_RECENT) continue;
    const usualMean = mean(usual);
    const recentMean = mean(now);
    // A change counts when it is in the worse direction and larger than her normal day-to-day spread.
    const change = (recentMean - usualMean) * measure.worse;
    if (change > Math.max(spread(usual), measure.threshold(usualMean))) {
      changed.push(measure.line(changed.length === 0 ? name : pronoun, usualMean, recentMean));
    }
  }
  return changed.length ? card("changes", changed, changed.length >= 3) : card("steady");
}

function values(checkins: Checkin[], measure: Measure) {
  return checkins.map(measure.value).filter((v): v is number => v !== null);
}

const mean = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length;

function spread(xs: number[]) {
  const m = mean(xs);
  return Math.sqrt(xs.reduce((sum, x) => sum + (x - m) ** 2, 0) / Math.max(1, xs.length - 1));
}

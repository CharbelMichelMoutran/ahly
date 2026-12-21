// The story page's words and numbers. Every statistic carries its source; none is rounded up or invented.

export type Stat = { value: number; decimals?: number; prefix?: string; suffix?: string; label: string; source: string; url: string };

/// A number as the page prints it, with thousands separators.
export function formatNumber(value: number, decimals = 0): string {
  return value.toLocaleString("en-US", { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
}

export const STATS: Stat[] = [
  {
    value: 27.1, decimals: 1, suffix: "%",
    label: "of Lebanon will be 60 or older by 2050, up from 11.2% in 2020, while the young shrink by about a third.",
    source: "UNFPA, 2022",
    url: "https://lebanon.unfpa.org/sites/default/files/pub-pdf/older_persons_country_profile_-_lebanon_2022.pdf",
  },
  {
    value: 79134,
    label: "people emigrated in 2021 alone, four and a half times as many as the year before.",
    source: "Information International, 2022",
    url: "https://beirut-today.com/2022/02/10/emigration-from-lebanon-jumps-by-446-percent-in-one-year/",
  },
  {
    value: 58, suffix: "%",
    label: "of Lebanese aged 18 to 29 want to leave the country.",
    source: "Arab Barometer, 2024",
    url: "https://www.arabbarometer.org/2024/08/lebanon-migration-insights-2024-public-opinion-factsheet/",
  },
  {
    value: 80, suffix: "%",
    label: "of older people depend on their families to get by. Fewer than one in ten receive a pension.",
    source: "ILO and HelpAge, 2022",
    url: "https://www.ilo.org/beirut/media-centre/news/WCMS_846284/lang--en/index.htm",
  },
];

/// The speech gap, for the limitation section.
export const LIMITS: { kind: "want" | "have"; title: string; text: string }[] = [
  { kind: "want", title: "A voice like her neighbor's", text: "Warm Lebanese dialect that moves between Arabic, French and English the way she does." },
  { kind: "have", title: "2 Lebanese voices, about 146 American ones", text: "Azure's Lebanese text-to-speech voices are basic, with no expressive styles." },
  { kind: "have", title: "More than double the errors", text: "On a 31-dataset benchmark, the best Levantine speech recognition made 23.5% word errors, against 10.2% for formal Arabic." },
];
export const LIMIT_SOURCES = [
  { label: "Microsoft Learn, 2026", url: "https://learn.microsoft.com/en-us/azure/ai-services/speech-service/language-support" },
  { label: "Sullivan et al., 2026", url: "https://arxiv.org/html/2601.13319v2" },
];

export const TIMELINE = [
  { title: "On the calls", text: "As a Red Cross EMT, what struck me most was not the emergencies. It was how alone so many of the people were." },
  { title: "The question", text: "What would keep someone company between the visits, and tell their family when something is wrong?" },
  { title: "The iPhone app", text: "A companion she talks to, not taps through, with a family app that gets the essentials." },
  { title: "Today", text: "Both apps work end to end, and both now run on the web for anyone to try." },
];

export const PRINCIPLES = [
  { title: "Voice first", text: "If she can talk, she can use it. No typing, no menus." },
  { title: "Three buttons", text: "Help, Show me, and Let's chat. Big enough for any hands or eyes." },
  { title: "Her yes, always", text: "Ahly never sends, calls or spends without asking her first." },
  { title: "Summaries, not transcripts", text: "The family sees how she is doing, not every word she said." },
  { title: "Wellbeing, not diagnosis", text: "Ahly notices and tells the family. It never plays doctor." },
];

export const FEATURES = [
  { title: "Talk, like with a friend", text: "Tap Let's chat and just speak. Ahly asks about her day, keeps the conversation going, and lets her interrupt anytime.", shot: "/shots/chat.png", alt: "Ahly's home screen while it talks" },
  { title: "Help with the phone", text: "\"Text my son that I'm fine.\" Ahly drafts it and asks before anything is sent.", shot: "/shots/help.png", alt: "A card asking to send a WhatsApp message" },
  { title: "Show me", text: "She holds up a medicine box or a letter, asks what it says, and Ahly reads it aloud.", shot: "/shots/camera.png", alt: "The Show me camera screen" },
  { title: "Family, close by", text: "Her children get a short summary of each day, and an alert within seconds if she says she feels unwell.", shot: "/shots/family.png", alt: "Ahly Family showing an alert and daily summaries" },
  { title: "Notes she hears", text: "A note from her daughter, passed on by Ahly the next time they talk.", shot: "/shots/notes.png", alt: "Ahly Family's notes screen" },
];

export const RESULTS: { value: number; decimals?: number; prefix?: string; suffix?: string; label: string }[] = [
  { value: 2, prefix: "~", suffix: " s", label: "from her last word to Ahly's voice on iPhone" },
  { value: 8, suffix: " of 8", label: "interruptions caught in iPhone tests" },
  { value: 10, prefix: "~", suffix: " s", label: "for a spoken \"I feel dizzy\" to reach the family's phone" },
  { value: 2, label: "apps live, on iPhone and on the web" },
];

export const NEXT = [
  { title: "Into real homes", text: "A small pilot with families in Lebanon and their children abroad, who are the most likely to pay for it." },
  { title: "Earning trust", text: "Elders and families need to trust what Ahly hears, keeps and shares. That means clear consent, her control, and time." },
  { title: "Cultural insight", text: "How a teta talks about health, faith, family and pride. Ahly should learn that from the people it serves, not assume it." },
];

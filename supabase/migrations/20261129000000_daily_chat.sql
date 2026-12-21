-- Daily memory chat: the elder agrees once, picks a time, and gets a short chat every day with the same
-- kinds of questions, so changes in how she talks and remembers show up against her own baseline.

-- Her answer is asked once. daily_chat_time is the phone's local time, as HH:mm.
alter table public.elders
  add column daily_chat text check (daily_chat in ('yes', 'no')),
  add column daily_chat_asked_at timestamptz,
  add column daily_chat_time text;

-- One row per thing she said during a daily chat, with speech measured on the phone.
create table public.checkin_turns (
  id bigint generated always as identity primary key,
  elder_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  session text not null, -- one id per daily chat, made by the app
  content text not null,
  words int not null,
  seconds real not null, -- time spent speaking, pauses of half a second or more left out
  pauses int not null,   -- pauses of half a second or more inside the turn
  created_at timestamptz not null default now()
);

create index checkin_turns_session_idx on public.checkin_turns (elder_id, session);

alter table public.checkin_turns enable row level security;

create policy "Elders manage their own check-in turns" on public.checkin_turns
  for all using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

-- One row per finished daily chat: Claude's observations plus measures computed from the turns.
-- Family never reads this table directly; family-feed turns it into plain "changes noticed" lines.
create table public.checkins (
  id bigint generated always as identity primary key,
  elder_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  session text not null unique,
  day date not null, -- the phone's local date
  orientation int,   -- 0 to 2: knew the weekday, knew the date; null when skipped
  recall int,        -- 0 to 3 of the morning's three words
  fluency int,       -- different animals named
  word_finding int,  -- noticeable moments of searching for a word
  repeated boolean,  -- retold something from earlier in the chat or from memory as if new
  words_per_minute real,
  pauses_per_100_words real,
  lexical_diversity real, -- moving-average type-token ratio over 20 words
  words_per_turn real,
  note text,
  created_at timestamptz not null default now()
);

create index checkins_elder_day_idx on public.checkins (elder_id, day);

alter table public.checkins enable row level security;

create policy "Elders manage their own check-ins" on public.checkins
  for all using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

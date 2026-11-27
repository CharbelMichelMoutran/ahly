-- One profile per elder, keyed by their (anonymous) auth user.
create table public.elders (
  id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  name text,
  gender text check (gender in ('female', 'male')),
  check_ins boolean,
  family_name text,
  family_phone text,
  onboarded_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.elders enable row level security;

create policy "Elders manage their own profile" on public.elders
  for all using (auth.uid() = id) with check (auth.uid() = id);

-- Long-term memory: short facts about the elder's life, written by Claude after each exchange.
create table public.memories (
  id bigint generated always as identity primary key,
  elder_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  content text not null,
  created_at timestamptz not null default now()
);

create index memories_elder_id_idx on public.memories (elder_id);

alter table public.memories enable row level security;

create policy "Elders manage their own memories" on public.memories
  for all using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

-- Family app: pairing, notes for Claude, alerts, and daily summaries.
-- Family members are anonymous auth users linked to an elder through a one-time invite code.
-- They never read raw memories or day notes: only alerts, cached summaries, and their own notes.

-- Family members linked to an elder.
create table public.family_links (
  family_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  elder_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  announced_at timestamptz, -- when Claude told the elder this person joined
  created_at timestamptz not null default now(),
  primary key (family_id, elder_id)
);

create index family_links_elder_id_idx on public.family_links (elder_id);

-- Security definer so policies on other tables can check links without recursing through RLS.
create function public.is_family_of(elder uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from family_links where family_id = auth.uid() and elder_id = elder);
$$;

alter table public.family_links enable row level security;

create policy "Family see their own links" on public.family_links
  for select using (auth.uid() = family_id or auth.uid() = elder_id);
create policy "Family rename themselves" on public.family_links
  for update using (auth.uid() = family_id) with check (auth.uid() = family_id);
create policy "Family unlink themselves" on public.family_links
  for delete using (auth.uid() = family_id);
create policy "Elders mark new members as announced" on public.family_links
  for update using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

-- One-time 6-digit invite codes. Only reachable through the functions below.
create table public.invites (
  code text primary key check (code ~ '^[0-9]{6}$'),
  elder_id uuid not null references auth.users (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  expires_at timestamptz not null default now() + interval '7 days',
  used_by uuid references auth.users (id) on delete set null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.invites enable row level security; -- no policies: functions only

-- Failed join attempts, to slow down guessing codes.
create table public.join_failures (
  user_id uuid not null references auth.users (id) on delete cascade,
  at timestamptz not null default now()
);

create index join_failures_user_id_idx on public.join_failures (user_id, at);

alter table public.join_failures enable row level security; -- no policies: functions only

-- Creates an invite for an elder. Called by the elder app during onboarding (no argument)
-- or by a linked family member inviting someone else.
create function public.create_invite(elder uuid default auth.uid()) returns text
language plpgsql security definer set search_path = public as $$
declare
  new_code text;
begin
  if auth.uid() is null or (elder <> auth.uid() and not is_family_of(elder)) then
    raise exception 'not allowed to invite for this elder';
  end if;
  loop
    new_code := lpad(floor(random() * 1000000)::int::text, 6, '0');
    begin
      insert into invites (code, elder_id, created_by) values (new_code, elder, auth.uid());
      return new_code;
    exception when unique_violation then
      -- An old code already uses these digits; try another.
    end;
  end loop;
end;
$$;

-- Links the caller to the elder behind a valid code. Returns the elder id, or null when the code
-- is wrong, used, or expired. Five failures within an hour lock the caller out for that hour.
create function public.join_family(invite_code text, member_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  invite invites;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  if (select count(*) from join_failures where user_id = auth.uid() and at > now() - interval '1 hour') >= 5 then
    raise exception 'too many attempts, try again in an hour';
  end if;

  select * into invite from invites
    where code = invite_code and used_at is null and expires_at > now() and elder_id <> auth.uid()
    for update;
  if not found then
    insert into join_failures (user_id) values (auth.uid());
    return null;
  end if;

  update invites set used_by = auth.uid(), used_at = now() where code = invite.code;
  insert into family_links (family_id, elder_id, name) values (auth.uid(), invite.elder_id, member_name)
    on conflict (family_id, elder_id) do update set name = excluded.name;
  return invite.elder_id;
end;
$$;

revoke execute on function public.create_invite(uuid), public.join_family(text, text) from anon;

-- One line per exchange, written by the elder's background memory pass. Family never reads these
-- directly: the family-feed function condenses shared ones into a daily summary.
create table public.day_notes (
  id bigint generated always as identity primary key,
  elder_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  content text not null,
  shared boolean not null, -- Claude's judgment of whether family should see it
  created_at timestamptz not null default now()
);

create index day_notes_elder_id_idx on public.day_notes (elder_id, created_at);

alter table public.day_notes enable row level security;

create policy "Elders write and read their own day notes" on public.day_notes
  for all using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

-- Things Claude decided family should know now: distress, confusion, or a message she asked to pass on.
create table public.alerts (
  id bigint generated always as identity primary key,
  elder_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null check (kind in ('distress', 'confusion', 'message')),
  content text not null,
  created_at timestamptz not null default now()
);

create index alerts_elder_id_idx on public.alerts (elder_id, created_at);

alter table public.alerts enable row level security;

create policy "Elders write and read their own alerts" on public.alerts
  for all using (auth.uid() = elder_id) with check (auth.uid() = elder_id);
create policy "Family read alerts" on public.alerts
  for select using (is_family_of(elder_id));

-- Notes from family to Claude. With tell_her, Claude passes it on next time she opens the app.
create table public.family_notes (
  id bigint generated always as identity primary key,
  elder_id uuid not null references auth.users (id) on delete cascade,
  author_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  content text not null,
  tell_her boolean not null default false,
  delivered_at timestamptz,
  created_at timestamptz not null default now()
);

create index family_notes_elder_id_idx on public.family_notes (elder_id, created_at);

alter table public.family_notes enable row level security;

create policy "Family read notes for their elder" on public.family_notes
  for select using (is_family_of(elder_id));
create policy "Family write notes for their elder" on public.family_notes
  for insert with check (author_id = auth.uid() and is_family_of(elder_id));
create policy "Family delete their own notes" on public.family_notes
  for delete using (author_id = auth.uid());
create policy "Elders read their notes" on public.family_notes
  for select using (auth.uid() = elder_id);
create policy "Elders mark notes delivered" on public.family_notes
  for update using (auth.uid() = elder_id) with check (auth.uid() = elder_id);

-- Daily summaries, cached by family-feed. note_count tells it when a day has new notes to fold in.
create table public.summaries (
  elder_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  content text not null,
  note_count int not null,
  generated_at timestamptz not null default now(),
  primary key (elder_id, day)
);

alter table public.summaries enable row level security;

create policy "Family read summaries" on public.summaries
  for select using (is_family_of(elder_id));

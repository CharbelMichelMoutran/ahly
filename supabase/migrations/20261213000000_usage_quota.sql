-- Daily call counts for the paid functions (chat, stt, tts, see), so the public web demo cannot run up the
-- Claude and ElevenLabs bills. Only use_quota touches this table; nobody reads it directly.
create table public.usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null default current_date,
  kind text not null,
  count int not null default 0,
  primary key (user_id, day, kind)
);

alter table public.usage enable row level security; -- no policies: only the function below writes it

create index usage_day_kind_idx on public.usage (day, kind);

-- Counts one call of `kind` for the caller and returns true, or returns false without counting when the
-- caller already made `per_user` calls today or everyone together made `overall`.
create function public.use_quota(kind text, per_user int, overall int) returns boolean
language plpgsql security definer set search_path = public as $$
declare
  mine int;
  everyone int;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  select coalesce(sum(u.count), 0) into everyone from usage u where u.day = current_date and u.kind = use_quota.kind;
  select coalesce(u.count, 0) into mine from usage u where u.user_id = auth.uid() and u.day = current_date and u.kind = use_quota.kind;
  if coalesce(mine, 0) >= per_user or everyone >= overall then return false; end if;
  insert into usage (user_id, day, kind, count) values (auth.uid(), current_date, use_quota.kind, 1)
    on conflict (user_id, day, kind) do update set count = usage.count + 1;
  return true;
end;
$$;

revoke execute on function public.use_quota(text, int, int) from anon, public;
grant execute on function public.use_quota(text, int, int) to authenticated;

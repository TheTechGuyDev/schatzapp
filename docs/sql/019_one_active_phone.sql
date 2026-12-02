-- 019: one phone at a time. The phone that logged in last is the active
-- one; any other phone signed in to the same account is signed out.
-- Linked web devices (the separate web version) are not affected.
-- Safe to run more than once.

create table if not exists public.active_devices (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  device_id  text not null,
  platform   text,
  updated_at timestamptz not null default now()
);
alter table public.active_devices enable row level security;

drop policy if exists active_devices_own on public.active_devices;
create policy active_devices_own on public.active_devices
  for select to authenticated using (user_id = auth.uid());

-- Fresh login on this phone: it becomes the active phone.
create or replace function public.claim_active_device(
  p_device_id text, p_platform text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if coalesce(trim(p_device_id), '') = '' then
    raise exception 'Missing device id';
  end if;
  insert into public.active_devices (user_id, device_id, platform, updated_at)
  values (auth.uid(), p_device_id, p_platform, now())
  on conflict (user_id) do update
    set device_id = excluded.device_id,
        platform  = excluded.platform,
        updated_at = now();
end; $$;

-- App opened or resumed: true if this phone is still the active one.
-- Accounts that never recorded a phone (signed in before this update)
-- record the current phone instead of being signed out.
create or replace function public.check_active_device(
  p_device_id text, p_platform text default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare cur text;
begin
  if auth.uid() is null then return false; end if;
  select device_id into cur from public.active_devices where user_id = auth.uid();
  if cur is null then
    perform public.claim_active_device(p_device_id, p_platform);
    return true;
  end if;
  if cur = p_device_id then
    update public.active_devices set updated_at = now()
     where user_id = auth.uid();
    return true;
  end if;
  return false;
end; $$;

revoke all on function public.claim_active_device(text, text) from public, anon;
revoke all on function public.check_active_device(text, text) from public, anon;
grant execute on function public.claim_active_device(text, text) to authenticated;
grant execute on function public.check_active_device(text, text) to authenticated;

-- Live sign-out: the old phone hears the change at once.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public' and tablename = 'active_devices') then
    execute 'alter publication supabase_realtime add table public.active_devices';
  end if;
end $$;

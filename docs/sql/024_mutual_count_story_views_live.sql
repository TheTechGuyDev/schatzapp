-- 024: Mutual Contacts shows only a number (nobody can list who they are),
-- and story viewers appear live. Safe to run more than once.

-- 1. How many people we have both saved (number only).
create or replace function public.mutual_contacts_count(p_other uuid)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select count(distinct mine.contact_user_id)::int
    from public.contacts_directory mine
    join public.contacts_directory theirs
      on theirs.contact_user_id = mine.contact_user_id
     and theirs.owner_id = p_other
   where auth.uid() is not null
     and mine.owner_id = auth.uid()
     and mine.contact_user_id is not null
     and mine.contact_user_id <> auth.uid()
     and mine.contact_user_id <> p_other;
$$;
revoke all on function public.mutual_contacts_count(uuid) from public, anon;
grant execute on function public.mutual_contacts_count(uuid) to authenticated;

-- 2. The old list version is removed, so the names can't be fetched.
drop function if exists public.mutual_contacts(uuid);

-- 3. New story views are sent to the app straight away.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public' and tablename = 'status_views') then
    alter publication supabase_realtime add table public.status_views;
  end if;
end $$;

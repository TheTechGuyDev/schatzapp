-- 075: Stories are shared only between people who saved EACH OTHER
-- with a name (not just a number, and not by only opening a chat).
-- Enforced by the database, so no app or API call can get round it.
-- The owner's own rules (hidden from, phone number, custom) still apply
-- on top. Safe to run more than once.

create or replace function public._saved_with_name(p_owner uuid, p_contact uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.contacts c
     where c.owner_id = p_owner
       and c.contact_user_id = p_contact
       and nullif(btrim(coalesce(c.saved_name, '')), '') is not null
       and lower(btrim(c.saved_name)) <> 'null'
       and btrim(c.saved_name) ~ '[^0-9+() -]'
  );
$$;
revoke all on function public._saved_with_name(uuid, uuid) from public, anon;

create or replace function public.can_view_stories_of(p_owner uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case
    when auth.uid() is null then false
    when p_owner = auth.uid() then true
    -- Both must have saved each other with a name.
    when not (public._saved_with_name(auth.uid(), p_owner)
              and public._saved_with_name(p_owner, auth.uid()))
      then false
    when exists (select 1 from public.status_hidden_from h
                  where h.owner_id = p_owner and h.hidden_user_id = auth.uid())
      then false
    else case coalesce((select s.view_visibility from public.story_settings s
                         where s.user_id = p_owner limit 1), 'everyone')
      when 'phone_number' then exists (
        select 1 from public.contacts c
         where c.owner_id = p_owner and c.contact_user_id = auth.uid())
      when 'custom' then exists (
        select 1 from public.story_custom_viewers v
         where v.owner_id = p_owner and v.viewer_id = auth.uid())
      else true
    end
  end;
$$;
revoke all on function public.can_view_stories_of(uuid) from public, anon;
grant execute on function public.can_view_stories_of(uuid) to authenticated;

-- The policy from 028 already uses can_view_stories_of; recreate it so
-- this file also works on its own.
drop policy if exists statuses_who_can_view on public.statuses;
create policy statuses_who_can_view on public.statuses
  as restrictive for select to authenticated
  using (public.can_view_stories_of(user_id));

-- New stories reach friends at once: send statuses changes live
-- (each person only receives the stories the rule above lets them see).
do $$ begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime'
                    and schemaname = 'public' and tablename = 'statuses') then
    alter publication supabase_realtime add table public.statuses;
  end if;
end $$;

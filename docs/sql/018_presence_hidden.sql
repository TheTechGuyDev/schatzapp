-- 018: tells the app whether a person hides their online status
-- (Ghost mode, Full Ghost mode or "last seen: nobody"), without exposing
-- any other privacy setting. Safe to run more than once.

create or replace function public.presence_hidden(p_user uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select coalesce((
    select coalesce(ghost_mode, false)
        or coalesce(full_ghost_mode, false)
        or coalesce(last_seen_visibility::text, 'everyone') = 'nobody'
      from public.privacy_settings
     where user_id = p_user
  ), false);
$$;

revoke all on function public.presence_hidden(uuid) from public, anon;
grant execute on function public.presence_hidden(uuid) to authenticated;

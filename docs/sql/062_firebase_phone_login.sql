-- 062 Phone sign-in with Firebase SMS codes
-- Run AFTER 061. Used only by the `firebase-auth` edge function (service role).
-- Finds the SchatzApp account for a phone number and says if it is suspended.

create or replace function public._fa_user_by_phone(p_phone text)
returns table (id uuid, banned boolean)
language sql stable security definer set search_path = public, auth as $$
  select u.id, coalesce(u.banned_until > now(), false)
    from auth.users u
   where u.phone = regexp_replace(coalesce(p_phone, ''), '\D', '', 'g')
     and u.deleted_at is null
   order by u.created_at
   limit 1;
$$;
revoke all on function public._fa_user_by_phone(text) from public, anon, authenticated;
grant execute on function public._fa_user_by_phone(text) to service_role;

notify pgrst, 'reload schema';

-- Check: your own number should be found (replace with your number, digits only).
-- select * from public._fa_user_by_phone('2347011803036');

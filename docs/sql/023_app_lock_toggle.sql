-- 023: App Lock toggle in Privacy. The app asks for the App Password on
-- open only when the user has turned App Lock on (off for everyone by
-- default). Safe to run more than once. Only the signed-in user's own row.

alter table public.profiles
  add column if not exists app_lock_enabled boolean not null default false;

-- Is App Lock on, and does this user have an App Password?
create or replace function public.app_lock_state()
returns json
language sql
stable
security definer
set search_path = public
as $$
  select json_build_object(
    'enabled', coalesce(p.app_lock_enabled, false),
    'has_password', p.app_password_hash is not null and p.app_password_hash <> ''
  )
    from public.profiles p
   where p.id = auth.uid();
$$;
revoke all on function public.app_lock_state() from public, anon;
grant execute on function public.app_lock_state() to authenticated;

-- Turn App Lock on or off. Turning it on needs an App Password.
create or replace function public.set_app_lock(p_on boolean)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_has boolean;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  select app_password_hash is not null and app_password_hash <> ''
    into v_has
    from public.profiles
   where id = auth.uid();
  if coalesce(p_on, false) and not coalesce(v_has, false) then
    raise exception 'Set an App Password first, then turn on App Lock.';
  end if;
  update public.profiles
     set app_lock_enabled = coalesce(p_on, false)
   where id = auth.uid();
  return public.app_lock_state();
end;
$$;
revoke all on function public.set_app_lock(boolean) from public, anon;
grant execute on function public.set_app_lock(boolean) to authenticated;

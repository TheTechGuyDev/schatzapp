-- 011: Two-step verification PIN + phone number check (Change Phone Number)
-- Safe to run more than once. Uses pgcrypto (enabled by default on Supabase).

create extension if not exists pgcrypto with schema extensions;

-- PINs live in their own table: RLS on with NO policies, so the app can
-- never read hashes. Only the functions below (security definer) touch it.
create table if not exists public.user_two_step (
  user_id         uuid primary key references auth.users(id) on delete cascade,
  pin_hash        text not null,
  email           text,
  failed_attempts integer not null default 0,
  locked_until    timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
alter table public.user_two_step enable row level security;
revoke all on public.user_two_step from anon, authenticated;

create or replace function public.two_step_status()
returns json
language sql
security definer
set search_path = public
as $$
  select json_build_object(
    'enabled', exists (select 1 from public.user_two_step where user_id = auth.uid()),
    'email',  (select email from public.user_two_step where user_id = auth.uid())
  );
$$;

create or replace function public.set_two_step_pin(
  p_pin text,
  p_email text default null,
  p_current_pin text default null
)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_row public.user_two_step;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if p_pin !~ '^[0-9]{6}$' then raise exception 'PIN must be 6 digits'; end if;

  select * into v_row from public.user_two_step where user_id = auth.uid();
  if found then
    if v_row.locked_until is not null and v_row.locked_until > now() then
      raise exception 'Too many wrong PINs. Try again later.';
    end if;
    if p_current_pin is null or crypt(p_current_pin, v_row.pin_hash) <> v_row.pin_hash then
      update public.user_two_step
         set failed_attempts = failed_attempts + 1,
             locked_until = case when failed_attempts + 1 >= 5
                                 then now() + interval '15 minutes' end
       where user_id = auth.uid();
      raise exception 'Current PIN is wrong';
    end if;
  end if;

  insert into public.user_two_step (user_id, pin_hash, email)
  values (auth.uid(), crypt(p_pin, gen_salt('bf')), nullif(trim(p_email), ''))
  on conflict (user_id) do update
     set pin_hash = excluded.pin_hash,
         email = excluded.email,
         failed_attempts = 0,
         locked_until = null,
         updated_at = now();
  return true;
end;
$$;

create or replace function public.verify_two_step_pin(p_pin text)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_row public.user_two_step;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into v_row from public.user_two_step where user_id = auth.uid();
  if not found then return true; end if; -- two-step is off

  if v_row.locked_until is not null and v_row.locked_until > now() then
    raise exception 'Too many wrong PINs. Try again in 15 minutes.';
  end if;

  if crypt(p_pin, v_row.pin_hash) = v_row.pin_hash then
    update public.user_two_step
       set failed_attempts = 0, locked_until = null
     where user_id = auth.uid();
    return true;
  end if;

  update public.user_two_step
     set failed_attempts = failed_attempts + 1,
         locked_until = case when failed_attempts + 1 >= 5
                             then now() + interval '15 minutes' end
   where user_id = auth.uid();
  return false;
end;
$$;

create or replace function public.disable_two_step(p_pin text)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if not public.verify_two_step_pin(p_pin) then
    raise exception 'Wrong PIN';
  end if;
  delete from public.user_two_step where user_id = auth.uid();
  return true;
end;
$$;

-- Change Phone Number: is this number already used by someone else?
-- p_phone: digits only, with country code (e.g. 2348012345678)
create or replace function public.phone_number_in_use(p_phone text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
     where id <> auth.uid()
       and regexp_replace(coalesce(phone_number, ''), '\D', '', 'g')
           = regexp_replace(p_phone, '\D', '', 'g')
  ) or exists (
    select 1 from auth.users
     where id <> auth.uid()
       and regexp_replace(coalesce(phone, ''), '\D', '', 'g')
           = regexp_replace(p_phone, '\D', '', 'g')
  );
$$;

revoke all on function public.two_step_status() from public;
revoke all on function public.set_two_step_pin(text, text, text) from public;
revoke all on function public.verify_two_step_pin(text) from public;
revoke all on function public.disable_two_step(text) from public;
revoke all on function public.phone_number_in_use(text) from public;
grant execute on function public.two_step_status() to authenticated;
grant execute on function public.set_two_step_pin(text, text, text) to authenticated;
grant execute on function public.verify_two_step_pin(text) to authenticated;
grant execute on function public.disable_two_step(text) to authenticated;
grant execute on function public.phone_number_in_use(text) to authenticated;

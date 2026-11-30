-- 013: Close Account (trusted contacts + lock requests)
-- Run once in the Supabase SQL Editor.

create extension if not exists pgcrypto with schema extensions;

-- Each user's 2 trusted contacts (digits only, with country code).
create table if not exists public.trusted_contacts (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  contact1   text not null,
  contact2   text not null,
  updated_at timestamptz not null default now()
);

alter table public.trusted_contacts enable row level security;

drop policy if exists trusted_contacts_select_own on public.trusted_contacts;
create policy trusted_contacts_select_own on public.trusted_contacts
  for select to authenticated using (user_id = auth.uid());

drop policy if exists trusted_contacts_delete_own on public.trusted_contacts;
create policy trusted_contacts_delete_own on public.trusted_contacts
  for delete to authenticated using (user_id = auth.uid());

-- Saving goes through this function so numbers are cleaned and checked.
create or replace function public.save_trusted_contacts(p_contact1 text, p_contact2 text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a text := regexp_replace(coalesce(p_contact1, ''), '\D', '', 'g');
  b text := regexp_replace(coalesce(p_contact2, ''), '\D', '', 'g');
  mine text;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if length(a) < 8 or length(b) < 8 or length(a) > 15 or length(b) > 15 then
    raise exception 'Enter valid phone numbers with country code';
  end if;
  if a = b then
    raise exception 'Choose two different people';
  end if;
  select regexp_replace(coalesce(phone_number, ''), '\D', '', 'g') into mine
    from public.profiles where id = auth.uid();
  if mine <> '' and (a = mine or b = mine) then
    raise exception 'A trusted contact cannot be your own number';
  end if;

  insert into public.trusted_contacts (user_id, contact1, contact2, updated_at)
  values (auth.uid(), a, b, now())
  on conflict (user_id) do update
    set contact1 = excluded.contact1,
        contact2 = excluded.contact2,
        updated_at = now();
end;
$$;

revoke all on function public.save_trusted_contacts(text, text) from public, anon;
grant execute on function public.save_trusted_contacts(text, text) to authenticated;

-- Codes sent to a trusted contact. Only the Edge Function (service role) reads/writes.
create table if not exists public.account_lock_requests (
  id           uuid primary key default gen_random_uuid(),
  target_user  uuid not null references auth.users(id) on delete cascade,
  slot         int  not null check (slot in (1, 2)),
  reason       text,
  code_hash    text not null,
  attempts     int  not null default 0,
  expires_at   timestamptz not null,
  used_at      timestamptz,
  requester_ip text,
  created_at   timestamptz not null default now()
);

create index if not exists account_lock_requests_target_idx
  on public.account_lock_requests (target_user, created_at desc);
create index if not exists account_lock_requests_ip_idx
  on public.account_lock_requests (requester_ip, created_at desc);

alter table public.account_lock_requests enable row level security;
-- No policies on purpose: app users cannot see codes.

-- Mark locked accounts so support can find and unlock them.
alter table public.profiles add column if not exists locked_by_close_account_at timestamptz;

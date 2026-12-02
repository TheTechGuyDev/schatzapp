-- 016: Delete account, wallet (donations, limits), chat actions (clear chat,
-- group permissions/prefs, scheduled messages), server-side two-step,
-- support unlock, and the media clean-up queue for disappearing messages.
-- Run once in the Supabase SQL Editor.

create extension if not exists pgcrypto with schema extensions;

------------------------------------------------------------------------
-- 1. DELETE MY ACCOUNT (the Edge Function delete-account then removes the
--    login itself). Refused while the wallet still holds money.
------------------------------------------------------------------------
alter table public.profiles
  add column if not exists account_deleted_at timestamptz;

create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'Not signed in'; end if;
  if exists (select 1 from public.wallets
              where user_id = me
                and (coalesce(schatz_balance, 0) > 0 or coalesce(balance, 0) > 0)) then
    raise exception 'Your wallet still has money. Send or spend it before deleting your account, or contact support.';
  end if;

  update public.conversation_participants
     set left_at = now()
   where user_id = me and left_at is null;
  delete from public.contacts where owner_id = me;
  update public.statuses set expires_at = now() where user_id = me and expires_at > now();
  delete from public.links where user_id = me;
  delete from public.user_devices where user_id = me;
  delete from public.trusted_contacts where user_id = me;
  delete from public.profile_hidden_bio where user_id = me;
  delete from public.user_two_step where user_id = me;
  update public.wallets set wallet_status = 'closed' where user_id = me;

  update public.profiles
     set full_name = 'Deleted account',
         username = null,
         phone_number = null,
         avatar_url = null,
         about_text = null,
         app_password_hash = null,
         is_online = false,
         account_deleted_at = now()
   where id = me;
end; $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

------------------------------------------------------------------------
-- 2. DONATIONS: Schatz goes to the SchatzApp donations account
--    (donation_pool); the admin pays causes out from there.
--    Needs the wallet PIN verified in the last few minutes.
------------------------------------------------------------------------
create table if not exists public.donation_pool (
  cause      text primary key,
  total_sfz  numeric not null default 0,
  updated_at timestamptz not null default now()
);
alter table public.donation_pool enable row level security;

create table if not exists public.wallet_donations (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  cause           text not null,
  sfz_amount      numeric not null check (sfz_amount > 0),
  local_amount    numeric not null default 0,
  reference       text not null unique,
  idempotency_key text unique,
  created_at      timestamptz not null default now()
);
alter table public.wallet_donations enable row level security;
drop policy if exists wallet_donations_own on public.wallet_donations;
create policy wallet_donations_own on public.wallet_donations
  for select to authenticated using (user_id = auth.uid());

create or replace function public.donate_schatz(
  p_cause text,
  p_sfz_amount numeric,
  p_local_amount numeric,
  p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  w public.wallets;
  ref text;
  cause text := lower(trim(coalesce(p_cause, '')));
  local_amt numeric := greatest(coalesce(p_local_amount, 0), 0);
begin
  if me is null then raise exception 'Not signed in'; end if;
  if cause not in ('schatzapp', 'unicef', 'red_cross', 'other') then
    raise exception 'Choose a cause';
  end if;
  if p_sfz_amount is null or p_sfz_amount <= 0 or p_sfz_amount > 1000000 then
    raise exception 'Enter a valid amount';
  end if;

  select reference into ref from public.wallet_donations
   where idempotency_key = p_idempotency_key and user_id = me;
  if found then
    return jsonb_build_object('success', true, 'reference', ref, 'duplicate', true);
  end if;

  select * into w from public.wallets where user_id = me for update;
  if not found then raise exception 'Wallet not found'; end if;
  if coalesce(w.wallet_status, 'active') in ('closed', 'frozen', 'blocked') then
    raise exception 'Your wallet cannot send right now';
  end if;
  if w.pin_verified_until is null or w.pin_verified_until < now() then
    raise exception 'Enter your wallet PIN again';
  end if;
  if coalesce(w.schatz_balance, 0) < p_sfz_amount then
    raise exception 'Not enough Schatz in your wallet';
  end if;

  ref := 'DON-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.wallets
     set schatz_balance = schatz_balance - p_sfz_amount,
         balance = greatest(coalesce(balance, 0) - local_amt, 0),
         updated_at = now()
   where id = w.id;

  begin
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, me, 'donation', 'completed', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('cause', cause, 'local_amount', local_amt),
            p_idempotency_key);
  exception when check_violation then
    -- older type list: record it as money sent out, marked as a donation
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, me, 'send_money_out', 'completed', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('donation', true, 'cause', cause,
                               'local_amount', local_amt,
                               'recipient_handle', 'Donation'),
            p_idempotency_key);
  end;

  insert into public.wallet_donations
    (user_id, cause, sfz_amount, local_amount, reference, idempotency_key)
  values (me, cause, p_sfz_amount, local_amt, ref, p_idempotency_key);

  insert into public.donation_pool (cause, total_sfz, updated_at)
  values (cause, p_sfz_amount, now())
  on conflict (cause) do update
    set total_sfz = public.donation_pool.total_sfz + excluded.total_sfz,
        updated_at = now();

  return jsonb_build_object('success', true, 'reference', ref);
end; $$;
revoke all on function public.donate_schatz(text, numeric, numeric, text) from public, anon;
grant execute on function public.donate_schatz(text, numeric, numeric, text) to authenticated;

------------------------------------------------------------------------
-- 3. WALLET LIMITS from the server (same numbers the page showed).
------------------------------------------------------------------------
create table if not exists public.wallet_limits (
  tier                text primary key,   -- 'verified' | 'unverified'
  single_deposit_sfz  numeric not null,
  daily_deposit_sfz   numeric not null,
  monthly_deposit_sfz numeric not null,
  single_transfer_sfz numeric not null,
  daily_transfer_sfz  numeric not null,
  monthly_transfer_sfz numeric not null
);
alter table public.wallet_limits enable row level security;
drop policy if exists wallet_limits_read on public.wallet_limits;
create policy wallet_limits_read on public.wallet_limits
  for select to authenticated using (true);

insert into public.wallet_limits values
  ('verified',   1000000, 1000000, 10000000, 500000, 1500000, 45000000),
  ('unverified', 6000,    6000,    10000,    1500,   1500,    6000)
on conflict (tier) do nothing;

create or replace function public.get_my_wallet_limits()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  w public.wallets;
  t text;
  l public.wallet_limits;
  sent_today numeric; sent_month numeric; dep_today numeric; dep_month numeric;
begin
  if me is null then raise exception 'Not signed in'; end if;
  select * into w from public.wallets where user_id = me;
  t := case when lower(coalesce(w.kyc_status, '')) in ('verified', 'approved')
            then 'verified' else 'unverified' end;
  select * into l from public.wallet_limits where tier = t;

  select coalesce(sum(amount) filter (where created_at >= date_trunc('day', now())), 0),
         coalesce(sum(amount) filter (where created_at >= date_trunc('month', now())), 0)
    into sent_today, sent_month
    from public.wallet_transactions
   where user_id = me and status = 'completed'
     and type in ('send_money_out', 'donation', 'airtime', 'data',
                  'giftcard_purchase', 'airtime_purchase', 'data_purchase');
  select coalesce(sum(amount) filter (where created_at >= date_trunc('day', now())), 0),
         coalesce(sum(amount) filter (where created_at >= date_trunc('month', now())), 0)
    into dep_today, dep_month
    from public.wallet_transactions
   where user_id = me and status = 'completed' and type = 'topup';

  return jsonb_build_object(
    'tier', t,
    'single_deposit', l.single_deposit_sfz, 'daily_deposit', l.daily_deposit_sfz,
    'monthly_deposit', l.monthly_deposit_sfz,
    'single_transfer', l.single_transfer_sfz, 'daily_transfer', l.daily_transfer_sfz,
    'monthly_transfer', l.monthly_transfer_sfz,
    'deposited_today', dep_today, 'deposited_month', dep_month,
    'sent_today', sent_today, 'sent_month', sent_month);
end; $$;
grant execute on function public.get_my_wallet_limits() to authenticated;

------------------------------------------------------------------------
-- 4. CHAT ACTIONS
------------------------------------------------------------------------
-- My own per-chat switches (mute notifications, save media to gallery).
create or replace function public.set_my_chat_prefs(
  p_conversation_id uuid, p_muted boolean default null, p_save_to_gallery boolean default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.conversation_participants
     set is_muted = coalesce(p_muted, is_muted),
         save_to_gallery = coalesce(p_save_to_gallery, save_to_gallery)
   where conversation_id = p_conversation_id and user_id = auth.uid();
end; $$;
grant execute on function public.set_my_chat_prefs(uuid, boolean, boolean) to authenticated;

-- Group: only admins can send messages.
alter table public.conversations
  add column if not exists only_admins_send boolean not null default false;

create or replace function public._is_group_admin(p_conversation_id uuid, p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.conversations c
                  where c.id = p_conversation_id and c.created_by = p_user)
      or exists (select 1 from public.conversation_participants cp
                  where cp.conversation_id = p_conversation_id
                    and cp.user_id = p_user and cp.left_at is null
                    and cp.role::text in ('admin', 'creator', 'owner'));
$$;

create or replace function public.set_group_only_admins(p_conversation_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public._is_group_admin(p_conversation_id, auth.uid()) then
    raise exception 'Only group admins can change this';
  end if;
  update public.conversations set only_admins_send = p_on, updated_at = now()
   where id = p_conversation_id and type = 'group';
end; $$;
grant execute on function public.set_group_only_admins(uuid, boolean) to authenticated;

create or replace function public.messages_only_admins()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.conversations
              where id = new.conversation_id and type = 'group' and only_admins_send)
     and not public._is_group_admin(new.conversation_id, new.sender_id) then
    raise exception 'Only admins can send messages in this group' using errcode = 'P0001';
  end if;
  return new;
end; $$;
drop trigger if exists messages_only_admins on public.messages;
create trigger messages_only_admins
  before insert on public.messages
  for each row execute function public.messages_only_admins();

-- Scheduled messages: sent automatically at the chosen time.
create table if not exists public.scheduled_messages (
  id              uuid primary key default gen_random_uuid(),
  conversation_id uuid not null,
  sender_id       uuid not null references auth.users(id) on delete cascade,
  content         text not null,
  send_at         timestamptz not null,
  status          text not null default 'scheduled', -- scheduled | sent | failed | cancelled
  error           text,
  created_at      timestamptz not null default now()
);
create index if not exists scheduled_messages_due_idx
  on public.scheduled_messages (status, send_at);
alter table public.scheduled_messages enable row level security;
drop policy if exists scheduled_messages_own on public.scheduled_messages;
create policy scheduled_messages_own on public.scheduled_messages
  for select to authenticated using (sender_id = auth.uid());

create or replace function public.schedule_message(
  p_conversation_id uuid, p_content text, p_send_at timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if coalesce(trim(p_content), '') = '' then raise exception 'Write a message'; end if;
  if p_send_at < now() then raise exception 'Pick a time in the future'; end if;
  if not exists (select 1 from public.conversation_participants
                  where conversation_id = p_conversation_id
                    and user_id = auth.uid() and left_at is null) then
    raise exception 'You are not in this chat';
  end if;
  insert into public.scheduled_messages (conversation_id, sender_id, content, send_at)
  values (p_conversation_id, auth.uid(), left(trim(p_content), 4000), p_send_at)
  returning id into new_id;
  return new_id;
end; $$;
grant execute on function public.schedule_message(uuid, text, timestamptz) to authenticated;

create or replace function public.cancel_scheduled_message(p_id uuid)
returns void language sql security definer set search_path = public as $$
  update public.scheduled_messages set status = 'cancelled'
   where id = p_id and sender_id = auth.uid() and status = 'scheduled';
$$;
grant execute on function public.cancel_scheduled_message(uuid) to authenticated;

-- Sends everything that is due. Runs every minute (pg_cron, below) and
-- is also called by the app while open.
create or replace function public.send_due_scheduled_messages()
returns integer language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
begin
  for r in select * from public.scheduled_messages
            where status = 'scheduled' and send_at <= now()
            order by send_at limit 200
            for update skip locked loop
    begin
      insert into public.messages (conversation_id, sender_id, message_type, content)
      values (r.conversation_id, r.sender_id, 'text', r.content);
      update public.scheduled_messages set status = 'sent' where id = r.id;
      n := n + 1;
    exception when others then
      update public.scheduled_messages set status = 'failed', error = sqlerrm where id = r.id;
    end;
  end loop;
  return n;
end; $$;
grant execute on function public.send_due_scheduled_messages() to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'send_due_scheduled_messages';
    perform cron.schedule('send_due_scheduled_messages', '* * * * *',
                          'select public.send_due_scheduled_messages()');
  end if;
exception when others then null;
end $$;

------------------------------------------------------------------------
-- 5. TWO-STEP VERIFICATION ON THE SERVER: until the PIN is entered on a
--    new login, that session cannot send messages or open the wallet.
------------------------------------------------------------------------
create table if not exists public.two_step_sessions (
  session_id  text primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  verified_at timestamptz not null default now()
);
alter table public.two_step_sessions enable row level security;

create or replace function public._mark_two_step_session()
returns void language plpgsql security definer set search_path = public as $$
declare sid text := coalesce(auth.jwt() ->> 'session_id', '');
begin
  if auth.uid() is null or sid = '' then return; end if;
  insert into public.two_step_sessions (session_id, user_id)
  values (sid, auth.uid())
  on conflict (session_id) do update set verified_at = now();
end; $$;

create or replace function public.two_step_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is null
      or not exists (select 1 from public.user_two_step where user_id = auth.uid())
      or coalesce(auth.jwt() ->> 'session_id', '') = ''
      or exists (select 1 from public.two_step_sessions
                  where session_id = auth.jwt() ->> 'session_id'
                    and user_id = auth.uid());
$$;
grant execute on function public.two_step_ok() to authenticated;

-- verify / set now also mark this login as passed.
create or replace function public.verify_two_step_pin(p_pin text)
returns boolean language plpgsql security definer
set search_path = public, extensions as $$
declare v_row public.user_two_step;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into v_row from public.user_two_step where user_id = auth.uid();
  if not found then return true; end if;
  if v_row.locked_until is not null and v_row.locked_until > now() then
    raise exception 'Too many wrong PINs. Try again in 15 minutes.';
  end if;
  if crypt(p_pin, v_row.pin_hash) = v_row.pin_hash then
    update public.user_two_step set failed_attempts = 0, locked_until = null
     where user_id = auth.uid();
    perform public._mark_two_step_session();
    return true;
  end if;
  update public.user_two_step
     set failed_attempts = failed_attempts + 1,
         locked_until = case when failed_attempts + 1 >= 5
                             then now() + interval '15 minutes' end
   where user_id = auth.uid();
  return false;
end; $$;

create or replace function public.two_step_session_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select public.two_step_ok();
$$;
grant execute on function public.two_step_session_ok() to authenticated;

-- Mark the session that turns two-step ON as passed, so it is not locked out.
create or replace function public.two_step_after_set()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.user_id = auth.uid() then perform public._mark_two_step_session(); end if;
  return new;
end; $$;
drop trigger if exists two_step_after_set on public.user_two_step;
create trigger two_step_after_set
  after insert or update of pin_hash on public.user_two_step
  for each row execute function public.two_step_after_set();

drop policy if exists messages_two_step on public.messages;
create policy messages_two_step on public.messages
  as restrictive for insert to authenticated
  with check (public.two_step_ok());

drop policy if exists wallets_two_step on public.wallets;
create policy wallets_two_step on public.wallets
  as restrictive for select to authenticated
  using (public.two_step_ok());

------------------------------------------------------------------------
-- 6. SUPPORT: unlock an account locked through Close Account.
--    Run in the SQL Editor:  select public.unlock_account('2348012345678');
------------------------------------------------------------------------
create or replace function public.unlock_account(p_phone text)
returns text language plpgsql security definer set search_path = public, auth as $$
declare uid uuid;
begin
  select id into uid from auth.users
   where regexp_replace(coalesce(phone, ''), '\D', '', 'g')
       = regexp_replace(p_phone, '\D', '', 'g')
   limit 1;
  if uid is null then return 'No account with that phone number'; end if;
  update auth.users set banned_until = null where id = uid;
  update public.profiles set locked_by_close_account_at = null where id = uid;
  return 'Unlocked';
end; $$;
revoke all on function public.unlock_account(text) from public, anon, authenticated;

------------------------------------------------------------------------
-- 7. DISAPPEARING MESSAGES: files of expired messages are queued and
--    removed from storage by the Edge Function purge-expired-media.
------------------------------------------------------------------------
create table if not exists public.storage_purge_queue (
  id         bigserial primary key,
  bucket     text not null default 'chat-media',
  path       text not null,
  created_at timestamptz not null default now()
);
alter table public.storage_purge_queue enable row level security;

create or replace function public.messages_queue_media_purge()
returns trigger language plpgsql security definer set search_path = public as $$
declare p text;
begin
  if old.expires_at is not null and old.expires_at <= now()
     and coalesce(old.media_url, '') like '%/chat-media/%' then
    p := split_part(split_part(old.media_url, '/chat-media/', 2), '?', 1);
    if p <> '' then
      insert into public.storage_purge_queue (bucket, path) values ('chat-media', p);
    end if;
  end if;
  return old;
end; $$;
drop trigger if exists messages_queue_media_purge on public.messages;
create trigger messages_queue_media_purge
  before delete on public.messages
  for each row execute function public.messages_queue_media_purge();

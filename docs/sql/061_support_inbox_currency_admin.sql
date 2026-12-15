-- 061 Fix round: support timers, SchatzPay inbox with AI, payments,
--     Schatz everywhere, payment list rules, admin overview, staff roles.
-- Run AFTER 060.

------------------------------------------------------------------------
-- 0. ADMIN STAFF ROLES AND ADMIN AUDIT LOG
------------------------------------------------------------------------
-- New staff roles: Director (everything, including staff), Manager
-- (everything except staff), Customer support (support chats, merchant
-- inbox and flags). Main, Reviewer, Finance and Support stay.
alter table public.sp_admins drop constraint if exists sp_admins_role_check;
alter table public.sp_admins add constraint sp_admins_role_check
  check (role in ('main', 'director', 'manager', 'reviewer', 'finance', 'support', 'customer_support'));

create or replace function public.sp_is_main_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.sp_admins where user_id = auth.uid() and role in ('main', 'director'));
$$;

create or replace function public.sp_admin_has(p_roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.sp_admins
                  where user_id = auth.uid()
                    and (role in ('main', 'director', 'manager')
                         or role = any(p_roles)
                         or (role = 'customer_support' and 'support' = any(p_roles))));
$$;

create or replace function public.sp_admin_add(p_account text, p_role text default 'reviewer')
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid; mains int;
begin
  if not public.sp_is_main_admin() then raise exception 'Only a main admin or a Director can add staff'; end if;
  if p_role not in ('main', 'director', 'manager', 'reviewer', 'finance', 'support', 'customer_support') then
    raise exception 'Unknown role';
  end if;
  select w.user_id into uid from public.wallets w
   where upper(w.schatz_account_number) = upper(trim(p_account)) limit 1;
  if uid is null then raise exception 'SchatzWallet account not found'; end if;
  if p_role not in ('main', 'director') then
    select count(*) into mains from public.sp_admins where role in ('main', 'director') and user_id <> uid;
    if mains = 0 then raise exception 'There must be at least one main admin or Director'; end if;
  end if;
  insert into public.sp_admins (user_id, role, added_by)
  values (uid, p_role, auth.uid())
  on conflict (user_id) do update set role = excluded.role;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_add(text, text) from public, anon;
grant execute on function public.sp_admin_add(text, text) to authenticated;

create table if not exists public.sp_admin_audit (
  id          uuid primary key default gen_random_uuid(),
  actor_id    uuid references auth.users(id) on delete set null,
  actor_name  text,
  action      text not null,
  merchant_id uuid references public.merchants(id) on delete set null,
  details     text,
  created_at  timestamptz not null default now()
);
create index if not exists sp_admin_audit_time on public.sp_admin_audit (created_at desc);
alter table public.sp_admin_audit enable row level security;
grant all on public.sp_admin_audit to service_role;

create or replace function public._sp_admin_log(p_action text, p_merchant uuid, p_details text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  insert into public.sp_admin_audit (actor_id, actor_name, action, merchant_id, details)
  values (auth.uid(),
          coalesce((select coalesce(full_name, username) from public.profiles where id = auth.uid()), 'Admin'),
          p_action, p_merchant, left(p_details, 1000));
end $$;
revoke all on function public._sp_admin_log(text, uuid, text) from public, anon, authenticated;

-- Staff changes.
create or replace function public._sp_audit_admins()
returns trigger language plpgsql security definer set search_path = public as $$
declare who text;
begin
  select coalesce(p.full_name, p.username, w.schatz_account_number) into who
    from public.profiles p left join public.wallets w on w.user_id = p.id
   where p.id = coalesce(new.user_id, old.user_id);
  if tg_op = 'INSERT' then
    perform public._sp_admin_log('staff_added', null, coalesce(who, 'Someone') || ' added as ' || new.role);
  elsif tg_op = 'UPDATE' and new.role is distinct from old.role then
    perform public._sp_admin_log('staff_role', null, coalesce(who, 'Someone') || ': ' || old.role || ' to ' || new.role);
  elsif tg_op = 'DELETE' then
    perform public._sp_admin_log('staff_removed', null, coalesce(who, 'Someone') || ' removed (' || old.role || ')');
  end if;
  return null;
end $$;
drop trigger if exists sp_audit_admins on public.sp_admins;
create trigger sp_audit_admins after insert or update or delete on public.sp_admins
  for each row execute function public._sp_audit_admins();

-- Merchant approvals, rejections and suspensions by admins.
create or replace function public._sp_audit_merchant_status()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status and public.sp_is_admin() then
    perform public._sp_admin_log('merchant_' || new.status, new.id,
      new.business_name || ': ' || coalesce(old.status, '') || ' to ' || new.status);
  end if;
  return null;
end $$;
drop trigger if exists sp_audit_merchant_status on public.merchants;
create trigger sp_audit_merchant_status after update of status on public.merchants
  for each row execute function public._sp_audit_merchant_status();

-- Fee and limit changes.
create or replace function public._sp_audit_settings()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._sp_admin_log('fees_changed', null,
    'Fees and limits updated: ' || (
      select string_agg(k || ' ' || coalesce(to_jsonb(old)->>k, '') || ' to ' || coalesce(to_jsonb(new)->>k, ''), ', ')
        from jsonb_object_keys(to_jsonb(new)) k
       where k not in ('updated_at', 'id') and to_jsonb(new)->k is distinct from to_jsonb(old)->k));
  return null;
end $$;
drop trigger if exists sp_audit_settings on public.schatzpay_settings;
create trigger sp_audit_settings after update on public.schatzpay_settings
  for each row execute function public._sp_audit_settings();

-- Safety flag decisions.
create or replace function public._sp_audit_flags()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    perform public._sp_admin_log('flag_' || new.status, new.merchant_id,
      replace(new.source, '_', ' ') || ' flag marked ' || new.status);
  end if;
  return null;
end $$;
drop trigger if exists sp_audit_flags on public.safety_flags;
create trigger sp_audit_flags after update of status on public.safety_flags
  for each row execute function public._sp_audit_flags();

-- Inbox: who accepted and resolved.
create or replace function public._sp_audit_threads()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status and new.status in ('answering', 'resolved') then
    perform public._sp_admin_log('inbox_' || new.status, new.merchant_id,
      case new.status when 'answering' then 'Joined the chat' else 'Resolved the chat' end);
  end if;
  return null;
end $$;

create or replace function public.sp_admin_audit_list(p_limit int default 300)
returns setof public.sp_admin_audit language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['__managers_only__']) then raise exception 'Not allowed'; end if;
  return query select * from public.sp_admin_audit order by created_at desc limit least(greatest(p_limit, 1), 1000);
end $$;
revoke all on function public.sp_admin_audit_list(int) from public, anon;
grant execute on function public.sp_admin_audit_list(int) to authenticated;


------------------------------------------------------------------------
-- 1. SUPPORT: 10-minute auto-close runs every minute on its own
------------------------------------------------------------------------
-- The rule (already in sp_support_sweep): while the AI or an agent is
-- answering, if the team wrote last and the customer has not replied for
-- 10 minutes, the case closes. A late reply from the team never closes it.
do $$
begin
  create extension if not exists pg_cron;
exception when others then
  raise notice 'pg_cron could not be switched on here: %', sqlerrm;
end $$;
do $$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'schatzpay-support-sweep';
  perform cron.schedule('schatzpay-support-sweep', '* * * * *', 'select public.sp_support_sweep()');
exception when others then
  raise notice 'pg_cron not scheduled: %', sqlerrm;
end $$;

------------------------------------------------------------------------
-- 2. SCHATZPAY INBOX WORKS LIKE BUSINESS SUPPORT (AI first, then a person)
------------------------------------------------------------------------
alter table public.merchant_admin_messages drop constraint if exists merchant_admin_messages_sender_check;
alter table public.merchant_admin_messages
  add constraint merchant_admin_messages_sender_check check (sender in ('merchant', 'admin', 'ai', 'system'));

create table if not exists public.merchant_admin_threads (
  merchant_id      uuid primary key references public.merchants(id) on delete cascade,
  status           text not null default 'ai' check (status in ('ai', 'waiting', 'answering', 'resolved')),
  assigned_to      uuid references auth.users(id) on delete set null,
  assigned_name    text,
  last_merchant_at timestamptz,
  last_admin_at    timestamptz,
  updated_at       timestamptz not null default now()
);
alter table public.merchant_admin_threads enable row level security;
drop policy if exists merchant_admin_threads_read on public.merchant_admin_threads;
create policy merchant_admin_threads_read on public.merchant_admin_threads
  for select to authenticated using (
    public.sp_is_member(merchant_id, array['owner', 'director', 'manager'])
    or public.sp_admin_has(array['support']));
grant select on public.merchant_admin_threads to authenticated;
grant all on public.merchant_admin_threads to service_role;

-- What the SchatzPay assistant knows (set by admins under "Train AI").
create table if not exists public.sp_admin_ai (
  id         int primary key default 1 check (id = 1),
  enabled    boolean not null default true,
  notes      text not null default '',
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.sp_admin_ai (id) values (1) on conflict do nothing;
alter table public.sp_admin_ai enable row level security;
grant all on public.sp_admin_ai to service_role;

create or replace function public.sp_admin_ai_get()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  return (select jsonb_build_object('enabled', enabled, 'notes', notes, 'updated_at', updated_at)
            from public.sp_admin_ai where id = 1);
end $$;
revoke all on function public.sp_admin_ai_get() from public, anon;
grant execute on function public.sp_admin_ai_get() to authenticated;

create or replace function public.sp_admin_ai_save(p_enabled boolean, p_notes text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  update public.sp_admin_ai
     set enabled = coalesce(p_enabled, true), notes = left(coalesce(p_notes, ''), 8000),
         updated_by = auth.uid(), updated_at = now()
   where id = 1;
  perform public._sp_admin_log('ai_trained', null, 'Updated what the SchatzPay assistant knows');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_ai_save(boolean, text) from public, anon;
grant execute on function public.sp_admin_ai_save(boolean, text) to authenticated;

-- Merchant writes to SchatzPay.
create or replace function public.sp_contact_admin(p_merchant uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b text := btrim(coalesce(p_body, '')); t public.merchant_admin_threads;
  v_ai boolean := coalesce((select enabled from public.sp_admin_ai where id = 1), false);
begin
  if not public.sp_is_member(p_merchant, array['owner', 'director', 'manager']) then
    raise exception 'Only the owner, Directors and Managers can contact SchatzPay';
  end if;
  if b = '' then raise exception 'Type a message'; end if;
  insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body)
  values (p_merchant, 'merchant', me,
          coalesce((select coalesce(full_name, username) from public.profiles where id = me), 'Merchant'),
          left(b, 4000));
  insert into public.merchant_admin_threads (merchant_id, status, last_merchant_at)
  values (p_merchant, case when v_ai then 'ai' else 'waiting' end, now())
  on conflict (merchant_id) do update
     set last_merchant_at = now(), updated_at = now(),
         status = case when merchant_admin_threads.status = 'resolved'
                       then case when v_ai then 'ai' else 'waiting' end
                       else merchant_admin_threads.status end,
         assigned_to = case when merchant_admin_threads.status = 'resolved' then null
                            else merchant_admin_threads.assigned_to end,
         assigned_name = case when merchant_admin_threads.status = 'resolved' then null
                              else merchant_admin_threads.assigned_name end
  returning * into t;
  return jsonb_build_object('success', true, 'status', t.status);
end $$;
revoke all on function public.sp_contact_admin(uuid, text) from public, anon;
grant execute on function public.sp_contact_admin(uuid, text) to authenticated;

-- Merchant asks for a person.
create or replace function public.sp_inbox_ask_human(p_merchant uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner', 'director', 'manager']) then raise exception 'Not allowed'; end if;
  update public.merchant_admin_threads set status = 'waiting', updated_at = now()
   where merchant_id = p_merchant and status = 'ai';
  if found then
    insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
    values (p_merchant, 'system', 'SchatzPay',
            'You''re in the queue. A member of the SchatzPay team will join shortly.');
  end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_inbox_ask_human(uuid) from public, anon;
grant execute on function public.sp_inbox_ask_human(uuid) to authenticated;

-- The assistant's reply (edge function, service role).
create or replace function public.sp_inbox_ai_reply(p_merchant uuid, p_body text, p_handoff boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
  values (p_merchant, 'ai', 'SchatzPay Assistant', left(p_body, 4000));
  update public.merchant_admin_threads set last_admin_at = now(), updated_at = now() where merchant_id = p_merchant;
  if p_handoff then
    update public.merchant_admin_threads set status = 'waiting' where merchant_id = p_merchant and status = 'ai';
    insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
    values (p_merchant, 'system', 'SchatzPay',
            'You''re in the queue. A member of the SchatzPay team will join shortly.');
  end if;
end $$;
revoke all on function public.sp_inbox_ai_reply(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.sp_inbox_ai_reply(uuid, text, boolean) to service_role;

-- Admin accepts the chat.
create or replace function public.sp_admin_inbox_accept(p_merchant uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_name text := public._sp_first_name(auth.uid());
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  insert into public.merchant_admin_threads (merchant_id, status, assigned_to, assigned_name)
  values (p_merchant, 'answering', auth.uid(), v_name)
  on conflict (merchant_id) do update
     set status = 'answering', assigned_to = auth.uid(), assigned_name = v_name, updated_at = now();
  insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
  values (p_merchant, 'system', 'SchatzPay',
          v_name || ' from SchatzPay has joined the conversation and will assist you.');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_inbox_accept(uuid) from public, anon;
grant execute on function public.sp_admin_inbox_accept(uuid) to authenticated;

-- Admin replies (joins automatically if nobody has).
create or replace function public.sp_admin_inbox_reply(p_merchant uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare b text := btrim(coalesce(p_body, '')); t public.merchant_admin_threads;
  v_name text := public._sp_first_name(auth.uid());
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Only Support admins can reply'; end if;
  if b = '' then raise exception 'Type a message'; end if;
  select * into t from public.merchant_admin_threads where merchant_id = p_merchant;
  if t.merchant_id is null or t.status <> 'answering' or t.assigned_to is distinct from auth.uid() then
    perform public.sp_admin_inbox_accept(p_merchant);
  end if;
  insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body)
  values (p_merchant, 'admin', auth.uid(), v_name, left(b, 4000));
  update public.merchant_admin_threads set last_admin_at = now(), updated_at = now() where merchant_id = p_merchant;
  update public.merchant_admin_messages set read_at = now()
   where merchant_id = p_merchant and sender = 'merchant' and read_at is null;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_inbox_reply(uuid, text) from public, anon;
grant execute on function public.sp_admin_inbox_reply(uuid, text) to authenticated;

-- Admin finishes the chat.
create or replace function public.sp_admin_inbox_resolve(p_merchant uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  update public.merchant_admin_threads
     set status = 'resolved', updated_at = now()
   where merchant_id = p_merchant;
  insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
  values (p_merchant, 'system', 'SchatzPay',
          'This conversation has been resolved by ' || public._sp_first_name(auth.uid())
          || '. Send a message any time if you need more help.');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_inbox_resolve(uuid) from public, anon;
grant execute on function public.sp_admin_inbox_resolve(uuid) to authenticated;

-- The owner, Directors and Managers can mark SchatzPay's replies as read.
create or replace function public.sp_inbox_mark_read(p_merchant uuid, p_as_admin boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_as_admin then
    if not public.sp_admin_has(array['support']) then return; end if;
    update public.merchant_admin_messages set read_at = now()
     where merchant_id = p_merchant and sender = 'merchant' and read_at is null;
  else
    if not public.sp_is_member(p_merchant, array['owner', 'director', 'manager']) then return; end if;
    update public.merchant_admin_messages set read_at = now()
     where merchant_id = p_merchant and sender in ('admin', 'ai') and read_at is null;
  end if;
end $$;

drop function if exists public.sp_admin_inbox();
create function public.sp_admin_inbox()
returns table (merchant_id uuid, merchant_name text, verified boolean, logo_url text, last_body text,
               last_sender text, last_at timestamptz, unread bigint, status text, assigned_name text,
               assigned_to uuid)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Only Support admins'; end if;
  return query
  select m.id, m.business_name, m.verified, m.logo_url, lm.body, lm.sender, lm.created_at,
         (select count(*) from public.merchant_admin_messages x
           where x.merchant_id = m.id and x.sender = 'merchant' and x.read_at is null),
         coalesce(t.status, 'waiting'), t.assigned_name, t.assigned_to
    from public.merchants m
    join lateral (select x.body, x.sender, x.created_at from public.merchant_admin_messages x
                   where x.merchant_id = m.id order by x.created_at desc limit 1) lm on true
    left join public.merchant_admin_threads t on t.merchant_id = m.id
   order by lm.created_at desc;
end $$;
revoke all on function public.sp_admin_inbox() from public, anon;
grant execute on function public.sp_admin_inbox() to authenticated;

-- Existing chats start as "waiting" so the team sees them.
insert into public.merchant_admin_threads (merchant_id, status)
select distinct merchant_id, 'waiting' from public.merchant_admin_messages
on conflict (merchant_id) do nothing;

drop trigger if exists sp_audit_threads on public.merchant_admin_threads;
create trigger sp_audit_threads after update of status on public.merchant_admin_threads
  for each row execute function public._sp_audit_threads();

do $$
begin
  begin
    alter publication supabase_realtime add table public.merchant_admin_threads;
  exception when duplicate_object then null; end;
end $$;

------------------------------------------------------------------------
-- 3. FEES AND LIMITS IN SCHATZ (SFZ)
------------------------------------------------------------------------
-- Starting values are close to the old naira ones (about ₦1,700 = 1 EUR = 100 SFZ).
-- Change them any time on Admin > Fees and limits.
alter table public.schatzpay_settings add column if not exists fee_threshold_sfz numeric not null default 600;
alter table public.schatzpay_settings add column if not exists fee_below_sfz     numeric not null default 2.5;
alter table public.schatzpay_settings add column if not exists fee_above_sfz     numeric not null default 6;
alter table public.schatzpay_settings add column if not exists min_amount_sfz    numeric not null default 5;
alter table public.schatzpay_settings add column if not exists max_amount_sfz    numeric not null default 300000;

create or replace function public.sp_fee_sfz(p_amount_sfz numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select case when p_amount_sfz < s.fee_threshold_sfz then s.fee_below_sfz else s.fee_above_sfz end
    from public.schatzpay_settings s where s.id = 1;
$$;
grant execute on function public.sp_fee_sfz(numeric) to anon, authenticated, service_role;

create or replace function public.sp_admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['finance']) then
    raise exception 'Only a main admin, Director, Manager or Finance can change fees';
  end if;
  update public.schatzpay_settings set
    fee_threshold_sfz   = coalesce((p->>'fee_threshold_sfz')::numeric, fee_threshold_sfz),
    fee_below_sfz       = coalesce((p->>'fee_below_sfz')::numeric, fee_below_sfz),
    fee_above_sfz       = coalesce((p->>'fee_above_sfz')::numeric, fee_above_sfz),
    min_amount_sfz      = coalesce((p->>'min_amount_sfz')::numeric, min_amount_sfz),
    max_amount_sfz      = coalesce((p->>'max_amount_sfz')::numeric, max_amount_sfz),
    payment_ttl_minutes = coalesce((p->>'payment_ttl_minutes')::int, payment_ttl_minutes),
    updated_at = now()
  where id = 1;
end $$;
revoke all on function public.sp_admin_update_settings(jsonb) from public, anon;
grant execute on function public.sp_admin_update_settings(jsonb) to authenticated;

-- New payments: limits and fee in Schatz at today's rate (the edge function
-- passes the rate). The fee is charged again exactly when the customer pays.
create or replace function public.sp_create_payment(
  p_merchant uuid, p_amount_ngn numeric, p_reference text, p_description text,
  p_callback_url text, p_customer_email text, p_metadata jsonb, p_sfz_per_ngn numeric
) returns public.sp_payments
language plpgsql security definer set search_path = public, extensions as $$
declare m public.merchants; s public.schatzpay_settings; r public.sp_payments; v_sfz numeric;
begin
  select * into m from public.merchants where id = p_merchant;
  if not found then raise exception 'Merchant not found'; end if;
  if m.status <> 'approved' then raise exception 'Merchant account is not approved yet'; end if;
  if not public.sp_owner_has_plan(m.owner_id) then raise exception 'Merchant plan is not active'; end if;
  if p_sfz_per_ngn is null or p_sfz_per_ngn <= 0 or p_sfz_per_ngn > 1 then
    raise exception 'Could not price this payment';
  end if;
  select * into s from public.schatzpay_settings where id = 1;
  v_sfz := round(coalesce(p_amount_ngn, 0) * p_sfz_per_ngn, 2);
  if p_amount_ngn is null or v_sfz < s.min_amount_sfz or v_sfz > s.max_amount_sfz then
    raise exception 'Amount must be between % and % SFZ', s.min_amount_sfz, s.max_amount_sfz;
  end if;
  if p_callback_url is not null and p_callback_url <> '' and p_callback_url !~* '^https?://[^ ]+$' then
    raise exception 'callback_url must be a web address';
  end if;
  select * into r from public.sp_payments where merchant_id = p_merchant and reference = p_reference;
  if found then
    if r.status = 'pending' and r.expires_at > now() then return r; end if;
    raise exception 'This reference was already used';
  end if;
  insert into public.sp_payments (code, merchant_id, reference, amount_ngn, fee_ngn, description,
                                  customer_email, callback_url, metadata, expires_at)
  values ('sp_' || encode(gen_random_bytes(12), 'hex'), p_merchant, p_reference,
          round(p_amount_ngn, 2), round(public.sp_fee_sfz(v_sfz) / p_sfz_per_ngn, 2), p_description,
          p_customer_email, nullif(p_callback_url, ''), coalesce(p_metadata, '{}'::jsonb),
          now() + make_interval(mins => s.payment_ttl_minutes))
  returning * into r;
  return r;
end $$;
revoke all on function public.sp_create_payment(uuid,numeric,text,text,text,text,jsonb,numeric) from public, anon, authenticated;
grant execute on function public.sp_create_payment(uuid,numeric,text,text,text,text,jsonb,numeric) to service_role;

-- Charging: the fee comes from the Schatz fee table.
create or replace function public.sp_charge(p_payment uuid, p_payer uuid, p_sfz_per_ngn numeric,
                                            p_method text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p public.sp_payments; m public.merchants; w public.wallets;
  amt numeric; fee numeric; net numeric; ref text;
begin
  select * into p from public.sp_payments where id = p_payment for update;
  if not found then raise exception 'Payment not found'; end if;
  if p.status = 'success' then
    return jsonb_build_object('success', true, 'already_paid', true);
  end if;
  if p.status <> 'pending' then raise exception 'This payment is %', p.status; end if;
  if p.expires_at < now() then
    update public.sp_payments set status = 'expired' where id = p.id;
    raise exception 'This payment link has expired';
  end if;
  if p_sfz_per_ngn is null or p_sfz_per_ngn <= 0 or p_sfz_per_ngn > 1 then
    raise exception 'Could not price this payment';
  end if;

  select * into m from public.merchants where id = p.merchant_id for update;
  if m.status <> 'approved' then raise exception 'This merchant cannot receive payments now'; end if;
  if exists (select 1 from public.merchant_blocked_customers
              where merchant_id = m.id and user_id = p_payer) then
    raise exception 'You cannot pay this merchant';
  end if;

  select * into w from public.wallets where user_id = p_payer for update;
  if not found then raise exception 'Wallet not found'; end if;
  if lower(coalesce(w.wallet_status::text, 'active')) in ('closed', 'frozen', 'blocked', 'suspended') then
    raise exception 'Your wallet cannot pay right now';
  end if;
  if w.pin_verified_until is null or w.pin_verified_until < now() then
    raise exception 'Enter your wallet PIN again';
  end if;

  amt := round(p.amount_ngn * p_sfz_per_ngn, 2);
  -- Fees are set in Schatz (Fees and limits page).
  fee := round(public.sp_fee_sfz(amt), 2);
  net := amt - fee;
  if net <= 0 then raise exception 'Amount too small'; end if;
  if coalesce(w.schatz_balance, 0) < amt then raise exception 'Not enough Schatz in your wallet'; end if;
  ref := 'SPY-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  -- payer
  update public.wallets
     set schatz_balance = schatz_balance - amt,
         balance = case when upper(coalesce(w.currency::text, 'NGN')) = 'NGN'
                        then greatest(coalesce(balance, 0) - p.amount_ngn, 0) else balance end,
         pin_verified_until = null, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata,
     idempotency_key)
  values (w.id, p_payer, 'send_money_out', 'success', amt, 'SFZ',
          coalesce(w.schatz_balance, 0) - amt, ref,
          jsonb_build_object('schatzpay', 'payment', 'merchant', m.business_name,
                             'recipient_handle', m.business_name, 'amount_ngn', p.amount_ngn,
                             'merchant_reference', p.reference, 'payment_id', p.id),
          md5('sp-pay-' || p.id::text)::uuid);

  -- merchant
  update public.merchants set balance_sfz = balance_sfz + net, updated_at = now() where id = m.id;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, payment_id, note)
  values (m.id, 'payment', net, m.balance_sfz + net, p.id, p.reference);
  insert into public.sp_fee_ledger (payment_id, merchant_id, fee_ngn, fee_sfz)
  values (p.id, m.id, round(fee / p_sfz_per_ngn, 2), fee);

  update public.sp_payments set status = 'success', method = p_method, payer_user_id = p_payer,
         amount_sfz = amt, fee_sfz = fee, fee_ngn = round(fee / p_sfz_per_ngn, 2), paid_at = now()
   where id = p.id;
  update public.sp_approvals set status = 'used'
   where payment_id = p.id and status in ('pending', 'approved');
  return jsonb_build_object('success', true, 'reference', ref, 'amount_sfz', amt);
end; $$;
revoke all on function public.sp_charge(uuid, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.sp_charge(uuid, uuid, numeric, text) to service_role;


------------------------------------------------------------------------
-- 4. PAYMENT LIST RULES
------------------------------------------------------------------------
-- Where a payment came from: a payment link made on the dashboard, or the API.
alter table public.sp_payments add column if not exists source text not null default 'api'
  check (source in ('link', 'api'));
update public.sp_payments set source = 'link'
 where source = 'api' and (reference like 'LINK-%' or metadata->>'created_from' = 'dashboard');

-- Links past their time show as Expired (every minute, and whenever the list loads).
create or replace function public.sp_expire_payments()
returns void language sql security definer set search_path = public as $$
  update public.sp_payments set status = 'expired'
   where status = 'pending' and expires_at < now();
$$;
revoke all on function public.sp_expire_payments() from public, anon;
grant execute on function public.sp_expire_payments() to authenticated, service_role;
select public.sp_expire_payments();
do $$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'schatzpay-expire-payments';
  perform cron.schedule('schatzpay-expire-payments', '* * * * *', 'select public.sp_expire_payments()');
exception when others then
  raise notice 'pg_cron not scheduled: %', sqlerrm;
end $$;

-- Merchant payments list:
--  * payment links: every status (paid, pending, expired, refunded)
--  * API payments: only successful ones (and their refunds)
drop function if exists public.sp_payment_list(uuid, int);
create function public.sp_payment_list(p_merchant uuid, p_limit int default 200)
returns table (id uuid, code text, reference text, amount numeric, currency text, amount_ngn numeric,
               fee_ngn numeric, amount_sfz numeric, fee_sfz numeric, refunded_ngn numeric, status text,
               method text, source text, description text, payer_user_id uuid, payer_name text,
               payer_account text, paid_at timestamptz, created_at timestamptz, expires_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  perform public.sp_expire_payments();
  return query
  select s.id, s.code, s.reference, coalesce(s.amount, s.amount_ngn), coalesce(s.currency, 'NGN'),
         s.amount_ngn, s.fee_ngn, s.amount_sfz, s.fee_sfz, s.refunded_ngn, s.status::text, s.method,
         s.source, case when s.description_hidden then null else s.description end, s.payer_user_id,
         coalesce(p.full_name, p.username), w.schatz_account_number, s.paid_at, s.created_at, s.expires_at
    from public.sp_payments s
    left join public.profiles p on p.id = s.payer_user_id
    left join public.wallets w on w.user_id = s.payer_user_id
   where s.merchant_id = p_merchant
     and (s.source = 'link' or s.status in ('success', 'refunded', 'partially_refunded'))
   order by s.created_at desc
   limit least(greatest(p_limit, 1), 1000);
end $$;
revoke all on function public.sp_payment_list(uuid, int) from public, anon;
grant execute on function public.sp_payment_list(uuid, int) to authenticated;

------------------------------------------------------------------------
-- 5. ADMIN OVERVIEW: THIS MONTH, HISTORY, TOP MERCHANTS (all in Schatz)
------------------------------------------------------------------------
-- Totals for one month (this month by default). Starts from zero each month.
create or replace function public.sp_admin_month_totals()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_from timestamptz := date_trunc('month', now());
begin
  if not public.sp_is_admin() then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'month', to_char(v_from, 'FMMonth YYYY'),
    'volume_sfz', coalesce((select sum(amount_sfz) from public.sp_payments
                             where status in ('success', 'refunded', 'partially_refunded') and paid_at >= v_from), 0),
    'fees_sfz', coalesce((select sum(fee_sfz) from public.sp_fee_ledger where created_at >= v_from), 0),
    'payments', (select count(*) from public.sp_payments
                  where status in ('success', 'refunded', 'partially_refunded') and paid_at >= v_from));
end $$;
revoke all on function public.sp_admin_month_totals() from public, anon;
grant execute on function public.sp_admin_month_totals() to authenticated;

-- Past months: money processed and fees earned.
create or replace function public.sp_admin_month_history(p_months int default 24)
returns table (month date, label text, volume_sfz numeric, fees_sfz numeric, payments bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Not allowed'; end if;
  return query
  with months as (
    select generate_series(date_trunc('month', now()) - make_interval(months => greatest(p_months, 1) - 1),
                           date_trunc('month', now()), interval '1 month')::date as m)
  select x.m, to_char(x.m, 'FMMonth YYYY'),
         coalesce((select sum(p.amount_sfz) from public.sp_payments p
                    where p.status in ('success', 'refunded', 'partially_refunded')
                      and p.paid_at >= x.m and p.paid_at < x.m + interval '1 month'), 0),
         coalesce((select sum(f.fee_sfz) from public.sp_fee_ledger f
                    where f.created_at >= x.m and f.created_at < x.m + interval '1 month'), 0),
         (select count(*) from public.sp_payments p
           where p.status in ('success', 'refunded', 'partially_refunded')
             and p.paid_at >= x.m and p.paid_at < x.m + interval '1 month')
    from months x
   where x.m < date_trunc('month', now())
   order by x.m desc;
end $$;
revoke all on function public.sp_admin_month_history(int) from public, anon;
grant execute on function public.sp_admin_month_history(int) to authenticated;

-- Top merchants by fees earned for SchatzPay.
-- p_period: today, week, month, year, all
create or replace function public.sp_admin_top_merchants(p_period text default 'month')
returns table (merchant_id uuid, merchant_name text, logo_url text, verified boolean, status text,
               fees_sfz numeric, volume_sfz numeric, payments bigint, last_paid_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare v_from timestamptz := case p_period
  when 'today' then date_trunc('day', now())
  when 'week'  then date_trunc('week', now())
  when 'month' then date_trunc('month', now())
  when 'year'  then date_trunc('year', now())
  else '-infinity'::timestamptz end;
begin
  if not public.sp_is_admin() then raise exception 'Not allowed'; end if;
  return query
  select m.id, m.business_name, m.logo_url, m.verified, m.status,
         coalesce(sum(p.fee_sfz), 0), coalesce(sum(p.amount_sfz), 0), count(p.id),
         (select max(x.paid_at) from public.sp_payments x
           where x.merchant_id = m.id and x.status in ('success', 'refunded', 'partially_refunded'))
    from public.merchants m
    left join public.sp_payments p
      on p.merchant_id = m.id and p.status in ('success', 'refunded', 'partially_refunded') and p.paid_at >= v_from
   where m.status in ('approved', 'suspended')
   group by m.id
   order by coalesce(sum(p.fee_sfz), 0) desc, coalesce(sum(p.amount_sfz), 0) desc, m.business_name
   limit 200;
end $$;
revoke all on function public.sp_admin_top_merchants(text) from public, anon;
grant execute on function public.sp_admin_top_merchants(text) to authenticated;

notify pgrst, 'reload schema';

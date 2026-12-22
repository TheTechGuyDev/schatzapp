-- 077: merchant accounts (owner on/off, 40-character alias, 18-month totals),
-- admin-started merchant chats, dashboard notifications and admin badges,
-- demo auto-credit for top-ups, fraud detection, and AI Companion memory
-- and check-ins.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. MERCHANT ACCOUNTS
------------------------------------------------------------------------
alter table public.sp_merchant_accounts
  add column if not exists suspended_by_admin boolean not null default false;

-- Alias: 8 words and 40 characters at most.
create or replace function public._sp_clean_alias(p text)
returns text language plpgsql immutable as $$
declare a text := nullif(regexp_replace(btrim(coalesce(p, '')), '\s+', ' ', 'g'), '');
begin
  if a is not null and array_length(string_to_array(a, ' '), 1) > 8 then
    raise exception 'Alias can be 8 words at most';
  end if;
  if a is not null and char_length(a) > 40 then
    raise exception 'Alias can be 40 characters at most';
  end if;
  return a;
end $$;

-- Totals reset every 18 months, counted from the day the account was made.
create or replace function public._sp_period_start(p_created timestamptz)
returns timestamptz language sql stable as $$
  select p_created + make_interval(months => (
           ((extract(year from age(now(), p_created)) * 12
             + extract(month from age(now(), p_created)))::int / 18) * 18));
$$;

create or replace function public._sp_account_received(p_account uuid, p_from timestamptz)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(round(sum(p.amount_sfz) / 100.0, 2), 0)
    from public.sp_payments p
   where p.account_id = p_account and p.status in ('success', 'partially_refunded')
     and (p_from is null or p.created_at >= p_from);
$$;
revoke all on function public._sp_account_received(uuid, timestamptz) from public, anon, authenticated;

create or replace function public.sp_accounts(p_merchant uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.merchants;
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  select * into m from public.merchants where id = p_merchant;
  return jsonb_build_object(
    'limit', m.account_limit,
    'business_name', m.business_name,
    'verified', m.verified and m.status = 'approved',
    'pending_request', exists (select 1 from public.sp_account_limit_requests
                                where merchant_id = p_merchant and status = 'pending'),
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'account_number', a.account_number, 'alias', a.alias,
               'status', a.status, 'suspended_by_admin', a.suspended_by_admin,
               'created_at', a.created_at,
               'period_start', public._sp_period_start(a.created_at),
               'period_end', public._sp_period_start(a.created_at) + interval '18 months',
               'received_eur', public._sp_account_received(a.id, public._sp_period_start(a.created_at)),
               'received_total_eur', public._sp_account_received(a.id, null),
               'payments', (select count(*) from public.sp_payments p
                             where p.account_id = a.id and p.status in ('success', 'partially_refunded')
                               and p.created_at >= public._sp_period_start(a.created_at)),
               'linked', coalesce((select jsonb_agg(jsonb_build_object(
                             'user_id', l.user_id,
                             'name', coalesce(pr.full_name, pr.username, 'User'),
                             'username', pr.username) order by l.created_at)
                            from public.sp_account_links l
                            left join public.profiles pr on pr.id = l.user_id
                           where l.account_id = a.id), '[]'::jsonb))
             order by a.created_at)
        from public.sp_merchant_accounts a where a.merchant_id = p_merchant), '[]'::jsonb));
end $$;
revoke all on function public.sp_accounts(uuid) from public, anon;
grant execute on function public.sp_accounts(uuid) to authenticated;

drop function if exists public.sp_admin_accounts(text);
create function public.sp_admin_accounts(p_q text default '')
returns table (id uuid, account_number text, alias text, status text, suspended_by_admin boolean,
               merchant_id uuid, merchant_name text, created_at timestamptz,
               received_eur numeric, received_total_eur numeric, period_end timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  return query
  select a.id, a.account_number, a.alias, a.status, a.suspended_by_admin, m.id, m.business_name,
         a.created_at,
         public._sp_account_received(a.id, public._sp_period_start(a.created_at)),
         public._sp_account_received(a.id, null),
         public._sp_period_start(a.created_at) + interval '18 months'
    from public.sp_merchant_accounts a join public.merchants m on m.id = a.merchant_id
   where btrim(coalesce(p_q, '')) = ''
      or a.account_number ilike '%' || btrim(p_q) || '%'
      or m.business_name ilike '%' || btrim(p_q) || '%'
      or coalesce(a.alias, '') ilike '%' || btrim(p_q) || '%'
   order by a.created_at desc limit 300;
end $$;
revoke all on function public.sp_admin_accounts(text) from public, anon;
grant execute on function public.sp_admin_accounts(text) to authenticated;

-- Admin suspend / reactivate. An admin suspension can't be undone by the owner.
create or replace function public.sp_admin_set_account_status(p_account uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts;
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  if p_status not in ('active', 'suspended') then raise exception 'Bad status'; end if;
  update public.sp_merchant_accounts
     set status = p_status, suspended_by_admin = (p_status = 'suspended')
   where id = p_account returning * into a;
  if not found then raise exception 'Account not found'; end if;
  perform public._sp_audit(a.merchant_id, 'account_' || p_status,
    jsonb_build_object('account', a.account_number, 'by', 'SchatzPay Admin'));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_set_account_status(uuid, text) from public, anon;
grant execute on function public.sp_admin_set_account_status(uuid, text) to authenticated;

-- Owner turns an account off (not searchable, can't be paid) or back on.
create or replace function public.sp_owner_set_account_status(p_account uuid, p_active boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts;
begin
  select * into a from public.sp_merchant_accounts where id = p_account for update;
  if not found then raise exception 'Account not found'; end if;
  if not public.sp_is_member(a.merchant_id, array['owner']) then
    raise exception 'Only the owner can turn accounts on or off';
  end if;
  if a.suspended_by_admin then
    raise exception 'SchatzPay suspended this account. Contact SchatzPay to reactivate it.';
  end if;
  update public.sp_merchant_accounts
     set status = case when p_active then 'active' else 'suspended' end
   where id = p_account;
  perform public._sp_audit(a.merchant_id,
    case when p_active then 'account_reactivated' else 'account_deactivated' end,
    jsonb_build_object('account', a.account_number));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_owner_set_account_status(uuid, boolean) from public, anon;
grant execute on function public.sp_owner_set_account_status(uuid, boolean) to authenticated;

------------------------------------------------------------------------
-- 2. ADMIN STARTS A CHAT WITH A MERCHANT
------------------------------------------------------------------------
create or replace function public.sp_admin_inbox_start(p_merchant uuid, p_reason text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  b text := btrim(coalesce(p_body, ''));
  r text := btrim(coalesce(p_reason, ''));
  v_name text := public._sp_first_name(auth.uid());
begin
  if not public.sp_admin_has(array['support', 'reviewer']) then raise exception 'Not allowed'; end if;
  if r not in ('More accounts follow-up', 'Policy or compliance', 'Other') then
    raise exception 'Pick a reason';
  end if;
  if b = '' then raise exception 'Type a message'; end if;
  if not exists (select 1 from public.merchants where id = p_merchant) then
    raise exception 'Business not found';
  end if;
  insert into public.merchant_admin_threads (merchant_id, status, assigned_to, assigned_name)
  values (p_merchant, 'answering', auth.uid(), v_name)
  on conflict (merchant_id) do update
     set status = 'answering', assigned_to = auth.uid(), assigned_name = v_name, updated_at = now();
  insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
  values (p_merchant, 'system', 'SchatzPay', 'SchatzPay started this chat. Topic: ' || r);
  insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body)
  values (p_merchant, 'admin', auth.uid(), v_name, left(b, 4000));
  update public.merchant_admin_threads set last_admin_at = now(), updated_at = now()
   where merchant_id = p_merchant;
  perform public._sp_audit(p_merchant, 'admin_started_chat', jsonb_build_object('reason', r));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_inbox_start(uuid, text, text) from public, anon;
grant execute on function public.sp_admin_inbox_start(uuid, text, text) to authenticated;

------------------------------------------------------------------------
-- 3. DASHBOARD NOTIFICATIONS (+ admin badges)
------------------------------------------------------------------------
-- roles: who on the team may see it (null = everyone). Owners, Directors
-- and Managers always see everything.
create table if not exists public.sp_notices (
  id          uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  kind        text not null,
  page        text not null default 'overview',
  title       text not null,
  body        text,
  roles       text[],
  ref         text,
  created_at  timestamptz not null default now()
);
create index if not exists sp_notices_merchant_idx on public.sp_notices (merchant_id, created_at desc);
create unique index if not exists sp_notices_ref_once on public.sp_notices (merchant_id, kind, ref)
  where ref is not null;
alter table public.sp_notices enable row level security;

create table if not exists public.sp_notice_reads (
  notice_id uuid not null references public.sp_notices(id) on delete cascade,
  user_id   uuid not null references auth.users(id) on delete cascade,
  read_at   timestamptz not null default now(),
  primary key (notice_id, user_id)
);
alter table public.sp_notice_reads enable row level security;

create or replace function public._sp_can_see_notice(n public.sp_notices)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.merchant_members m
                  where m.merchant_id = n.merchant_id and m.user_id = auth.uid()
                    and (n.roles is null or m.role in ('owner', 'director', 'manager')
                         or m.role = any(n.roles)));
$$;
revoke all on function public._sp_can_see_notice(public.sp_notices) from public, anon;
grant execute on function public._sp_can_see_notice(public.sp_notices) to authenticated;

drop policy if exists sp_notices_read on public.sp_notices;
create policy sp_notices_read on public.sp_notices for select to authenticated
  using (public._sp_can_see_notice(sp_notices));

create or replace function public._sp_notify(p_merchant uuid, p_kind text, p_page text, p_title text,
                                             p_body text, p_roles text[], p_ref text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_merchant is null then return; end if;
  insert into public.sp_notices (merchant_id, kind, page, title, body, roles, ref)
  values (p_merchant, p_kind, p_page, left(p_title, 120), left(p_body, 300), p_roles, p_ref)
  on conflict do nothing;
end $$;
revoke all on function public._sp_notify(uuid, text, text, text, text, text[], text) from public, anon, authenticated;

create or replace function public.sp_notices(p_merchant uuid)
returns table (id uuid, kind text, page text, title text, body text, created_at timestamptz, read boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  return query
  select n.id, n.kind, n.page, n.title, n.body, n.created_at,
         exists (select 1 from public.sp_notice_reads r where r.notice_id = n.id and r.user_id = auth.uid())
    from public.sp_notices n
   where n.merchant_id = p_merchant and public._sp_can_see_notice(n)
     and n.created_at > now() - interval '60 days'
   order by n.created_at desc limit 100;
end $$;
revoke all on function public.sp_notices(uuid) from public, anon;
grant execute on function public.sp_notices(uuid) to authenticated;

-- p_ids null = mark everything as read.
create or replace function public.sp_notices_mark_read(p_merchant uuid, p_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  insert into public.sp_notice_reads (notice_id, user_id)
  select n.id, auth.uid() from public.sp_notices n
   where n.merchant_id = p_merchant and public._sp_can_see_notice(n)
     and (p_ids is null or n.id = any(p_ids))
  on conflict do nothing;
end $$;
revoke all on function public.sp_notices_mark_read(uuid, uuid[]) from public, anon;
grant execute on function public.sp_notices_mark_read(uuid, uuid[]) to authenticated;

do $$
begin
  begin
    alter publication supabase_realtime add table public.sp_notices;
  exception when duplicate_object then null; end;
end $$;

-- Triggers that create notices. Each one is wrapped so a notice can never
-- block a payment, refund or message.
create or replace function public._sp_notice_payment()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.status = 'success' and (tg_op = 'INSERT' or old.status is distinct from 'success') then
      perform public._sp_notify(new.merchant_id, 'payment', 'payments', 'Payment received',
        'SFZ ' || to_char(coalesce(new.amount_sfz, 0), 'FM999,999,999,990.00') || ' · ' || coalesce(new.reference, ''),
        array['refunds', 'support'], 'pay:' || new.id);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_payment on public.sp_payments;
create trigger sp_notice_payment after insert or update of status on public.sp_payments
  for each row execute function public._sp_notice_payment();

create or replace function public._sp_notice_refund()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    perform public._sp_notify(new.merchant_id, 'refund', 'refunds', 'Refund sent',
      'SFZ ' || to_char(coalesce(new.amount_sfz, 0), 'FM999,999,999,990.00') || ' refunded',
      array['refunds'], 'ref:' || new.id);
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_refund on public.sp_refunds;
create trigger sp_notice_refund after insert on public.sp_refunds
  for each row execute function public._sp_notice_refund();

create or replace function public._sp_notice_support()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.sender = 'customer' then
      perform public._sp_notify(new.merchant_id, 'support', 'support', 'New customer message',
        left(coalesce(new.body, ''), 120), array['support']);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_support on public.support_messages;
create trigger sp_notice_support after insert on public.support_messages
  for each row execute function public._sp_notice_support();

create or replace function public._sp_notice_contact()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.sender = 'admin' then
      perform public._sp_notify(new.merchant_id, 'contact', 'contact', 'SchatzPay replied',
        left(coalesce(new.body, ''), 120), array[]::text[]);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_contact on public.merchant_admin_messages;
create trigger sp_notice_contact after insert on public.merchant_admin_messages
  for each row execute function public._sp_notice_contact();

create or replace function public._sp_notice_limit_request()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.status is distinct from old.status and new.status in ('approved', 'declined') then
      perform public._sp_notify(new.merchant_id, 'account_request', 'accounts',
        case when new.status = 'approved' then 'More accounts approved' else 'Request for more accounts declined' end,
        case when new.status = 'approved' then 'You can now generate more merchant accounts.'
             else 'Open Contact SchatzPay for details.' end,
        array[]::text[], 'req:' || new.id || ':' || new.status);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_limit_request on public.sp_account_limit_requests;
create trigger sp_notice_limit_request after update of status on public.sp_account_limit_requests
  for each row execute function public._sp_notice_limit_request();

create or replace function public._sp_notice_account()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.suspended_by_admin is distinct from old.suspended_by_admin then
      perform public._sp_notify(new.merchant_id, 'account_status', 'accounts',
        case when new.suspended_by_admin then 'Account suspended by SchatzPay' else 'Account reactivated by SchatzPay' end,
        new.account_number || coalesce(' · ' || new.alias, ''), array[]::text[]);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_account on public.sp_merchant_accounts;
create trigger sp_notice_account after update on public.sp_merchant_accounts
  for each row execute function public._sp_notice_account();

create or replace function public._sp_notice_merchant()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.status is distinct from old.status then
      perform public._sp_notify(new.id, 'verification', 'settings',
        case new.status when 'approved' then 'Business approved'
                        when 'rejected' then 'Verification not approved'
                        when 'suspended' then 'Business suspended'
                        else 'Business status: ' || new.status end,
        coalesce(new.status_reason, ''), array[]::text[]);
    elsif new.verified is distinct from old.verified and new.verified then
      perform public._sp_notify(new.id, 'verification', 'settings', 'Your business is verified', '', array[]::text[]);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_merchant on public.merchants;
create trigger sp_notice_merchant after update of status, verified on public.merchants
  for each row execute function public._sp_notice_merchant();

create or replace function public._sp_notice_withdrawal()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.status is distinct from old.status and new.status in ('approved', 'declined') then
      perform public._sp_notify(new.merchant_id, 'withdrawal', 'settings',
        case when new.status = 'approved' then 'Withdrawal approved' else 'Withdrawal declined' end,
        'SFZ ' || to_char(coalesce(new.amount_sfz, 0), 'FM999,999,999,990.00'),
        array['director'], 'wd:' || new.id || ':' || new.status);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists sp_notice_withdrawal on public.merchant_withdrawals;
create trigger sp_notice_withdrawal after update of status on public.merchant_withdrawals
  for each row execute function public._sp_notice_withdrawal();

-- Plan notices: Merchant plan ending within 7 days (run daily by pg_cron).
create or replace function public.sp_plan_notices()
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.sp_notices (merchant_id, kind, page, title, body, roles, ref)
  select m.id, 'plan', 'settings', 'Merchant plan ends soon',
         'Your plan ends on ' || to_char(s.expires_at, 'DD Mon YYYY') || '. Renew in SchatzApp to keep payments on.',
         array[]::text[], 'plan:' || s.expires_at::date
    from public.merchants m
    join public.user_subscriptions s on s.user_id = m.owner_id and s.plan_id = 'merchant'
   where s.expires_at between now() and now() + interval '7 days'
  on conflict do nothing;
end $$;
revoke all on function public.sp_plan_notices() from public, anon, authenticated;

-- SchatzPay Admin menu badges.
create or replace function public.sp_admin_badges()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.sp_admins where user_id = auth.uid()) then
    raise exception 'Not allowed';
  end if;
  return jsonb_build_object(
    'merchants', (select count(*) from public.merchants
                   where status = 'pending' and kyc_submitted_at is not null),
    'flags', (select count(*) from public.safety_flags where status in ('hidden', 'flagged')),
    'account_requests', (select count(*) from public.sp_account_limit_requests where status = 'pending'));
end $$;
revoke all on function public.sp_admin_badges() from public, anon;
grant execute on function public.sp_admin_badges() to authenticated;

------------------------------------------------------------------------
-- 4. DEMO AUTO-CREDIT FOR TOP-UPS
------------------------------------------------------------------------
-- While no payment provider is connected, top-ups are credited at once.
-- Limits: SFZ 500,000 a top-up, SFZ 1,000,000 a user a day. Larger ones
-- wait for the admins as before. Turned off in SchatzApp Admin > Deposits.
insert into public.admin_settings (key, value, label, grp, critical, sort)
values ('demo_auto_credit', 'true', 'Demo auto-credit for top-ups', 'money', false, 1)
on conflict (key) do nothing;

create or replace function public.admin_demo_autocredit_get()
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if not public.admin_is_active() then raise exception 'Not allowed' using errcode = '42501'; end if;
  return coalesce((select value = 'true'::jsonb from public.admin_settings where key = 'demo_auto_credit'), false);
end $$;
revoke all on function public.admin_demo_autocredit_get() from public, anon;
grant execute on function public.admin_demo_autocredit_get() to authenticated;

create or replace function public.admin_demo_autocredit_set(p_on boolean, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare old jsonb;
begin
  perform public.admin_require('deposits.approve');
  perform public.admin_need_reason(p_reason);
  select value into old from public.admin_settings where key = 'demo_auto_credit';
  update public.admin_settings
     set value = to_jsonb(coalesce(p_on, false)), updated_at = now(), updated_name = public.admin_name()
   where key = 'demo_auto_credit';
  perform public.admin_log(case when p_on then 'Turned On Demo Auto-credit' else 'Turned Off Demo Auto-credit' end,
    'Deposits', 'Demo auto-credit for top-ups', p_reason,
    jsonb_build_object('value', old), jsonb_build_object('value', p_on));
end $$;
revoke all on function public.admin_demo_autocredit_set(boolean, text) from public, anon;
grant execute on function public.admin_demo_autocredit_set(boolean, text) to authenticated;

create or replace function public.credit_wallet_topup(
  p_amount_schatz numeric, p_reference text,
  p_method text default 'bank_transfer')
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  w record;
  v_demo boolean;
  v_today numeric;
begin
  if v_user_id is null then
    return json_build_object('success', false, 'message', 'Not authenticated');
  end if;
  if p_amount_schatz is null or p_amount_schatz <= 0 then
    return json_build_object('success', false, 'message', 'Invalid amount');
  end if;
  select id, balance, schatz_balance into w from public.wallets
   where user_id = v_user_id for update;
  if not found then
    return json_build_object('success', false, 'message', 'Wallet not found');
  end if;
  if exists (select 1 from public.wallet_topups where reference = p_reference) then
    return json_build_object('success', false, 'message', 'Duplicate reference');
  end if;

  v_demo := coalesce((select value = 'true'::jsonb from public.admin_settings where key = 'demo_auto_credit'), false);
  select coalesce(sum(amount_schatz), 0) into v_today from public.wallet_topups
   where user_id = v_user_id and status = 'completed' and decided_name = 'Demo auto-credit'
     and created_at > now() - interval '24 hours';

  if v_demo and p_amount_schatz <= 500000 and v_today + p_amount_schatz <= 1000000 then
    insert into public.wallet_topups (user_id, amount_schatz, method, reference, status,
                                      decided_name, decided_at, decision_note)
    values (v_user_id, p_amount_schatz, coalesce(p_method, 'bank_transfer'), p_reference, 'completed',
            'Demo auto-credit', now(), 'Credited automatically (demo, no payment provider yet)');
    update public.wallets
       set balance = balance + (p_amount_schatz / 100.0),
           schatz_balance = schatz_balance + p_amount_schatz,
           updated_at = now()
     where id = w.id;
    return json_build_object(
      'success', true,
      'pending', false,
      'status', 'completed',
      'message', 'Top-up successful. Your wallet has been credited.',
      'new_balance', w.balance + (p_amount_schatz / 100.0),
      'new_schatz_balance', w.schatz_balance + p_amount_schatz);
  end if;

  insert into public.wallet_topups (user_id, amount_schatz, method, reference, status)
  values (v_user_id, p_amount_schatz, coalesce(p_method, 'bank_transfer'),
          p_reference, 'pending');

  return json_build_object(
    'success', true,
    'pending', true,
    'status', 'pending',
    'message', 'Top-up received. Your wallet will be credited once your payment is confirmed.',
    'new_balance', w.balance,
    'new_schatz_balance', w.schatz_balance);
end $$;
revoke all on function public.credit_wallet_topup(numeric, text, text) from public, anon;
grant execute on function public.credit_wallet_topup(numeric, text, text) to authenticated;

------------------------------------------------------------------------
-- 5. FRAUD DETECTION
------------------------------------------------------------------------
-- Every change to a wallet's Schatz balance is recorded (in or out), so the
-- rules work for transfers, purchases, payments and top-ups alike.
--  R1 more than 7 cycles of €500+ in then out (within an hour) in 24h  medium
--  R2 new verified wallet (7 days) gets €4,000+ and sends €1,000+
--     out within 24h                                                  HIGH (hold)
--  R3 5+ failed transactions or wrong PINs in an hour                  medium
--  R4 money in, then 10 payments out within 30 minutes                 HIGH (hold + selfie)
--  R5 €500+ out within an hour of signing in on a new device           medium
-- HIGH: money out is held and the wallet is frozen until an admin releases it.
-- medium: flagged for admins only.
create table if not exists public.fraud_moves (
  id         bigserial primary key,
  user_id    uuid not null references auth.users(id) on delete cascade,
  delta_sfz  numeric not null,
  created_at timestamptz not null default now()
);
create index if not exists fraud_moves_user_idx on public.fraud_moves (user_id, created_at desc);
alter table public.fraud_moves enable row level security;

create table if not exists public.fraud_signals (
  id         bigserial primary key,
  user_id    uuid not null references auth.users(id) on delete cascade,
  kind       text not null,          -- failed_txn, pin_fail
  created_at timestamptz not null default now()
);
create index if not exists fraud_signals_user_idx on public.fraud_signals (user_id, created_at desc);
alter table public.fraud_signals enable row level security;

create table if not exists public.fraud_devices (
  user_id    uuid not null references auth.users(id) on delete cascade,
  device_id  text not null,
  platform   text,
  ip         text,
  user_agent text,
  first_seen timestamptz not null default now(),
  last_seen  timestamptz not null default now(),
  logins     int not null default 1,
  primary key (user_id, device_id)
);
alter table public.fraud_devices enable row level security;

create table if not exists public.fraud_events (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users(id) on delete cascade,
  rule         text not null check (rule in ('R1', 'R2', 'R3', 'R4', 'R5')),
  risk         text not null check (risk in ('medium', 'high')),
  status       text not null default 'open'
               check (status in ('open', 'selfie_needed', 'selfie_submitted', 'released', 'confirmed')),
  details      jsonb not null default '{}'::jsonb,
  selfie_path  text,
  created_at   timestamptz not null default now(),
  decided_by   uuid,
  decided_name text,
  decided_at   timestamptz,
  decision_note text
);
create unique index if not exists fraud_events_one_open
  on public.fraud_events (user_id, rule) where status in ('open', 'selfie_needed', 'selfie_submitted');
create index if not exists fraud_events_status_idx on public.fraud_events (status, created_at desc);
alter table public.fraud_events enable row level security;
drop policy if exists fraud_events_own on public.fraud_events;
create policy fraud_events_own on public.fraud_events for select to authenticated
  using (user_id = auth.uid());

create table if not exists public.fraud_notes (
  id         bigserial primary key,
  user_id    uuid not null references auth.users(id) on delete cascade,
  event_id   uuid references public.fraud_events(id) on delete set null,
  admin_id   uuid,
  admin_name text,
  note       text not null,
  created_at timestamptz not null default now()
);
alter table public.fraud_notes enable row level security;

-- Is money out held for this user?
create or replace function public._fraud_hold_state(p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from public.fraud_events where user_id = p_user and risk = 'high'
                  and status = 'selfie_needed') then 'selfie'
    when exists (select 1 from public.fraud_events where user_id = p_user and risk = 'high'
                  and status in ('open', 'selfie_submitted')) then 'hold'
    else null end;
$$;
revoke all on function public._fraud_hold_state(uuid) from public, anon, authenticated;

-- Released in the last 24h: don't trip the same rule again straight away.
create or replace function public._fraud_recently_released(p_user uuid, p_rule text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.fraud_events where user_id = p_user and rule = p_rule
                  and status = 'released' and decided_at > now() - interval '24 hours');
$$;
revoke all on function public._fraud_recently_released(uuid, text) from public, anon, authenticated;

-- R4: payments out since the latest money in (within 30 minutes).
create or replace function public._fraud_r4_count(p_user uuid)
returns int language sql stable security definer set search_path = public as $$
  with d as (select max(created_at) at from public.fraud_moves
              where user_id = p_user and delta_sfz > 0 and created_at > now() - interval '30 minutes')
  select coalesce((select count(*)::int from public.fraud_moves m, d
                    where d.at is not null and m.user_id = p_user and m.delta_sfz < 0
                      and m.created_at >= d.at and m.created_at <= d.at + interval '30 minutes'), 0);
$$;
revoke all on function public._fraud_r4_count(uuid) from public, anon, authenticated;

-- R2: a new verified wallet that received €4,000+ in the last 24 hours.
create or replace function public._fraud_r2_armed(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.wallets w
                  where w.user_id = p_user and w.created_at > now() - interval '7 days'
                    and lower(coalesce(w.kyc_status::text, '')) in ('verified', 'approved'))
     and coalesce((select sum(delta_sfz) from public.fraud_moves
                    where user_id = p_user and delta_sfz > 0
                      and created_at > now() - interval '24 hours'), 0) >= 400000;
$$;
revoke all on function public._fraud_r2_armed(uuid) from public, anon, authenticated;

create or replace function public._fraud_open(p_user uuid, p_rule text, p_risk text, p_status text, p_details jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public._fraud_recently_released(p_user, p_rule) then return; end if;
  insert into public.fraud_events (user_id, rule, risk, status, details)
  values (p_user, p_rule, p_risk, p_status, coalesce(p_details, '{}'::jsonb))
  on conflict do nothing;
end $$;
revoke all on function public._fraud_open(uuid, text, text, text, jsonb) from public, anon, authenticated;

-- Before a wallet's Schatz goes down: hold it if a HIGH rule applies.
create or replace function public._fraud_wallet_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_out numeric := coalesce(old.schatz_balance, 0) - coalesce(new.schatz_balance, 0);
  v_state text;
begin
  if v_out <= 0 or current_setting('schatz.admin_op', true) = 'on' then return new; end if;
  v_state := public._fraud_hold_state(new.user_id);
  if v_state = 'selfie' then
    raise exception 'FRAUD_SELFIE: For your safety, take a selfie to unlock your wallet.' using errcode = '42501';
  elsif v_state = 'hold' then
    raise exception 'FRAUD_HOLD: For your safety, payments from this wallet are on hold while our team checks it.'
      using errcode = '42501';
  end if;
  if public._fraud_r4_count(new.user_id) >= 9 and not public._fraud_recently_released(new.user_id, 'R4') then
    raise exception 'FRAUD_SELFIE: For your safety, take a selfie to unlock your wallet.' using errcode = '42501';
  end if;
  if v_out >= 100000 and public._fraud_r2_armed(new.user_id)
     and not public._fraud_recently_released(new.user_id, 'R2') then
    raise exception 'FRAUD_HOLD: For your safety, this payment is on hold while our team checks your wallet.'
      using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists a_fraud_wallet_guard on public.wallets;
create trigger a_fraud_wallet_guard before update of schatz_balance on public.wallets
  for each row execute function public._fraud_wallet_guard();

-- After: record the move and check the flag-only (medium) rules.
create or replace function public._fraud_wallet_after()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_delta numeric := coalesce(new.schatz_balance, 0) - coalesce(old.schatz_balance, 0);
  v_cycles int;
begin
  begin
    if v_delta = 0 then return new; end if;
    insert into public.fraud_moves (user_id, delta_sfz) values (new.user_id, v_delta);
    if v_delta < 0 then
      -- R4 reached on this payment: the next one needs a selfie.
      if public._fraud_r4_count(new.user_id) >= 9 then
        perform public._fraud_open(new.user_id, 'R4', 'high', 'selfie_needed',
          jsonb_build_object('payments_out', public._fraud_r4_count(new.user_id)));
      end if;
      -- R1: €500+ in, then most of it out within an hour, more than 7 times today.
      select count(*) into v_cycles from public.fraud_moves i
       where i.user_id = new.user_id and i.delta_sfz >= 50000 and i.created_at > now() - interval '24 hours'
         and (select coalesce(-sum(o.delta_sfz), 0) from public.fraud_moves o
               where o.user_id = new.user_id and o.delta_sfz < 0
                 and o.created_at between i.created_at and i.created_at + interval '1 hour') >= i.delta_sfz * 0.8;
      if v_cycles > 7 then
        perform public._fraud_open(new.user_id, 'R1', 'medium', 'open', jsonb_build_object('cycles_24h', v_cycles));
      end if;
      -- R5: €500+ out within an hour of signing in on a new device.
      if -v_delta >= 50000 and exists (
           select 1 from public.fraud_devices d
            where d.user_id = new.user_id and d.first_seen > now() - interval '1 hour'
              and exists (select 1 from public.fraud_devices o where o.user_id = new.user_id
                           and o.device_id <> d.device_id and o.first_seen < d.first_seen)) then
        perform public._fraud_open(new.user_id, 'R5', 'medium', 'open',
          jsonb_build_object('amount_sfz', -v_delta));
      end if;
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists z_fraud_wallet_after on public.wallets;
create trigger z_fraud_wallet_after after update of schatz_balance on public.wallets
  for each row execute function public._fraud_wallet_after();

-- R3: failed transactions and wrong PINs.
create or replace function public._fraud_signal_check(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare n int;
begin
  select count(*) into n from public.fraud_signals
   where user_id = p_user and created_at > now() - interval '1 hour';
  if n >= 5 then
    perform public._fraud_open(p_user, 'R3', 'medium', 'open', jsonb_build_object('failures_1h', n));
  end if;
end $$;
revoke all on function public._fraud_signal_check(uuid) from public, anon, authenticated;

create or replace function public._fraud_failed_txn()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if new.status::text = 'failed' and (tg_op = 'INSERT' or old.status::text is distinct from 'failed') then
      insert into public.fraud_signals (user_id, kind) values (new.user_id, 'failed_txn');
      perform public._fraud_signal_check(new.user_id);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists z_fraud_failed_txn on public.wallet_transactions;
create trigger z_fraud_failed_txn after insert or update of status on public.wallet_transactions
  for each row execute function public._fraud_failed_txn();

create or replace function public._fraud_pin_fail()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    if coalesce(new.pin_attempt_count, 0) > coalesce(old.pin_attempt_count, 0) then
      insert into public.fraud_signals (user_id, kind) values (new.user_id, 'pin_fail');
      perform public._fraud_signal_check(new.user_id);
    end if;
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists z_fraud_pin_fail on public.wallets;
create trigger z_fraud_pin_fail after update of pin_attempt_count on public.wallets
  for each row execute function public._fraud_pin_fail();

-- Devices and IP addresses (from the app's sign-in on a phone).
create or replace function public._fraud_device_seen()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  h json;
  v_ip text;
begin
  begin
    begin
      h := current_setting('request.headers', true)::json;
    exception when others then h := null; end;
    v_ip := nullif(split_part(coalesce(h->>'x-forwarded-for', h->>'x-real-ip', ''), ',', 1), '');
    insert into public.fraud_devices (user_id, device_id, platform, ip, user_agent)
    values (new.user_id, new.device_id, new.platform, v_ip, left(h->>'user-agent', 300))
    on conflict (user_id, device_id) do update
       set last_seen = now(), logins = fraud_devices.logins + 1,
           ip = coalesce(excluded.ip, fraud_devices.ip),
           user_agent = coalesce(excluded.user_agent, fraud_devices.user_agent),
           platform = coalesce(excluded.platform, fraud_devices.platform);
  exception when others then null; end;
  return new;
end $$;
drop trigger if exists z_fraud_device_seen on public.active_devices;
create trigger z_fraud_device_seen after insert or update of device_id, updated_at on public.active_devices
  for each row execute function public._fraud_device_seen();

-- The app calls this after a payment was held, so the hold is recorded.
create or replace function public.fraud_report_hold()
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please sign in'; end if;
  if public._fraud_r4_count(u) >= 9 then
    perform public._fraud_open(u, 'R4', 'high', 'selfie_needed',
      jsonb_build_object('payments_out', public._fraud_r4_count(u)));
  end if;
  if public._fraud_r2_armed(u) then
    perform public._fraud_open(u, 'R2', 'high', 'open', jsonb_build_object('new_wallet', true));
  end if;
  return jsonb_build_object('state', public._fraud_hold_state(u));
end $$;
revoke all on function public.fraud_report_hold() from public, anon;
grant execute on function public.fraud_report_hold() to authenticated;

create or replace function public.fraud_my_state()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('state', public._fraud_hold_state(auth.uid()));
$$;
revoke all on function public.fraud_my_state() from public, anon;
grant execute on function public.fraud_my_state() to authenticated;

-- Selfies: private bucket, the user's own folder.
insert into storage.buckets (id, name, public) values ('fraud-selfies', 'fraud-selfies', false)
on conflict (id) do nothing;
drop policy if exists fraud_selfies_upload on storage.objects;
create policy fraud_selfies_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'fraud-selfies' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists fraud_selfies_admin_read on storage.objects;
create policy fraud_selfies_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'fraud-selfies' and public.admin_has_perm('fraud.view'));

create or replace function public.fraud_submit_selfie(p_path text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please sign in'; end if;
  if p_path is null or split_part(p_path, '/', 1) <> u::text then raise exception 'Bad file'; end if;
  update public.fraud_events set selfie_path = p_path, status = 'selfie_submitted'
   where user_id = u and status = 'selfie_needed';
  if not found then raise exception 'No check is waiting for a selfie'; end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.fraud_submit_selfie(text) from public, anon;
grant execute on function public.fraud_submit_selfie(text) to authenticated;

-- Admin permissions.
insert into public.admin_permissions (key, grp, label, sensitive, sort) values
  ('fraud.view', 'Fraud', 'View fraud alerts', true, 1),
  ('fraud.manage', 'Fraud', 'Release or confirm fraud cases', true, 2)
on conflict (key) do nothing;
insert into public.admin_role_permissions (role_id, permission_key)
select distinct rp.role_id, p.k
  from public.admin_role_permissions rp
  cross join (values ('fraud.view'), ('fraud.manage')) p(k)
 where rp.permission_key = 'transactions.trace'
on conflict do nothing;

create or replace function public.admin_fraud_overview(p_status text default 'open')
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.admin_require('fraud.view');
  return jsonb_build_object(
    'counts', jsonb_build_object(
      'open', (select count(*) from public.fraud_events where status in ('open', 'selfie_needed', 'selfie_submitted')),
      'high', (select count(*) from public.fraud_events where risk = 'high'
                and status in ('open', 'selfie_needed', 'selfie_submitted')),
      'selfies', (select count(*) from public.fraud_events where status = 'selfie_submitted'),
      'released_30d', (select count(*) from public.fraud_events where status = 'released'
                        and decided_at > now() - interval '30 days'),
      'confirmed_30d', (select count(*) from public.fraud_events where status = 'confirmed'
                         and decided_at > now() - interval '30 days')),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', e.id, 'user_id', e.user_id, 'rule', e.rule, 'risk', e.risk, 'status', e.status,
               'details', e.details, 'created_at', e.created_at, 'decided_name', e.decided_name,
               'decided_at', e.decided_at, 'decision_note', e.decision_note,
               'has_selfie', e.selfie_path is not null,
               'user_name', p.full_name, 'username', p.username,
               'sfz_no', w.schatz_account_number) order by e.created_at desc)
        from public.fraud_events e
        left join public.profiles p on p.id = e.user_id
        left join public.wallets w on w.user_id = e.user_id
       where case coalesce(p_status, 'open')
               when 'open' then e.status in ('open', 'selfie_needed', 'selfie_submitted')
               when 'all' then true
               else e.status = p_status end), '[]'::jsonb));
end $$;
revoke all on function public.admin_fraud_overview(text) from public, anon;
grant execute on function public.admin_fraud_overview(text) to authenticated;

create or replace function public.admin_fraud_user(p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_require('fraud.view');
  perform public.admin_log('Viewed Record', 'Fraud', 'Opened fraud history', null, null, null,
    p_user, p_user::text, 'info');
  return jsonb_build_object(
    'events', coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at desc)
               from public.fraud_events e where e.user_id = p_user), '[]'::jsonb),
    'devices', coalesce((select jsonb_agg(to_jsonb(d) order by d.last_seen desc)
               from public.fraud_devices d where d.user_id = p_user), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at desc)
               from public.fraud_notes n where n.user_id = p_user), '[]'::jsonb),
    'moves', coalesce((select jsonb_agg(to_jsonb(m) order by m.created_at desc)
               from (select delta_sfz, created_at from public.fraud_moves
                      where user_id = p_user order by created_at desc limit 50) m), '[]'::jsonb),
    'kyc_selfie', (select k.selfie_url from public.kyc_submissions k where k.user_id = p_user
                    order by coalesce(k.reviewed_at, k.submitted_at, k.created_at) desc nulls last limit 1));
end $$;
revoke all on function public.admin_fraud_user(uuid) from public, anon;
grant execute on function public.admin_fraud_user(uuid) to authenticated;

create or replace function public.admin_fraud_note(p_user uuid, p_event uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_require('fraud.view');
  if length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'Write a note'; end if;
  insert into public.fraud_notes (user_id, event_id, admin_id, admin_name, note)
  values (p_user, p_event, auth.uid(), public.admin_name(), left(btrim(p_note), 2000));
  perform public.admin_log('Added Fraud Note', 'Fraud', left(btrim(p_note), 120), null, null, null,
    p_user, coalesce(p_event::text, p_user::text));
end $$;
revoke all on function public.admin_fraud_note(uuid, uuid, text) from public, anon;
grant execute on function public.admin_fraud_note(uuid, uuid, text) to authenticated;

-- release = money out works again; confirm = fraud, the wallet stays frozen
-- (all wallet actions blocked) and the user is flagged.
create or replace function public.admin_fraud_decide(p_event uuid, p_action text, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare e public.fraud_events;
begin
  perform public.admin_require('fraud.manage');
  perform public.admin_need_reason(p_reason);
  if p_action not in ('release', 'confirm') then raise exception 'Bad action'; end if;
  select * into e from public.fraud_events where id = p_event for update;
  if not found then raise exception 'Case not found'; end if;
  if e.status in ('released', 'confirmed') then raise exception 'This case is already closed'; end if;
  update public.fraud_events
     set status = case when p_action = 'release' then 'released' else 'confirmed' end,
         decided_by = auth.uid(), decided_name = public.admin_name(), decided_at = now(),
         decision_note = p_reason
   where id = p_event;
  if p_action = 'confirm' then
    insert into public.admin_user_state (user_id, wallet_blocks, wallet_reason, flagged, flag_reason, updated_by)
    values (e.user_id, array['transfers', 'airtime', 'giftcards', 'topups'], 'Fraud confirmed', true,
            'Fraud confirmed (' || e.rule || ')', auth.uid())
    on conflict (user_id) do update
       set wallet_blocks = array['transfers', 'airtime', 'giftcards', 'topups'],
           wallet_reason = 'Fraud confirmed', flagged = true,
           flag_reason = 'Fraud confirmed (' || e.rule || ')', updated_at = now(), updated_by = auth.uid();
    -- Keep money out held too.
    insert into public.fraud_events (user_id, rule, risk, status, details)
    values (e.user_id, e.rule, 'high', 'open', jsonb_build_object('after_confirmed', e.id))
    on conflict do nothing;
  end if;
  insert into public.fraud_notes (user_id, event_id, admin_id, admin_name, note)
  values (e.user_id, e.id, auth.uid(), public.admin_name(),
          case when p_action = 'release' then 'Released: ' else 'Confirmed fraud: ' end || p_reason);
  perform public.admin_log(case when p_action = 'release' then 'Released Fraud Hold' else 'Confirmed Fraud' end,
    'Fraud', e.rule || ' (' || e.risk || ')', p_reason, jsonb_build_object('status', e.status),
    jsonb_build_object('status', p_action), e.user_id, e.id::text);
end $$;
revoke all on function public.admin_fraud_decide(uuid, text, text) from public, anon;
grant execute on function public.admin_fraud_decide(uuid, text, text) to authenticated;

-- Side nav count for Fraud.
create or replace function public.admin_nav_counts()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.admin_is_active() then
    raise exception 'Not an active admin.' using errcode = '42501';
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'kyc', case when public.admin_has_perm('kyc.view') then
      (select count(*) from public.kyc_submissions where status = 'pending') end,
    'deposits', case when public.admin_has_perm('deposits.view') then
      (select count(*) from public.wallet_topups where status = 'pending') end,
    'support', case when public.admin_has_perm('support.view') then
      (select count(*) from public.support_requests where status = 'open') end,
    'chats', case when public.admin_has_perm('chats.view') then
      (select count(*) from public.app_support_cases c
        where c.status = 'waiting'
           or (c.status = 'answering' and exists (
                 select 1 from public.app_support_messages x
                  where x.case_id = c.id and x.sender = 'user'
                    and x.created_at > coalesce(c.staff_read_at, 'epoch'::timestamptz)))) end,
    'disputes', case when public.admin_has_perm('disputes.view') then
      (select count(*) from public.admin_cases where status in ('new', 'escalated')) end,
    'moderation', case when public.admin_has_perm('moderation.view') then
      (select count(*) from public.message_reports where status = 'pending') end,
    'wallets', case when public.admin_has_perm('wallets.view') then
      (select count(*) from public.admin_wallet_adjustments where status = 'pending') end,
    'fraud', case when public.admin_has_perm('fraud.view') then
      (select count(*) from public.fraud_events
        where status in ('open', 'selfie_needed', 'selfie_submitted')) end,
    'roles', case when public.admin_is_super() then
      (select count(*) from public.admin_users where onboarding_status = 'submitted') end,
    'settings', case when public.admin_has_perm('settings.view') then
      (select count(*) from public.admin_approvals where status = 'pending' and expires_at > now()) end));
end $$;
revoke all on function public.admin_nav_counts() from public, anon;
grant execute on function public.admin_nav_counts() to authenticated;

------------------------------------------------------------------------
-- 6. TRANSACTION TRACE: SchatzPay payments show provider and merchant
------------------------------------------------------------------------
create or replace function public.admin_txn_sp_info(p_ref text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.admin_require('transactions.view');
  select jsonb_build_object(
           'provider', 'SchatzPay',
           'merchant_name', m.business_name,
           'merchant_id', m.id,
           'account_number', a.account_number,
           'account_alias', a.alias,
           'sp_reference', p.sp_reference,
           'merchant_reference', p.reference,
           'description', p.description,
           'status', p.status)
    into r
    from public.sp_payments p
    join public.merchants m on m.id = p.merchant_id
    left join public.sp_merchant_accounts a on a.id = p.account_id
   where p.id::text = p_ref or p.sp_reference = p_ref or p.code = p_ref
   limit 1;
  return r;
end $$;
revoke all on function public.admin_txn_sp_info(text) from public, anon;
grant execute on function public.admin_txn_sp_info(text) to authenticated;

------------------------------------------------------------------------
-- 7. AI COMPANION: memory, check-ins, 18+ for boyfriend/girlfriend
------------------------------------------------------------------------
alter table public.ai_companions
  add column if not exists checkins_enabled boolean not null default true,
  add column if not exists checkins_per_day int not null default 2
    check (checkins_per_day between 0 and 3);

alter table public.ai_companion_messages
  add column if not exists is_checkin boolean not null default false;

create table if not exists public.ai_companion_memory (
  id           bigserial primary key,
  companion_id uuid not null references public.ai_companions(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  fact         text not null check (char_length(fact) <= 140),
  created_at   timestamptz not null default now()
);
create index if not exists ai_companion_memory_idx on public.ai_companion_memory (companion_id, created_at desc);
alter table public.ai_companion_memory enable row level security;
drop policy if exists ai_memory_own on public.ai_companion_memory;
create policy ai_memory_own on public.ai_companion_memory for select to authenticated
  using (user_id = auth.uid());
drop policy if exists ai_memory_delete_own on public.ai_companion_memory;
create policy ai_memory_delete_own on public.ai_companion_memory for delete to authenticated
  using (user_id = auth.uid());

create or replace function public.ai_memory_trim(p_companion uuid)
returns void language sql security definer set search_path = public as $$
  delete from public.ai_companion_memory
   where companion_id = p_companion
     and id not in (select id from public.ai_companion_memory where companion_id = p_companion
                     order by created_at desc limit 40);
$$;
revoke all on function public.ai_memory_trim(uuid) from public, anon, authenticated;
grant execute on function public.ai_memory_trim(uuid) to service_role;

-- Boyfriend and girlfriend companions: 18 and over only.
create or replace function public._ai_companion_age_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_age int;
begin
  if new.kind in ('boyfriend', 'girlfriend')
     and (tg_op = 'INSERT' or old.kind is distinct from new.kind) then
    v_age := nullif(public.user_wallet_facts(new.user_id)->>'age', '')::int;
    if v_age is not null and v_age < 18 then
      raise exception 'Boyfriend and girlfriend companions are for users aged 18 and over.';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists ai_companion_age_guard on public.ai_companions;
create trigger ai_companion_age_guard before insert or update of kind on public.ai_companions
  for each row execute function public._ai_companion_age_guard();

-- A secret only pg_cron and the ai-companion function know.
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'ai_checkin_secret') then
    perform vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
                                'ai_checkin_secret');
  end if;
end $$;

create or replace function public.ai_checkin_secret_ok(p_secret text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_secret, '') <> '' and exists (
    select 1 from vault.decrypted_secrets where name = 'ai_checkin_secret' and decrypted_secret = p_secret);
$$;
revoke all on function public.ai_checkin_secret_ok(text) from public, anon, authenticated;
grant execute on function public.ai_checkin_secret_ok(text) to service_role;

-- Who gets a check-in now: plan active, turned on, 08:00-21:00 for them,
-- quiet for 5+ hours, under today's limit, and the last two check-ins
-- were answered (otherwise we pause until they write again).
create or replace function public.ai_checkins_due(p_limit int default 25)
returns table (id uuid, user_id uuid, kind text, name text, age_range text, region text, traits text[],
               voice_tone boolean, supportive_tough boolean, daily_motivation boolean,
               remember_chats boolean, local_part_of_day text)
language sql stable security definer set search_path = public as $$
  with c as (
    select a.*,
           (now() at time zone case a.region when 'europe' then 'Europe/Berlin'
                                             when 'asia' then 'Asia/Kolkata'
                                             else 'Africa/Lagos' end) as local_now
      from public.ai_companions a
      join public.user_subscriptions s on s.user_id = a.user_id and s.plan_id = 'ai_companion'
                                        and s.expires_at > now()
     where a.checkins_enabled and a.checkins_per_day > 0
  )
  select c.id, c.user_id, c.kind, c.name, c.age_range, c.region, c.traits,
         c.voice_tone, c.supportive_tough, c.daily_motivation, c.remember_chats,
         case when extract(hour from c.local_now) < 12 then 'morning'
              when extract(hour from c.local_now) < 17 then 'afternoon'
              else 'evening' end
    from c
   where extract(hour from c.local_now) between 8 and 20
     and not exists (select 1 from public.ai_companion_messages m
                      where m.companion_id = c.id and m.created_at > now() - interval '5 hours')
     and exists (select 1 from public.ai_companion_messages m
                  where m.companion_id = c.id and m.role = 'user')
     and (select count(*) from public.ai_companion_messages m
           where m.companion_id = c.id and m.is_checkin
             and m.created_at > now() - interval '24 hours') < c.checkins_per_day
     and (select count(*) from public.ai_companion_messages m
           where m.companion_id = c.id and m.is_checkin
             and m.created_at > coalesce((select max(u.created_at) from public.ai_companion_messages u
                                           where u.companion_id = c.id and u.role = 'user'), 'epoch')) < 2
   order by random()
   limit greatest(1, least(coalesce(p_limit, 25), 100));
$$;
revoke all on function public.ai_checkins_due(int) from public, anon, authenticated;
grant execute on function public.ai_checkins_due(int) to service_role;

create or replace function public.ai_checkin_save(p_companion uuid, p_content text)
returns void language sql security definer set search_path = public as $$
  insert into public.ai_companion_messages (companion_id, user_id, role, content, is_checkin)
  select a.id, a.user_id, 'assistant', left(btrim(p_content), 1000), true
    from public.ai_companions a where a.id = p_companion and btrim(coalesce(p_content, '')) <> '';
$$;
revoke all on function public.ai_checkin_save(uuid, text) from public, anon, authenticated;
grant execute on function public.ai_checkin_save(uuid, text) to service_role;

------------------------------------------------------------------------
-- 8. SCHEDULES (pg_cron + pg_net)
------------------------------------------------------------------------
create extension if not exists pg_cron;
create extension if not exists pg_net;

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'project_anon_key') then
    perform vault.create_secret('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImhrY3lrZHhpaW52bWVweGViZHNtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODczMTY0OTgsImV4cCI6MjEwMjg5MjQ5OH0.YSHUDWqOAd5mSuABx9_J4_phV0rdidy-CIBdqqVWJ1U', 'project_anon_key');
  end if;
end $$;

do $$
begin
  begin perform cron.unschedule('ai-checkins'); exception when others then null; end;
  begin perform cron.unschedule('sp-plan-notices'); exception when others then null; end;
end $$;

select cron.schedule('ai-checkins', '*/30 * * * *', $cron$
  select net.http_post(
    url := 'https://hkcykdxiinvmepxebdsm.supabase.co/functions/v1/ai-companion',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'project_anon_key'),
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ai_checkin_secret')),
    body := '{"action":"checkin"}'::jsonb);
$cron$);

select cron.schedule('sp-plan-notices', '17 7 * * *', $cron$ select public.sp_plan_notices(); $cron$);

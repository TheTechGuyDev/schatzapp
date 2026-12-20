-- 067: Account Limits fix, support shortcuts and AI suggested replies.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. Account Limits: kyc_status is an enum, so coalesce(kyc_status, '')
--    failed with: invalid input value for enum wallet_kyc_status: "".
------------------------------------------------------------------------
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
  t := case when lower(coalesce(w.kyc_status::text, '')) in ('verified', 'approved')
            then 'verified' else 'unverified' end;
  select * into l from public.wallet_limits where tier = t;

  select coalesce(sum(amount) filter (where created_at >= date_trunc('day', now())), 0),
         coalesce(sum(amount) filter (where created_at >= date_trunc('month', now())), 0)
    into sent_today, sent_month
    from public.wallet_transactions
   where user_id = me and status::text in ('success', 'completed')
     and type::text in ('send_money_out', 'donation', 'airtime', 'data',
                        'giftcard_purchase', 'airtime_purchase', 'data_purchase');
  select coalesce(sum(amount) filter (where created_at >= date_trunc('day', now())), 0),
         coalesce(sum(amount) filter (where created_at >= date_trunc('month', now())), 0)
    into dep_today, dep_month
    from public.wallet_transactions
   where user_id = me and status::text in ('success', 'completed') and type::text = 'topup';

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
-- 2. Support shortcuts (/hello, /wait ...), one list per place:
--    'app'       SchatzApp Admin > Support Chats
--    'schatzpay' SchatzPay Admin > Merchant inbox
--    'merchant'  Merchant dashboard > Customer Support (per business)
------------------------------------------------------------------------
create table if not exists public.support_shortcuts (
  id          uuid primary key default gen_random_uuid(),
  scope       text not null check (scope in ('app', 'schatzpay', 'merchant')),
  merchant_id uuid references public.merchants(id) on delete cascade,
  code        text not null check (code ~ '^/[a-z0-9_]{1,24}$'),
  body        text not null check (char_length(body) between 1 and 1000),
  created_by  uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  check ((scope = 'merchant') = (merchant_id is not null))
);
create unique index if not exists support_shortcuts_code
  on public.support_shortcuts (scope, coalesce(merchant_id, '00000000-0000-0000-0000-000000000000'::uuid), code);
alter table public.support_shortcuts enable row level security;
revoke all on public.support_shortcuts from anon, authenticated;

create or replace function public._support_scope_ok(p_scope text, p_merchant uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then return false; end if;
  if p_scope = 'app' then return public.admin_has_perm('chats.manage'); end if;
  if p_scope = 'schatzpay' then return public.sp_admin_has(array['support']); end if;
  if p_scope = 'merchant' and p_merchant is not null then
    return public.sp_is_member(p_merchant, array['owner', 'support']);
  end if;
  return false;
end $$;
revoke all on function public._support_scope_ok(text, uuid) from public, anon, authenticated;

create or replace function public.support_shortcuts_list(p_scope text, p_merchant uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m uuid := case when p_scope = 'merchant' then p_merchant end;
begin
  if not public._support_scope_ok(p_scope, m) then raise exception 'Not allowed'; end if;
  -- First use: start with the standard set, which staff can then edit.
  if not exists (select 1 from public.support_shortcuts
                  where scope = p_scope and merchant_id is not distinct from m) then
    insert into public.support_shortcuts (scope, merchant_id, code, body, created_by) values
      (p_scope, m, '/hello', 'Hello, thank you for contacting us. How can I help you today?', auth.uid()),
      (p_scope, m, '/wait', 'Thank you for your patience. Please give me a moment while I check this for you.', auth.uid()),
      (p_scope, m, '/sorry', 'I am sorry for the trouble this has caused. Let me help you sort it out.', auth.uid()),
      (p_scope, m, '/resolved', 'Your issue has now been resolved. Is there anything else I can help you with?', auth.uid()),
      (p_scope, m, '/thanks', 'Thank you for reaching out. Have a great day!', auth.uid())
    on conflict do nothing;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'body', body) order by code)
      from public.support_shortcuts
     where scope = p_scope and merchant_id is not distinct from m), '[]'::jsonb);
end $$;

create or replace function public.support_shortcut_save(
  p_scope text, p_merchant uuid, p_id uuid, p_code text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m uuid := case when p_scope = 'merchant' then p_merchant end;
  c text := lower(btrim(coalesce(p_code, '')));
  b text := btrim(coalesce(p_body, ''));
  new_id uuid;
begin
  if not public._support_scope_ok(p_scope, m) then raise exception 'Not allowed'; end if;
  if left(c, 1) <> '/' then c := '/' || c; end if;
  if c !~ '^/[a-z0-9_]{1,24}$' then
    raise exception 'Shortcut must be like /hello (letters, numbers or _ only)';
  end if;
  if b = '' then raise exception 'Type the reply text'; end if;
  if char_length(b) > 1000 then raise exception 'Reply text is too long'; end if;
  if exists (select 1 from public.support_shortcuts
              where scope = p_scope and merchant_id is not distinct from m
                and code = c and id is distinct from p_id) then
    raise exception 'That shortcut already exists';
  end if;
  if p_id is null then
    insert into public.support_shortcuts (scope, merchant_id, code, body, created_by)
    values (p_scope, m, c, b, auth.uid()) returning id into new_id;
  else
    update public.support_shortcuts set code = c, body = b, updated_at = now()
     where id = p_id and scope = p_scope and merchant_id is not distinct from m
     returning id into new_id;
    if new_id is null then raise exception 'Shortcut not found'; end if;
  end if;
  return jsonb_build_object('success', true, 'id', new_id);
end $$;

create or replace function public.support_shortcut_delete(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s public.support_shortcuts;
begin
  select * into s from public.support_shortcuts where id = p_id;
  if not found then return; end if;
  if not public._support_scope_ok(s.scope, s.merchant_id) then raise exception 'Not allowed'; end if;
  delete from public.support_shortcuts where id = p_id;
end $$;

revoke all on function public.support_shortcuts_list(text, uuid) from public, anon;
revoke all on function public.support_shortcut_save(text, uuid, uuid, text, text) from public, anon;
revoke all on function public.support_shortcut_delete(uuid) from public, anon;
grant execute on function public.support_shortcuts_list(text, uuid) to authenticated;
grant execute on function public.support_shortcut_save(text, uuid, uuid, text, text) to authenticated;
grant execute on function public.support_shortcut_delete(uuid) to authenticated;

------------------------------------------------------------------------
-- 3. AI suggested replies: the edge function asks this (as the signed-in
--    staff member) for the chat history; it only answers staff who may
--    reply in that chat.
--    p_kind: 'app' (app_support_cases.id), 'schatzpay' (merchant id of the
--    inbox), 'merchant' (support_cases.id).
------------------------------------------------------------------------
create or replace function public.support_assist_context(p_kind text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare hist jsonb; mid uuid;
begin
  if auth.uid() is null then raise exception 'Not allowed'; end if;
  if p_kind = 'app' then
    if not public.admin_has_perm('chats.manage') then raise exception 'Not allowed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('from',
             case when sender = 'user' then 'customer' else 'staff' end, 'text', body)
             order by created_at), '[]') into hist
      from (select sender, body, created_at from public.app_support_messages
             where case_id = p_id and sender <> 'system'
             order by created_at desc limit 20) x;
  elsif p_kind = 'schatzpay' then
    if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('from',
             case when sender = 'merchant' then 'customer' else 'staff' end, 'text', body)
             order by created_at), '[]') into hist
      from (select sender, body, created_at from public.merchant_admin_messages
             where merchant_id = p_id and hidden_at is null and sender <> 'system'
             order by created_at desc limit 20) x;
  elsif p_kind = 'merchant' then
    select merchant_id into mid from public.support_cases where id = p_id;
    if mid is null or not public.sp_is_member(mid, array['owner', 'support']) then
      raise exception 'Not allowed';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('from',
             case when sender = 'customer' then 'customer' else 'staff' end, 'text', body)
             order by created_at), '[]') into hist
      from (select sender, body, created_at from public.support_messages
             where case_id = p_id and hidden_at is null and sender <> 'system'
             order by created_at desc limit 20) x;
  else
    raise exception 'Bad request';
  end if;
  return jsonb_build_object('history', hist,
    'business', case when p_kind = 'merchant'
                     then (select business_name from public.merchants where id = mid) end);
end $$;
revoke all on function public.support_assist_context(text, uuid) from public, anon;
grant execute on function public.support_assist_context(text, uuid) to authenticated;

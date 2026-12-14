-- 058 Currencies, SchatzPay admin roles, merchant <-> SchatzPay inbox
-- 1. Payments can be priced in any currency (amount + currency). The
--    customer always pays in Schatz at the rate of the moment.
-- 2. Admin roles: main (everything), reviewer (merchants & KYC),
--    finance (payments & fees), support (support chats, merchant inbox,
--    flags). Existing plain admins become reviewers.
-- 3. Merchants (owner, Directors, Managers) can chat with the SchatzPay
--    team; admins (main / support) answer from the Merchant inbox.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. CURRENCIES
------------------------------------------------------------------------
alter table public.sp_payments add column if not exists currency text not null default 'NGN';
alter table public.sp_payments add column if not exists amount numeric;
update public.sp_payments set amount = amount_ngn where amount is null;
alter table public.sp_payments drop constraint if exists sp_payments_currency_check;
alter table public.sp_payments add constraint sp_payments_currency_check check (currency ~ '^[A-Z]{3}$');

-- The in-app payment card shows the price the merchant set.
drop function if exists public.sp_my_approvals();
create function public.sp_my_approvals()
returns table (id uuid, kind text, code text, expires_at timestamptz, created_at timestamptz,
               payment_id uuid, amount_ngn numeric, fee_ngn numeric, description text,
               merchant_name text, merchant_verified boolean, merchant_logo text,
               amount numeric, currency text)
language sql stable security definer set search_path = public as $$
  select a.id, a.kind, a.code, a.expires_at, a.created_at, p.id, p.amount_ngn, p.fee_ngn,
         p.description, m.business_name, m.verified, m.logo_url,
         coalesce(p.amount, p.amount_ngn), p.currency
    from public.sp_approvals a
    join public.sp_payments p on p.id = a.payment_id
    join public.merchants m on m.id = p.merchant_id
   where a.user_id = auth.uid() and a.status = 'pending' and a.expires_at > now()
     and p.status = 'pending'
   order by a.created_at desc
   limit 5;
$$;
revoke all on function public.sp_my_approvals() from public, anon;
grant execute on function public.sp_my_approvals() to authenticated;

------------------------------------------------------------------------
-- 2. ADMIN ROLES
------------------------------------------------------------------------
alter table public.sp_admins drop constraint if exists sp_admins_role_check;
update public.sp_admins set role = 'reviewer' where role = 'admin';
alter table public.sp_admins add constraint sp_admins_role_check
  check (role in ('main', 'reviewer', 'finance', 'support'));
alter table public.sp_admins alter column role set default 'reviewer';

-- Has one of these roles (Main admins pass every check).
create or replace function public.sp_admin_has(p_roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.sp_admins
                  where user_id = auth.uid() and (role = 'main' or role = any(p_roles)));
$$;
revoke all on function public.sp_admin_has(text[]) from public, anon;
grant execute on function public.sp_admin_has(text[]) to authenticated;

create or replace function public.sp_my_admin_role()
returns text language sql stable security definer set search_path = public as $$
  select role from public.sp_admins where user_id = auth.uid();
$$;
revoke all on function public.sp_my_admin_role() from public, anon;
grant execute on function public.sp_my_admin_role() to authenticated;

create or replace function public.sp_admin_add(p_account text, p_role text default 'reviewer')
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid; mains int;
begin
  if not public.sp_is_main_admin() then raise exception 'Only a main admin can add admins'; end if;
  if p_role not in ('main', 'reviewer', 'finance', 'support') then raise exception 'Unknown role'; end if;
  select w.user_id into uid from public.wallets w
   where upper(w.schatz_account_number) = upper(trim(p_account)) limit 1;
  if uid is null then raise exception 'SchatzWallet account not found'; end if;
  if p_role <> 'main' then
    select count(*) into mains from public.sp_admins where role = 'main' and user_id <> uid;
    if mains = 0 then raise exception 'There must be at least one main admin'; end if;
  end if;
  insert into public.sp_admins (user_id, role, added_by)
  values (uid, p_role, auth.uid())
  on conflict (user_id) do update set role = excluded.role;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_add(text, text) from public, anon;
grant execute on function public.sp_admin_add(text, text) to authenticated;

-- Reviewers approve / reject merchants.
do $$
declare src text;
begin
  select pg_get_functiondef('public.sp_admin_set_status(uuid, text, text, boolean)'::regprocedure) into src;
  if src not like '%sp_admin_has%' then
    src := replace(src, 'if not public.sp_is_admin() then', 'if not public.sp_admin_has(array[''reviewer'']) then');
    execute src;
  end if;
exception when undefined_function then
  raise notice 'sp_admin_set_status not found';
end $$;

-- Finance can change fees and limits.
create or replace function public.sp_admin_update_settings(p jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['finance']) then
    raise exception 'Only a main admin or Finance can change fees';
  end if;
  update public.schatzpay_settings set
    fee_threshold_ngn = coalesce((p->>'fee_threshold_ngn')::numeric, fee_threshold_ngn),
    fee_below_ngn     = coalesce((p->>'fee_below_ngn')::numeric, fee_below_ngn),
    fee_above_ngn     = coalesce((p->>'fee_above_ngn')::numeric, fee_above_ngn),
    min_amount_ngn    = coalesce((p->>'min_amount_ngn')::numeric, min_amount_ngn),
    max_amount_ngn    = coalesce((p->>'max_amount_ngn')::numeric, max_amount_ngn),
    payment_ttl_minutes = coalesce((p->>'payment_ttl_minutes')::int, payment_ttl_minutes),
    updated_at = now()
  where id = 1;
end; $$;
revoke all on function public.sp_admin_update_settings(jsonb) from public, anon;
grant execute on function public.sp_admin_update_settings(jsonb) to authenticated;

-- Payments for Finance, amounts in Schatz plus the price the merchant set.
drop function if exists public.sp_admin_payments(int);
create function public.sp_admin_payments(p_limit int default 500)
returns table (id uuid, reference text, merchant_name text, amount numeric, currency text,
               amount_ngn numeric, fee_ngn numeric, amount_sfz numeric, fee_sfz numeric,
               refunded_ngn numeric, status text, method text,
               payer_name text, payer_account text, paid_at timestamptz, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select s.id, s.reference, m.business_name, coalesce(s.amount, s.amount_ngn), s.currency,
         s.amount_ngn, s.fee_ngn, s.amount_sfz, s.fee_sfz, s.refunded_ngn,
         s.status, s.method, coalesce(p.full_name, p.username), w.schatz_account_number,
         s.paid_at, s.created_at
    from public.sp_payments s
    join public.merchants m on m.id = s.merchant_id
    left join public.profiles p on p.id = s.payer_user_id
    left join public.wallets w on w.user_id = s.payer_user_id
   where public.sp_admin_has(array['finance'])
   order by s.created_at desc
   limit least(greatest(p_limit, 1), 2000);
$$;
revoke all on function public.sp_admin_payments(int) from public, anon;
grant execute on function public.sp_admin_payments(int) to authenticated;

-- Support chats monitor: main / support.
do $$
declare src text;
begin
  select pg_get_functiondef('public.sp_admin_support_cases(text, uuid, int)'::regprocedure) into src;
  if src not like '%sp_admin_has%' then
    src := replace(src, 'if not public.sp_is_admin() then', 'if not public.sp_admin_has(array[''support'']) then');
    execute src;
  end if;
exception when undefined_function then
  raise notice 'sp_admin_support_cases not found';
end $$;

-- Admin list with roles.
drop function if exists public.sp_admin_list();
create function public.sp_admin_list()
returns table (user_id uuid, name text, account text, role text, added_at timestamptz, is_me boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
  return query
  select a.user_id, coalesce(p.full_name, p.username, 'SchatzApp user')::text,
         w.schatz_account_number::text, a.role, a.added_at, a.user_id = auth.uid()
    from public.sp_admins a
    left join public.profiles p on p.id = a.user_id
    left join public.wallets w on w.user_id = a.user_id
   order by (a.role = 'main') desc, a.added_at;
end $$;
revoke all on function public.sp_admin_list() from public, anon;
grant execute on function public.sp_admin_list() to authenticated;

------------------------------------------------------------------------
-- 3. MERCHANT <-> SCHATZPAY INBOX
------------------------------------------------------------------------
create table if not exists public.merchant_admin_messages (
  id          uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  sender      text not null check (sender in ('merchant', 'admin')),
  sender_id   uuid references auth.users(id) on delete set null,
  sender_name text,
  body        text not null check (char_length(body) between 1 and 4000),
  read_at     timestamptz,           -- read by the other side
  created_at  timestamptz not null default now()
);
create index if not exists merchant_admin_messages_idx
  on public.merchant_admin_messages (merchant_id, created_at);
alter table public.merchant_admin_messages enable row level security;

drop policy if exists merchant_admin_messages_read on public.merchant_admin_messages;
create policy merchant_admin_messages_read on public.merchant_admin_messages
  for select to authenticated using (
    exists (select 1 from public.merchant_members m
             where m.merchant_id = merchant_admin_messages.merchant_id and m.user_id = auth.uid()
               and m.roles && array['owner', 'director', 'manager']::text[])
    or public.sp_admin_has(array['support']));
grant select on public.merchant_admin_messages to authenticated;
grant all on public.merchant_admin_messages to service_role;

-- Merchant writes to SchatzPay.
create or replace function public.sp_contact_admin(p_merchant uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b text := btrim(coalesce(p_body, ''));
begin
  if not exists (select 1 from public.merchant_members m
                  where m.merchant_id = p_merchant and m.user_id = me
                    and m.roles && array['owner', 'director', 'manager']::text[]) then
    raise exception 'Only the owner, Directors and Managers can contact SchatzPay';
  end if;
  if b = '' then raise exception 'Type a message'; end if;
  insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body)
  values (p_merchant, 'merchant', me,
          coalesce((select coalesce(full_name, username) from public.profiles where id = me), 'Merchant'),
          left(b, 4000));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_contact_admin(uuid, text) from public, anon;
grant execute on function public.sp_contact_admin(uuid, text) to authenticated;

-- SchatzPay team replies (shown to the merchant as "SchatzPay Support").
create or replace function public.sp_admin_inbox_reply(p_merchant uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare b text := btrim(coalesce(p_body, ''));
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Only Support admins can reply'; end if;
  if b = '' then raise exception 'Type a message'; end if;
  insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body)
  values (p_merchant, 'admin', auth.uid(), 'SchatzPay Support', left(b, 4000));
  update public.merchant_admin_messages set read_at = now()
   where merchant_id = p_merchant and sender = 'merchant' and read_at is null;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_inbox_reply(uuid, text) from public, anon;
grant execute on function public.sp_admin_inbox_reply(uuid, text) to authenticated;

-- Mark the other side's messages as read.
create or replace function public.sp_inbox_mark_read(p_merchant uuid, p_as_admin boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_as_admin then
    if not public.sp_admin_has(array['support']) then return; end if;
    update public.merchant_admin_messages set read_at = now()
     where merchant_id = p_merchant and sender = 'merchant' and read_at is null;
  else
    if not public.sp_is_member(p_merchant, array['owner']) then return; end if;
    update public.merchant_admin_messages set read_at = now()
     where merchant_id = p_merchant and sender = 'admin' and read_at is null;
  end if;
end $$;
revoke all on function public.sp_inbox_mark_read(uuid, boolean) from public, anon;
grant execute on function public.sp_inbox_mark_read(uuid, boolean) to authenticated;

-- Inbox list for admins: one row per merchant.
create or replace function public.sp_admin_inbox()
returns table (merchant_id uuid, merchant_name text, verified boolean, last_body text,
               last_sender text, last_at timestamptz, unread bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Only Support admins'; end if;
  return query
  select m.id, m.business_name, m.verified, lm.body, lm.sender, lm.created_at,
         (select count(*) from public.merchant_admin_messages x
           where x.merchant_id = m.id and x.sender = 'merchant' and x.read_at is null)
    from public.merchants m
    join lateral (select x.body, x.sender, x.created_at from public.merchant_admin_messages x
                   where x.merchant_id = m.id order by x.created_at desc limit 1) lm on true
   order by lm.created_at desc;
end $$;
revoke all on function public.sp_admin_inbox() from public, anon;
grant execute on function public.sp_admin_inbox() to authenticated;

do $$
begin
  begin
    alter publication supabase_realtime add table public.merchant_admin_messages;
  exception when duplicate_object then null; end;
end $$;

notify pgrst, 'reload schema';

select w.schatz_account_number as admin_account, a.role
  from public.sp_admins a join public.wallets w on w.user_id = a.user_id;

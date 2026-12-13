-- 043: SchatzPay (merchant payment gateway), database and security.
-- Payments come from SchatzWallet only. Money lands in the merchant's
-- balance (the Merchant Wallet), minus the SchatzPay fee.
--
-- Security model
--  * Apps and websites can only READ rows they are allowed to see.
--  * Every money movement happens inside a server function in one
--    all-or-nothing step (no partial charges).
--  * Functions that move money for customers are callable only by the
--    schatzpay edge function (service role). Merchant dashboard actions are
--    callable by signed-in users and check the user's merchant role.
--  * API secret keys are stored only as a SHA-256 hash.
-- Safe to run more than once.

create extension if not exists pgcrypto with schema extensions;

------------------------------------------------------------------------
-- 1. SETTINGS (fees, limits): one row, change any time
------------------------------------------------------------------------
create table if not exists public.schatzpay_settings (
  id                  int primary key default 1 check (id = 1),
  fee_threshold_ngn   numeric not null default 10000,
  fee_below_ngn       numeric not null default 40,
  fee_above_ngn       numeric not null default 100,
  min_amount_ngn      numeric not null default 100,
  max_amount_ngn      numeric not null default 5000000,
  payment_ttl_minutes int not null default 30,
  max_pin_fails       int not null default 5,
  lock_minutes        int not null default 30,
  updated_at          timestamptz not null default now()
);
insert into public.schatzpay_settings (id) values (1) on conflict (id) do nothing;
alter table public.schatzpay_settings enable row level security;
drop policy if exists schatzpay_settings_read on public.schatzpay_settings;
create policy schatzpay_settings_read on public.schatzpay_settings
  for select to anon, authenticated using (true);

-- Fee for an amount (NGN): below the threshold -> fee_below, else fee_above.
create or replace function public.sp_fee_ngn(p_amount numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select case when p_amount < s.fee_threshold_ngn then s.fee_below_ngn
              else s.fee_above_ngn end
    from public.schatzpay_settings s where s.id = 1;
$$;
grant execute on function public.sp_fee_ngn(numeric) to anon, authenticated;

------------------------------------------------------------------------
-- 2. MERCHANTS
------------------------------------------------------------------------
create table if not exists public.merchants (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null unique references auth.users(id) on delete cascade,
  business_name   text not null check (char_length(business_name) between 2 and 80),
  business_email  text,
  business_phone  text,
  website         text,
  category        text,
  address         text,
  description     text,
  logo_url        text,
  status          text not null default 'pending'
                  check (status in ('pending', 'approved', 'suspended', 'rejected')),
  status_reason   text,
  verified        boolean not null default false,   -- blue badge on checkout
  balance_sfz     numeric not null default 0 check (balance_sfz >= 0),
  approved_at     timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
alter table public.merchants enable row level security;

-- Team members and roles. The owner is also stored here as 'owner'.
create table if not exists public.merchant_members (
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  role        text not null check (role in ('owner', 'refunds', 'blocking', 'support')),
  added_by    uuid,
  created_at  timestamptz not null default now(),
  primary key (merchant_id, user_id)
);
alter table public.merchant_members enable row level security;

-- Is the signed-in user on this merchant's team (optionally with a role)?
create or replace function public.sp_is_member(p_merchant uuid, p_roles text[] default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.merchant_members m
     where m.merchant_id = p_merchant and m.user_id = auth.uid()
       and (p_roles is null or m.role = any(p_roles)));
$$;
grant execute on function public.sp_is_member(uuid, text[]) to authenticated;

drop policy if exists merchants_team_read on public.merchants;
create policy merchants_team_read on public.merchants
  for select to authenticated using (public.sp_is_member(id));

drop policy if exists merchant_members_team_read on public.merchant_members;
create policy merchant_members_team_read on public.merchant_members
  for select to authenticated using (public.sp_is_member(merchant_id));

-- Owner has an active Merchant plan?
create or replace function public.sp_owner_has_plan(p_owner uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_subscriptions
                  where user_id = p_owner and plan_id = 'merchant' and expires_at > now());
$$;
revoke all on function public.sp_owner_has_plan(uuid) from public, anon;
grant execute on function public.sp_owner_has_plan(uuid) to authenticated, service_role;

------------------------------------------------------------------------
-- 3. API KEYS AND WEBHOOK (owner only)
------------------------------------------------------------------------
create table if not exists public.merchant_api_keys (
  id           uuid primary key default gen_random_uuid(),
  merchant_id  uuid not null references public.merchants(id) on delete cascade,
  public_key   text not null unique,
  secret_hash  text not null unique,       -- sha256 hex of the secret key
  secret_last4 text not null,
  created_at   timestamptz not null default now(),
  revoked_at   timestamptz
);
alter table public.merchant_api_keys enable row level security;
drop policy if exists merchant_api_keys_owner_read on public.merchant_api_keys;
create policy merchant_api_keys_owner_read on public.merchant_api_keys
  for select to authenticated using (public.sp_is_member(merchant_id, array['owner']));
-- The hash is never sent to the dashboard.
revoke select on public.merchant_api_keys from authenticated;
grant select (id, merchant_id, public_key, secret_last4, created_at, revoked_at)
  on public.merchant_api_keys to authenticated;

create table if not exists public.merchant_webhooks (
  merchant_id    uuid primary key references public.merchants(id) on delete cascade,
  url            text,
  signing_secret text not null,
  updated_at     timestamptz not null default now()
);
alter table public.merchant_webhooks enable row level security;
drop policy if exists merchant_webhooks_owner_read on public.merchant_webhooks;
create policy merchant_webhooks_owner_read on public.merchant_webhooks
  for select to authenticated using (public.sp_is_member(merchant_id, array['owner']));

------------------------------------------------------------------------
-- 4. PAYMENTS
------------------------------------------------------------------------
create table if not exists public.sp_payments (
  id             uuid primary key default gen_random_uuid(),
  code           text not null unique,                -- used in the checkout link
  merchant_id    uuid not null references public.merchants(id) on delete cascade,
  reference      text not null check (char_length(reference) between 1 and 100),
  amount_ngn     numeric not null check (amount_ngn > 0),
  fee_ngn        numeric not null default 0,
  amount_sfz     numeric,                            -- set when paid
  fee_sfz        numeric,
  description    text check (char_length(description) <= 140),
  customer_email text,
  callback_url   text,
  metadata       jsonb not null default '{}'::jsonb,
  status         text not null default 'pending'
                 check (status in ('pending', 'success', 'failed', 'expired',
                                   'refunded', 'partially_refunded')),
  method         text check (method in ('app', 'web')),
  payer_user_id  uuid references auth.users(id) on delete set null,
  refunded_ngn   numeric not null default 0,
  expires_at     timestamptz not null,
  paid_at        timestamptz,
  created_at     timestamptz not null default now(),
  unique (merchant_id, reference)
);
create index if not exists sp_payments_merchant_idx
  on public.sp_payments (merchant_id, created_at desc);
create index if not exists sp_payments_payer_idx
  on public.sp_payments (payer_user_id, created_at desc);
alter table public.sp_payments enable row level security;
drop policy if exists sp_payments_read on public.sp_payments;
create policy sp_payments_read on public.sp_payments
  for select to authenticated
  using (public.sp_is_member(merchant_id) or payer_user_id = auth.uid());

-- A request shown in the payer's app: approve with PIN ('app'), or a
-- 6-digit code for web checkout ('code'). Only the payer can read it.
create table if not exists public.sp_approvals (
  id          uuid primary key default gen_random_uuid(),
  payment_id  uuid not null references public.sp_payments(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('app', 'code')),
  code        text,                        -- only for 'code'
  attempts    int not null default 0,
  status      text not null default 'pending'
              check (status in ('pending', 'approved', 'declined', 'expired', 'used')),
  expires_at  timestamptz not null,
  created_at  timestamptz not null default now()
);
create index if not exists sp_approvals_user_idx
  on public.sp_approvals (user_id, created_at desc);
alter table public.sp_approvals enable row level security;
drop policy if exists sp_approvals_own_read on public.sp_approvals;
create policy sp_approvals_own_read on public.sp_approvals
  for select to authenticated using (user_id = auth.uid());

-- Wrong-PIN lock for web checkout (per wallet owner).
create table if not exists public.sp_checkout_locks (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  fails        int not null default 0,
  locked_until timestamptz,
  updated_at   timestamptz not null default now()
);
alter table public.sp_checkout_locks enable row level security;

------------------------------------------------------------------------
-- 5. REFUNDS, BLOCKED CUSTOMERS, LEDGERS
------------------------------------------------------------------------
create table if not exists public.sp_refunds (
  id           uuid primary key default gen_random_uuid(),
  payment_id   uuid not null references public.sp_payments(id) on delete cascade,
  merchant_id  uuid not null references public.merchants(id) on delete cascade,
  amount_ngn   numeric not null check (amount_ngn > 0),
  amount_sfz   numeric not null,
  reason       text,
  created_by   uuid,
  created_at   timestamptz not null default now()
);
alter table public.sp_refunds enable row level security;
drop policy if exists sp_refunds_team_read on public.sp_refunds;
create policy sp_refunds_team_read on public.sp_refunds
  for select to authenticated using (public.sp_is_member(merchant_id));

create table if not exists public.merchant_blocked_customers (
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  reason      text,
  blocked_by  uuid,
  created_at  timestamptz not null default now(),
  primary key (merchant_id, user_id)
);
alter table public.merchant_blocked_customers enable row level security;
drop policy if exists merchant_blocked_team_read on public.merchant_blocked_customers;
create policy merchant_blocked_team_read on public.merchant_blocked_customers
  for select to authenticated using (public.sp_is_member(merchant_id));

-- Every change to a merchant balance.
create table if not exists public.merchant_ledger (
  id            uuid primary key default gen_random_uuid(),
  merchant_id   uuid not null references public.merchants(id) on delete cascade,
  kind          text not null check (kind in ('payment', 'refund', 'payout')),
  amount_sfz    numeric not null,          -- + in, - out
  balance_after numeric not null,
  payment_id    uuid,
  note          text,
  created_at    timestamptz not null default now()
);
create index if not exists merchant_ledger_idx
  on public.merchant_ledger (merchant_id, created_at desc);
alter table public.merchant_ledger enable row level security;
drop policy if exists merchant_ledger_team_read on public.merchant_ledger;
create policy merchant_ledger_team_read on public.merchant_ledger
  for select to authenticated using (public.sp_is_member(merchant_id));

-- SchatzPay's earnings (admin only, later).
create table if not exists public.sp_fee_ledger (
  id          uuid primary key default gen_random_uuid(),
  payment_id  uuid not null,
  merchant_id uuid not null,
  fee_ngn     numeric not null,
  fee_sfz     numeric not null,
  created_at  timestamptz not null default now()
);
alter table public.sp_fee_ledger enable row level security;

------------------------------------------------------------------------
-- 6. MERCHANT DASHBOARD ACTIONS (signed-in users)
------------------------------------------------------------------------

-- Register a business (one per SchatzApp account). Needs the Merchant plan.
create or replace function public.sp_register_merchant(
  p_business_name text, p_email text, p_phone text, p_website text,
  p_category text, p_address text, p_description text, p_logo_url text
) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); mid uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;
  if not public.sp_owner_has_plan(me) then
    raise exception 'Subscribe to the Merchant plan in SchatzApp first';
  end if;
  if exists (select 1 from public.merchants where owner_id = me) then
    raise exception 'You already have a merchant account';
  end if;
  insert into public.merchants (owner_id, business_name, business_email, business_phone,
                                website, category, address, description, logo_url)
  values (me, trim(p_business_name), p_email, p_phone, p_website, p_category,
          p_address, p_description, p_logo_url)
  returning id into mid;
  insert into public.merchant_members (merchant_id, user_id, role, added_by)
  values (mid, me, 'owner', me);
  insert into public.merchant_webhooks (merchant_id, signing_secret)
  values (mid, 'whsec_' || encode(extensions.gen_random_bytes(24), 'hex'));
  return mid;
end; $$;
revoke all on function public.sp_register_merchant(text,text,text,text,text,text,text,text) from public, anon;
grant execute on function public.sp_register_merchant(text,text,text,text,text,text,text,text) to authenticated;

-- Update business details (owner). Name changes send it back to review.
create or replace function public.sp_update_merchant(
  p_merchant uuid, p_business_name text, p_email text, p_phone text, p_website text,
  p_category text, p_address text, p_description text, p_logo_url text
) returns void
language plpgsql security definer set search_path = public as $$
declare m public.merchants;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change business details';
  end if;
  select * into m from public.merchants where id = p_merchant;
  update public.merchants set
    business_name = trim(p_business_name), business_email = p_email,
    business_phone = p_phone, website = p_website, category = p_category,
    address = p_address, description = p_description, logo_url = p_logo_url,
    status = case when m.status = 'approved' and trim(p_business_name) <> m.business_name
                  then 'pending' else m.status end,
    verified = case when trim(p_business_name) <> m.business_name then false else m.verified end,
    updated_at = now()
  where id = p_merchant;
end; $$;
revoke all on function public.sp_update_merchant(uuid,text,text,text,text,text,text,text,text) from public, anon;
grant execute on function public.sp_update_merchant(uuid,text,text,text,text,text,text,text,text) to authenticated;

-- New API keys (owner). Old keys stop working. The secret is shown ONCE.
create or replace function public.sp_create_api_keys(p_merchant uuid)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare pk text; sk text;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can create API keys';
  end if;
  update public.merchant_api_keys set revoked_at = now()
   where merchant_id = p_merchant and revoked_at is null;
  pk := 'pk_live_' || encode(gen_random_bytes(16), 'hex');
  sk := 'sk_live_' || encode(gen_random_bytes(24), 'hex');
  insert into public.merchant_api_keys (merchant_id, public_key, secret_hash, secret_last4)
  values (p_merchant, pk, encode(digest(sk, 'sha256'), 'hex'), right(sk, 4));
  return jsonb_build_object('public_key', pk, 'secret_key', sk);
end; $$;
revoke all on function public.sp_create_api_keys(uuid) from public, anon;
grant execute on function public.sp_create_api_keys(uuid) to authenticated;

-- Webhook URL (owner). Must be https.
create or replace function public.sp_set_webhook(p_merchant uuid, p_url text)
returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change the webhook';
  end if;
  if p_url is not null and p_url <> '' and p_url !~* '^https://[^ ]+$' then
    raise exception 'The webhook URL must start with https://';
  end if;
  insert into public.merchant_webhooks (merchant_id, url, signing_secret)
  values (p_merchant, nullif(p_url, ''), 'whsec_' || encode(gen_random_bytes(24), 'hex'))
  on conflict (merchant_id) do update set url = nullif(p_url, ''), updated_at = now();
end; $$;
revoke all on function public.sp_set_webhook(uuid, text) from public, anon;
grant execute on function public.sp_set_webhook(uuid, text) to authenticated;

-- Find a SchatzApp user by SFZ account number (for team and blocking).
create or replace function public._sp_user_by_account(p_account text)
returns uuid language sql stable security definer set search_path = public as $$
  select user_id from public.wallets
   where upper(schatz_account_number) = upper(trim(p_account)) limit 1;
$$;
revoke all on function public._sp_user_by_account(text) from public, anon, authenticated;

-- Team: add or change a member's role (owner). Support needs the Merchant plan.
create or replace function public.sp_set_member(p_merchant uuid, p_account text, p_role text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid; m public.merchants; nm text;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can manage the team';
  end if;
  if p_role not in ('refunds', 'blocking', 'support') then
    raise exception 'Unknown role';
  end if;
  select * into m from public.merchants where id = p_merchant;
  if p_role = 'support' and not public.sp_owner_has_plan(m.owner_id) then
    raise exception 'Customer support needs an active Merchant plan';
  end if;
  uid := public._sp_user_by_account(p_account);
  if uid is null then raise exception 'No SchatzApp account with that SFZ number'; end if;
  if uid = m.owner_id then raise exception 'That is the owner account'; end if;
  insert into public.merchant_members (merchant_id, user_id, role, added_by)
  values (p_merchant, uid, p_role, auth.uid())
  on conflict (merchant_id, user_id) do update set role = excluded.role;
  select coalesce(full_name, username, 'SchatzApp user') into nm from public.profiles where id = uid;
  return jsonb_build_object('user_id', uid, 'name', nm, 'role', p_role);
end; $$;
revoke all on function public.sp_set_member(uuid, text, text) from public, anon;
grant execute on function public.sp_set_member(uuid, text, text) to authenticated;

create or replace function public.sp_remove_member(p_merchant uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can manage the team';
  end if;
  delete from public.merchant_members
   where merchant_id = p_merchant and user_id = p_user and role <> 'owner';
end; $$;
revoke all on function public.sp_remove_member(uuid, uuid) from public, anon;
grant execute on function public.sp_remove_member(uuid, uuid) to authenticated;

-- Team list with names (members only).
create or replace function public.sp_team(p_merchant uuid)
returns table (user_id uuid, role text, name text, account_number text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select m.user_id, m.role,
         coalesce(p.full_name, p.username, 'SchatzApp user'),
         w.schatz_account_number, m.created_at
    from public.merchant_members m
    left join public.profiles p on p.id = m.user_id
    left join public.wallets w on w.user_id = m.user_id
   where m.merchant_id = p_merchant and public.sp_is_member(p_merchant)
   order by (m.role = 'owner') desc, m.created_at;
$$;
grant execute on function public.sp_team(uuid) to authenticated;

-- Block / unblock a customer (owner or 'blocking' role).
create or replace function public.sp_block_customer(p_merchant uuid, p_account text, p_reason text)
returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if not public.sp_is_member(p_merchant, array['owner', 'blocking']) then
    raise exception 'You are not allowed to block customers';
  end if;
  uid := public._sp_user_by_account(p_account);
  if uid is null then raise exception 'No SchatzApp account with that SFZ number'; end if;
  insert into public.merchant_blocked_customers (merchant_id, user_id, reason, blocked_by)
  values (p_merchant, uid, p_reason, auth.uid())
  on conflict (merchant_id, user_id) do update set reason = excluded.reason;
end; $$;
revoke all on function public.sp_block_customer(uuid, text, text) from public, anon;
grant execute on function public.sp_block_customer(uuid, text, text) to authenticated;

create or replace function public.sp_unblock_customer(p_merchant uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner', 'blocking']) then
    raise exception 'You are not allowed to unblock customers';
  end if;
  delete from public.merchant_blocked_customers where merchant_id = p_merchant and user_id = p_user;
end; $$;
revoke all on function public.sp_unblock_customer(uuid, uuid) from public, anon;
grant execute on function public.sp_unblock_customer(uuid, uuid) to authenticated;

-- Blocked list with names (members).
create or replace function public.sp_blocked_list(p_merchant uuid)
returns table (user_id uuid, name text, account_number text, reason text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.user_id, coalesce(p.full_name, p.username, 'SchatzApp user'),
         w.schatz_account_number, b.reason, b.created_at
    from public.merchant_blocked_customers b
    left join public.profiles p on p.id = b.user_id
    left join public.wallets w on w.user_id = b.user_id
   where b.merchant_id = p_merchant and public.sp_is_member(p_merchant)
   order by b.created_at desc;
$$;
grant execute on function public.sp_blocked_list(uuid) to authenticated;

-- Payments list with the payer's name (members).
create or replace function public.sp_payment_list(p_merchant uuid, p_limit int default 200)
returns table (id uuid, code text, reference text, amount_ngn numeric, fee_ngn numeric,
               amount_sfz numeric, refunded_ngn numeric, status text, method text,
               description text, payer_user_id uuid, payer_name text, payer_account text,
               paid_at timestamptz, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select s.id, s.code, s.reference, s.amount_ngn, s.fee_ngn, s.amount_sfz, s.refunded_ngn,
         s.status, s.method, s.description, s.payer_user_id,
         coalesce(p.full_name, p.username), w.schatz_account_number, s.paid_at, s.created_at
    from public.sp_payments s
    left join public.profiles p on p.id = s.payer_user_id
    left join public.wallets w on w.user_id = s.payer_user_id
   where s.merchant_id = p_merchant and public.sp_is_member(p_merchant)
   order by s.created_at desc
   limit least(greatest(p_limit, 1), 1000);
$$;
grant execute on function public.sp_payment_list(uuid, int) to authenticated;

-- Move money from the Merchant Wallet to the owner's personal SchatzWallet.
-- Needs the wallet PIN entered just before (same rule as donations).
create or replace function public.sp_move_to_personal(p_merchant uuid, p_amount_sfz numeric)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m public.merchants; w public.wallets; ref text;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can move money';
  end if;
  if p_amount_sfz is null or p_amount_sfz <= 0 then raise exception 'Enter an amount'; end if;
  select * into m from public.merchants where id = p_merchant for update;
  if m.balance_sfz < p_amount_sfz then raise exception 'Not enough in your Merchant Wallet'; end if;
  select * into w from public.wallets where user_id = me for update;
  if not found then raise exception 'Wallet not found'; end if;
  if w.pin_verified_until is null or w.pin_verified_until < now() then
    raise exception 'Enter your wallet PIN again';
  end if;
  ref := 'SPO-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.merchants set balance_sfz = balance_sfz - p_amount_sfz, updated_at = now()
   where id = p_merchant;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, note)
  values (p_merchant, 'payout', -p_amount_sfz, m.balance_sfz - p_amount_sfz, ref);

  update public.wallets set schatz_balance = coalesce(schatz_balance, 0) + p_amount_sfz,
         pin_verified_until = null, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata,
     idempotency_key)
  values (w.id, me, 'send_money_in', 'success', p_amount_sfz, 'SFZ',
          coalesce(w.schatz_balance, 0) + p_amount_sfz, ref,
          jsonb_build_object('schatzpay', 'payout', 'merchant', m.business_name,
                             'sender_handle', m.business_name || ' (Merchant Wallet)'),
          gen_random_uuid());
  return jsonb_build_object('success', true, 'reference', ref);
end; $$;
revoke all on function public.sp_move_to_personal(uuid, numeric) from public, anon;
grant execute on function public.sp_move_to_personal(uuid, numeric) to authenticated;

------------------------------------------------------------------------
-- 7. SERVER-ONLY FUNCTIONS (called by the schatzpay edge function)
------------------------------------------------------------------------

-- Merchant for an API secret key (or null).
create or replace function public.sp_merchant_by_secret(p_secret text)
returns uuid
language sql stable security definer set search_path = public, extensions as $$
  select k.merchant_id from public.merchant_api_keys k
   where k.secret_hash = encode(digest(p_secret, 'sha256'), 'hex') and k.revoked_at is null
   limit 1;
$$;
revoke all on function public.sp_merchant_by_secret(text) from public, anon, authenticated;
grant execute on function public.sp_merchant_by_secret(text) to service_role;

-- Create a payment (from the merchant API).
create or replace function public.sp_create_payment(
  p_merchant uuid, p_amount_ngn numeric, p_reference text, p_description text,
  p_callback_url text, p_customer_email text, p_metadata jsonb
) returns public.sp_payments
language plpgsql security definer set search_path = public, extensions as $$
declare m public.merchants; s public.schatzpay_settings; r public.sp_payments;
begin
  select * into m from public.merchants where id = p_merchant;
  if not found then raise exception 'Merchant not found'; end if;
  if m.status <> 'approved' then raise exception 'Merchant account is not approved yet'; end if;
  if not public.sp_owner_has_plan(m.owner_id) then
    raise exception 'Merchant plan is not active';
  end if;
  select * into s from public.schatzpay_settings where id = 1;
  if p_amount_ngn is null or p_amount_ngn < s.min_amount_ngn or p_amount_ngn > s.max_amount_ngn then
    raise exception 'Amount must be between % and % NGN', s.min_amount_ngn, s.max_amount_ngn;
  end if;
  if p_callback_url is not null and p_callback_url <> '' and p_callback_url !~* '^https?://[^ ]+$' then
    raise exception 'callback_url must be a web address';
  end if;

  -- Same reference again: return the existing payment if still pending.
  select * into r from public.sp_payments where merchant_id = p_merchant and reference = p_reference;
  if found then
    if r.status = 'pending' and r.expires_at > now() then return r; end if;
    raise exception 'This reference was already used';
  end if;

  insert into public.sp_payments (code, merchant_id, reference, amount_ngn, fee_ngn, description,
                                  customer_email, callback_url, metadata, expires_at)
  values ('sp_' || encode(gen_random_bytes(12), 'hex'), p_merchant, p_reference,
          round(p_amount_ngn, 2), public.sp_fee_ngn(p_amount_ngn), p_description,
          p_customer_email, nullif(p_callback_url, ''), coalesce(p_metadata, '{}'::jsonb),
          now() + make_interval(mins => s.payment_ttl_minutes))
  returning * into r;
  return r;
end; $$;
revoke all on function public.sp_create_payment(uuid,numeric,text,text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.sp_create_payment(uuid,numeric,text,text,text,text,jsonb) to service_role;

-- Check a wallet PIN for a user, using the app's own verify_wallet_pin
-- (same hashing, same lock rules). On success the wallet is marked
-- "PIN verified" for a few minutes, which sp_charge needs.
create or replace function public.sp_check_pin(p_user uuid, p_pin text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare res jsonb; old text := current_setting('request.jwt.claims', true);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  begin
    res := to_jsonb(public.verify_wallet_pin(p_pin));
  exception when others then
    res := null;
  end;
  perform set_config('request.jwt.claims', coalesce(old, ''), true);
  return coalesce((res ->> 'success')::boolean, false)
      or coalesce(res::text = 'true', false);
end; $$;
revoke all on function public.sp_check_pin(uuid, text) from public, anon, authenticated;
grant execute on function public.sp_check_pin(uuid, text) to service_role;

-- Charge a payment: payer wallet -> merchant balance (minus fee).
-- p_sfz_per_ngn: live rate from the edge function.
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
  fee := round(p.fee_ngn * p_sfz_per_ngn, 2);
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
  values (p.id, m.id, p.fee_ngn, fee);

  update public.sp_payments set status = 'success', method = p_method, payer_user_id = p_payer,
         amount_sfz = amt, fee_sfz = fee, paid_at = now()
   where id = p.id;
  update public.sp_approvals set status = 'used'
   where payment_id = p.id and status in ('pending', 'approved');
  return jsonb_build_object('success', true, 'reference', ref, 'amount_sfz', amt);
end; $$;
revoke all on function public.sp_charge(uuid, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.sp_charge(uuid, uuid, numeric, text) to service_role;

-- Refund (full or part) back to the payer's wallet, from the merchant
-- balance. The SchatzPay fee is not returned. Owner or 'refunds' role.
create or replace function public.sp_refund(p_by uuid, p_payment uuid, p_amount_ngn numeric, p_reason text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare p public.sp_payments; m public.merchants; w public.wallets; sfz numeric; ref text;
begin
  select * into p from public.sp_payments where id = p_payment for update;
  if not found then raise exception 'Payment not found'; end if;
  if not exists (select 1 from public.merchant_members
                  where merchant_id = p.merchant_id and user_id = p_by
                    and role in ('owner', 'refunds')) then
    raise exception 'You are not allowed to refund';
  end if;
  if p.status not in ('success', 'partially_refunded') then
    raise exception 'Only paid payments can be refunded';
  end if;
  if p_amount_ngn is null or p_amount_ngn <= 0 or p_amount_ngn > p.amount_ngn - p.refunded_ngn then
    raise exception 'Refund amount is more than what is left to refund';
  end if;
  sfz := round(p.amount_sfz * p_amount_ngn / p.amount_ngn, 2);

  select * into m from public.merchants where id = p.merchant_id for update;
  if m.balance_sfz < sfz then raise exception 'Not enough in the Merchant Wallet for this refund'; end if;
  select * into w from public.wallets where user_id = p.payer_user_id for update;
  if not found then raise exception 'Customer wallet not found'; end if;
  ref := 'SPR-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.merchants set balance_sfz = balance_sfz - sfz, updated_at = now() where id = m.id;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, payment_id, note)
  values (m.id, 'refund', -sfz, m.balance_sfz - sfz, p.id, ref);

  update public.wallets set schatz_balance = coalesce(schatz_balance, 0) + sfz, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata,
     idempotency_key)
  values (w.id, p.payer_user_id, 'send_money_in', 'success', sfz, 'SFZ',
          coalesce(w.schatz_balance, 0) + sfz, ref,
          jsonb_build_object('schatzpay', 'refund', 'merchant', m.business_name,
                             'sender_handle', m.business_name || ' (refund)',
                             'amount_ngn', p_amount_ngn, 'payment_id', p.id),
          gen_random_uuid());

  insert into public.sp_refunds (payment_id, merchant_id, amount_ngn, amount_sfz, reason, created_by)
  values (p.id, m.id, p_amount_ngn, sfz, p_reason, p_by);
  update public.sp_payments
     set refunded_ngn = refunded_ngn + p_amount_ngn,
         status = case when refunded_ngn + p_amount_ngn >= amount_ngn then 'refunded'
                       else 'partially_refunded' end
   where id = p.id;
  return jsonb_build_object('success', true, 'reference', ref, 'amount_sfz', sfz);
end; $$;
revoke all on function public.sp_refund(uuid, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.sp_refund(uuid, uuid, numeric, text) to service_role;

-- The signed-in user's waiting SchatzPay requests, with what they pay for
-- (shown in SchatzApp as a payment card or a code).
create or replace function public.sp_my_approvals()
returns table (id uuid, kind text, code text, expires_at timestamptz, created_at timestamptz,
               payment_id uuid, amount_ngn numeric, fee_ngn numeric, description text,
               merchant_name text, merchant_verified boolean, merchant_logo text)
language sql stable security definer set search_path = public as $$
  select a.id, a.kind, a.code, a.expires_at, a.created_at, p.id, p.amount_ngn, p.fee_ngn,
         p.description, m.business_name, m.verified, m.logo_url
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
-- 8. LIVE UPDATES (app approval card, dashboard)
------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['sp_approvals', 'sp_payments', 'merchants', 'merchant_ledger'] loop
    if not exists (select 1 from pg_publication_tables
                    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
alter table public.sp_approvals replica identity full;

notify pgrst, 'reload schema';

-- Shows the PIN function's return type (sp_check_pin reads it).
select pg_get_function_result('public.verify_wallet_pin'::regproc) as verify_wallet_pin_returns;

-- 033: Subscription plans + Schatz AI Companion.
-- Safe to run more than once.
--
-- Security model
--  * Plan prices live on the server (subscription_plans). The app never
--    sends a price it is trusted on.
--  * Only the ai-companion edge function (service role) can charge a wallet
--    for a plan and write AI replies. The app can only read its own rows,
--    create/edit its own companion while subscribed, and send its own
--    messages.
--  * The wallet PIN must have been entered in the last few minutes
--    (pin_verified_until), the same rule as donations.

------------------------------------------------------------------------
-- 1. PLANS
------------------------------------------------------------------------
create table if not exists public.subscription_plans (
  id          text not null,            -- 'ai_companion' | 'business' | 'merchant'
  months      int  not null,            -- length of one payment
  price_ngn   numeric not null check (price_ngn > 0),
  active      boolean not null default true,
  primary key (id, months)
);
alter table public.subscription_plans enable row level security;
drop policy if exists subscription_plans_read on public.subscription_plans;
create policy subscription_plans_read on public.subscription_plans
  for select to authenticated using (true);

insert into public.subscription_plans (id, months, price_ngn) values
  ('ai_companion', 1, 4000),
  ('business',     1, 2000),
  ('merchant',    12, 15000),
  ('merchant',    24, 30000),
  ('merchant',    48, 40000)
on conflict (id, months) do update set price_ngn = excluded.price_ngn;

------------------------------------------------------------------------
-- 2. USER SUBSCRIPTIONS (one row per user per plan)
------------------------------------------------------------------------
create table if not exists public.user_subscriptions (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  plan_id         text not null,
  started_at      timestamptz not null default now(),
  expires_at      timestamptz not null,
  last_reference  text,
  updated_at      timestamptz not null default now(),
  unique (user_id, plan_id)
);
alter table public.user_subscriptions enable row level security;
drop policy if exists user_subscriptions_own_read on public.user_subscriptions;
create policy user_subscriptions_own_read on public.user_subscriptions
  for select to authenticated using (user_id = auth.uid());
-- No insert/update/delete policies: only the server writes here.

create table if not exists public.subscription_payments (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id) on delete cascade,
  plan_id          text not null,
  months           int not null,
  price_ngn        numeric not null,
  sfz_amount       numeric not null,
  reference        text not null unique,
  idempotency_key  text not null,
  created_at       timestamptz not null default now(),
  unique (user_id, idempotency_key)
);
alter table public.subscription_payments enable row level security;
drop policy if exists subscription_payments_own_read on public.subscription_payments;
create policy subscription_payments_own_read on public.subscription_payments
  for select to authenticated using (user_id = auth.uid());

-- Is the signed-in user subscribed to this plan right now?
create or replace function public.has_active_plan(p_plan text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.user_subscriptions
     where user_id = auth.uid() and plan_id = p_plan and expires_at > now());
$$;
revoke all on function public.has_active_plan(text) from public, anon;
grant execute on function public.has_active_plan(text) to authenticated;

-- Charge the wallet and start/extend a plan. SERVER ONLY (edge function).
-- p_sfz_amount is worked out by the edge function from the server price
-- and the live exchange rate; the app cannot call this.
create or replace function public.charge_subscription(
  p_user uuid,
  p_plan text,
  p_months int,
  p_sfz_amount numeric,
  p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  pl   public.subscription_plans;
  w    public.wallets;
  ref  text;
  prev timestamptz;
  new_exp timestamptz;
begin
  if p_user is null then raise exception 'Not signed in'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 8 then
    raise exception 'Missing request id';
  end if;

  select * into pl from public.subscription_plans
   where id = p_plan and months = p_months and active;
  if not found then raise exception 'This plan is not available'; end if;

  if p_sfz_amount is null or p_sfz_amount <= 0 or p_sfz_amount > 10000000 then
    raise exception 'Could not price this plan';
  end if;

  -- Same request sent twice: return the first result, charge once.
  select reference into ref from public.subscription_payments
   where user_id = p_user and idempotency_key = p_idempotency_key;
  if found then
    select expires_at into new_exp from public.user_subscriptions
     where user_id = p_user and plan_id = p_plan;
    return jsonb_build_object('success', true, 'reference', ref,
                              'expires_at', new_exp, 'duplicate', true);
  end if;

  select * into w from public.wallets where user_id = p_user for update;
  if not found then raise exception 'Wallet not found'; end if;
  if coalesce(w.wallet_status, 'active') in ('closed', 'frozen', 'blocked') then
    raise exception 'Your wallet cannot pay right now';
  end if;
  if w.pin_verified_until is null or w.pin_verified_until < now() then
    raise exception 'Enter your wallet PIN again';
  end if;
  if coalesce(w.schatz_balance, 0) < p_sfz_amount then
    raise exception 'Not enough Schatz in your wallet';
  end if;

  ref := 'SUB-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.wallets
     set schatz_balance = schatz_balance - p_sfz_amount,
         balance = case when upper(coalesce(w.currency, 'NGN')) = 'NGN'
                        then greatest(coalesce(balance, 0) - pl.price_ngn, 0)
                        else balance end,
         pin_verified_until = null,          -- one PIN, one payment
         updated_at = now()
   where id = w.id;

  begin
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, p_user, 'subscription', 'completed', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('plan', p_plan, 'months', p_months,
                               'price_ngn', pl.price_ngn),
            p_idempotency_key);
  exception when check_violation then
    -- older type list: record it as money sent out, marked as a subscription
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, p_user, 'send_money_out', 'completed', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('subscription', true, 'plan', p_plan,
                               'months', p_months, 'price_ngn', pl.price_ngn,
                               'recipient_handle', 'SchatzApp Subscription'),
            p_idempotency_key);
  end;

  insert into public.subscription_payments
    (user_id, plan_id, months, price_ngn, sfz_amount, reference, idempotency_key)
  values (p_user, p_plan, p_months, pl.price_ngn, p_sfz_amount, ref, p_idempotency_key);

  -- Extend from today, or from the current end date if still active.
  select expires_at into prev from public.user_subscriptions
   where user_id = p_user and plan_id = p_plan for update;
  new_exp := greatest(coalesce(prev, now()), now()) + make_interval(months => p_months);

  insert into public.user_subscriptions (user_id, plan_id, started_at, expires_at, last_reference)
  values (p_user, p_plan, now(), new_exp, ref)
  on conflict (user_id, plan_id) do update
    set expires_at = excluded.expires_at,
        last_reference = excluded.last_reference,
        started_at = case when public.user_subscriptions.expires_at < now()
                          then now() else public.user_subscriptions.started_at end,
        updated_at = now();

  return jsonb_build_object('success', true, 'reference', ref, 'expires_at', new_exp);
end; $$;
revoke all on function public.charge_subscription(uuid, text, int, numeric, text)
  from public, anon, authenticated;
grant execute on function public.charge_subscription(uuid, text, int, numeric, text)
  to service_role;

------------------------------------------------------------------------
-- 3. AI COMPANION (one per user)
------------------------------------------------------------------------
create table if not exists public.ai_companions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null unique references auth.users(id) on delete cascade,
  kind        text not null check (kind in
                ('boyfriend', 'girlfriend', 'male_friend', 'female_friend')),
  name        text not null check (char_length(name) between 1 and 30),
  age_range   text not null check (age_range in ('18-25', '26-35', '36-45', '46+')),
  region      text not null check (region in ('africa', 'europe', 'asia')),
  traits      text[] not null default '{}' check (
                cardinality(traits) between 1 and 5 and
                traits <@ array['stubborn','lovely','romantic','nonchalant','wise',
                                'jealous','funny','jovial','calm','supportive',
                                'intelligent','confident']::text[]),
  voice_tone        boolean not null default true,
  supportive_tough  boolean not null default true,
  daily_motivation  boolean not null default true,
  remember_chats    boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
alter table public.ai_companions enable row level security;

drop policy if exists ai_companions_read on public.ai_companions;
create policy ai_companions_read on public.ai_companions
  for select to authenticated using (user_id = auth.uid());

drop policy if exists ai_companions_insert on public.ai_companions;
create policy ai_companions_insert on public.ai_companions
  for insert to authenticated
  with check (user_id = auth.uid() and public.has_active_plan('ai_companion'));

drop policy if exists ai_companions_update on public.ai_companions;
create policy ai_companions_update on public.ai_companions
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.has_active_plan('ai_companion'));

drop policy if exists ai_companions_delete on public.ai_companions;
create policy ai_companions_delete on public.ai_companions
  for delete to authenticated using (user_id = auth.uid());

------------------------------------------------------------------------
-- 4. AI COMPANION MESSAGES
------------------------------------------------------------------------
create table if not exists public.ai_companion_messages (
  id            uuid primary key default gen_random_uuid(),
  companion_id  uuid not null references public.ai_companions(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  role          text not null check (role in ('user', 'assistant')),
  content       text not null default '' check (char_length(content) <= 4000),
  image_path    text,          -- storage path in the ai-companion bucket
  created_at    timestamptz not null default now()
);
-- An AI reply points at the message it answers (one reply per message).
alter table public.ai_companion_messages
  add column if not exists reply_to uuid
  references public.ai_companion_messages(id) on delete cascade;
create unique index if not exists ai_companion_messages_reply_once
  on public.ai_companion_messages (reply_to) where reply_to is not null;

create index if not exists ai_companion_messages_conv_idx
  on public.ai_companion_messages (companion_id, created_at desc);
create index if not exists ai_companion_messages_user_day_idx
  on public.ai_companion_messages (user_id, created_at desc);
alter table public.ai_companion_messages enable row level security;

drop policy if exists ai_msgs_read on public.ai_companion_messages;
create policy ai_msgs_read on public.ai_companion_messages
  for select to authenticated using (user_id = auth.uid());

-- Users may only add their OWN 'user' messages to their OWN companion,
-- and only an image inside their own storage folder.
drop policy if exists ai_msgs_insert on public.ai_companion_messages;
create policy ai_msgs_insert on public.ai_companion_messages
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and role = 'user'
    and reply_to is null
    and public.has_active_plan('ai_companion')
    and exists (select 1 from public.ai_companions c
                 where c.id = companion_id and c.user_id = auth.uid())
    and (image_path is null or image_path like auth.uid()::text || '/%')
  );

drop policy if exists ai_msgs_delete on public.ai_companion_messages;
create policy ai_msgs_delete on public.ai_companion_messages
  for delete to authenticated using (user_id = auth.uid());

-- Live updates for the chat screen.
do $$ begin
  alter publication supabase_realtime add table public.ai_companion_messages;
exception when duplicate_object then null; when undefined_object then null;
end $$;

------------------------------------------------------------------------
-- 5. PRIVATE IMAGE BUCKET (images users send to their companion)
------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ai-companion', 'ai-companion', false, 10485760,
        array['image/jpeg','image/png','image/webp','image/gif','image/heic'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists ai_companion_img_insert on storage.objects;
create policy ai_companion_img_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'ai-companion'
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists ai_companion_img_read on storage.objects;
create policy ai_companion_img_read on storage.objects
  for select to authenticated
  using (bucket_id = 'ai-companion'
         and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists ai_companion_img_delete on storage.objects;
create policy ai_companion_img_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'ai-companion'
         and (storage.foldername(name))[1] = auth.uid()::text);

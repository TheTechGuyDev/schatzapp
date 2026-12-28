-- 090: plan prices by region, Business plan on sale, auto-renew.
--
-- Prices (whole numbers in the user's wallet currency):
--   Business 1 / 6 / 12 months
--     EUR 4 / 21 / 40, USD 5 / 26 / 48, CAD 6 / 31 / 58
--     Africa, Asia and the rest: NGN 2,500 / 14,000 / 28,000
--   Merchant 12 / 24 / 48 months
--     EUR 12 / 65 / 120, USD 13 / 70 / 130, CAD 18 / 95 / 175
--     Africa, Asia and the rest: NGN 15,000 / 30,000 / 40,000
--   Other European currencies (GBP, CHF...) are converted from the EUR
--   price; other currencies from the NGN price. Always rounded to whole.
-- The wallet is charged the matching Schatz (1 EUR = 100 SFZ).

alter table public.subscription_plans
  add column if not exists price_eur numeric,
  add column if not exists price_usd numeric,
  add column if not exists price_cad numeric;

alter table public.user_subscriptions
  add column if not exists auto_renew boolean not null default false,
  add column if not exists renew_months int;

insert into public.subscription_plans (id, months, price_ngn, active) values
  ('business', 1, 2500, true),
  ('business', 6, 14000, true),
  ('business', 12, 28000, true),
  ('merchant', 12, 15000, true),
  ('merchant', 24, 30000, true),
  ('merchant', 48, 40000, true)
on conflict (id, months) do update
  set price_ngn = excluded.price_ngn, active = true;

update public.subscription_plans set active = false
 where id = 'business' and months not in (1, 6, 12);
update public.subscription_plans set active = false
 where id = 'merchant' and months not in (12, 24, 48);

update public.subscription_plans p set
  price_eur = v.eur, price_usd = v.usd, price_cad = v.cad
from (values
  ('business', 1, 4, 5, 6),
  ('business', 6, 21, 26, 31),
  ('business', 12, 40, 48, 58),
  ('merchant', 12, 12, 13, 18),
  ('merchant', 24, 65, 70, 95),
  ('merchant', 48, 120, 130, 175)
) as v(id, months, eur, usd, cad)
where p.id = v.id and p.months = v.months;

-- Plan payments: same as before (041), and non-NGN wallets' local
-- balance now goes down as well.
create or replace function public.charge_subscription(
  p_user uuid,
  p_plan text,
  p_months int,
  p_sfz_amount numeric,
  p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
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
  if lower(coalesce(w.wallet_status::text, 'active')) in ('closed', 'frozen', 'blocked', 'suspended') then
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
         -- Local balance goes down too, in the wallet's own currency.
         balance = case when upper(coalesce(w.currency::text, 'NGN')) = 'NGN'
                        then greatest(coalesce(balance, 0) - pl.price_ngn, 0)
                        else greatest(coalesce(balance, 0) - public._sfz_to_local(
                               p_sfz_amount, w.currency::text, 0), 0) end,
         pin_verified_until = null,          -- one PIN, one payment
         updated_at = now()
   where id = w.id;

  begin
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, p_user, 'subscription', 'success', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('plan', p_plan, 'months', p_months,
                               'price_ngn', pl.price_ngn),
            md5(p_idempotency_key)::uuid);
  exception when others then
    -- older type list: record it as money sent out, marked as a subscription
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, p_user, 'send_money_out', 'success', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('subscription', true, 'plan', p_plan,
                               'months', p_months, 'price_ngn', pl.price_ngn,
                               'recipient_handle', 'SchatzApp Subscription'),
            md5(p_idempotency_key)::uuid);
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

-- Price of one plan term for one user: currency, whole amount, Schatz.
create or replace function public.plan_quote(p_user uuid, p_plan text, p_months int)
returns table (currency text, amount numeric, sfz numeric)
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  pl public.subscription_plans;
  v_cur text;
  v_rates jsonb;
  v_rate numeric;       -- 1 EUR in the wallet currency
  v_ngn numeric;        -- 1 EUR in NGN
  v_amount numeric;
  v_europe text[] := array['EUR','GBP','CHF','SEK','NOK','DKK','PLN','CZK',
                           'HUF','RON','BGN','ISK','USD','CAD'];
begin
  select * into pl from public.subscription_plans
   where id = p_plan and months = p_months and active;
  if not found then raise exception 'This plan is not available'; end if;

  select upper(coalesce(w.currency::text, 'NGN')) into v_cur
    from public.wallets w where w.user_id = p_user;
  v_cur := coalesce(v_cur, 'NGN');

  select f.rates into v_rates from public.fx_rates f where f.base = 'EUR';
  v_rate := case when v_cur = 'EUR' then 1
                 else nullif((v_rates->>v_cur)::numeric, 0) end;
  v_ngn := nullif((v_rates->>'NGN')::numeric, 0);

  if v_cur = 'EUR' and pl.price_eur is not null then
    v_amount := pl.price_eur;
  elsif v_cur = 'USD' and pl.price_usd is not null then
    v_amount := pl.price_usd;
  elsif v_cur = 'CAD' and pl.price_cad is not null then
    v_amount := pl.price_cad;
  elsif v_cur = 'NGN' then
    v_amount := pl.price_ngn;
  elsif v_cur = any (v_europe) and pl.price_eur is not null then
    if v_rate is null then raise exception 'Could not get the exchange rate. Try again.'; end if;
    v_amount := round(pl.price_eur * v_rate);
  else
    if v_rate is null or v_ngn is null then
      raise exception 'Could not get the exchange rate. Try again.';
    end if;
    v_amount := round(pl.price_ngn / v_ngn * v_rate);
  end if;
  v_amount := greatest(v_amount, 1);

  if v_cur = 'NGN' then
    if v_ngn is null then raise exception 'Could not get the exchange rate. Try again.'; end if;
    v_rate := v_ngn;
  end if;
  if v_rate is null then raise exception 'Could not get the exchange rate. Try again.'; end if;

  currency := v_cur;
  amount := v_amount;
  sfz := round(v_amount / v_rate * 100, 2);
  return next;
end;
$$;

revoke all on function public.plan_quote(uuid, text, int) from public, anon, authenticated;
grant execute on function public.plan_quote(uuid, text, int) to service_role;

-- Prices the app shows: every active Business and Merchant term.
create or replace function public.my_plan_prices()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
  v_out jsonb := '[]'::jsonb;
  r record;
  q record;
begin
  if v_me is null then raise exception 'Not signed in'; end if;
  for r in
    select id, months from public.subscription_plans
     where active and id in ('business', 'merchant')
     order by id, months
  loop
    begin
      select * into q from public.plan_quote(v_me, r.id, r.months);
      v_out := v_out || jsonb_build_object(
        'plan', r.id, 'months', r.months,
        'currency', q.currency, 'amount', q.amount);
    exception when others then
      null; -- no rate yet: that term is left out
    end;
  end loop;
  return v_out;
end;
$$;

revoke all on function public.my_plan_prices() from public, anon;
grant execute on function public.my_plan_prices() to authenticated, service_role;

-- Auto-renew switch (only for a plan the user has paid for).
create or replace function public.set_plan_auto_renew(p_plan text, p_on boolean, p_months int)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then raise exception 'Not signed in'; end if;
  if coalesce(p_on, false) and not exists (
    select 1 from public.subscription_plans
     where id = p_plan and months = p_months and active
  ) then
    raise exception 'This plan is not available';
  end if;
  update public.user_subscriptions
     set auto_renew = coalesce(p_on, false),
         renew_months = case when coalesce(p_on, false) then p_months else renew_months end,
         updated_at = now()
   where user_id = v_me and plan_id = p_plan and expires_at > now();
  if not found then
    raise exception 'Buy this plan first';
  end if;
end;
$$;

revoke all on function public.set_plan_auto_renew(text, boolean, int) from public, anon;
grant execute on function public.set_plan_auto_renew(text, boolean, int) to authenticated, service_role;

-- Renews plans that end within the next hour. Runs every 30 minutes.
-- If the wallet doesn't have enough Schatz, that plan is skipped and tried
-- again next time until it ends.
create or replace function public.renew_due_subscriptions()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  s record;
  q record;
  v_done integer := 0;
  v_months int;
begin
  for s in
    select us.* from public.user_subscriptions us
     where us.auto_renew
       and us.plan_id in ('business', 'merchant', 'ai_companion')
       and us.expires_at > now() - interval '1 day'
       and us.expires_at < now() + interval '1 hour'
  loop
    begin
      v_months := coalesce(s.renew_months,
        (select min(months) from public.subscription_plans
          where id = s.plan_id and active));
      select * into q from public.plan_quote(s.user_id, s.plan_id, v_months);
      -- Renewal needs no PIN: the user turned auto-renew on.
      update public.wallets set pin_verified_until = now() + interval '1 minute'
       where user_id = s.user_id;
      perform public.charge_subscription(
        s.user_id, s.plan_id, v_months, q.sfz,
        'renew-' || s.id::text || '-' || to_char(s.expires_at, 'YYYYMMDDHH24MI'));
      v_done := v_done + 1;
    exception when others then
      raise notice 'renewal skipped for %: %', s.id, sqlerrm;
    end;
  end loop;
  return v_done;
end;
$$;

revoke all on function public.renew_due_subscriptions() from public, anon, authenticated;
grant execute on function public.renew_due_subscriptions() to service_role;

select cron.unschedule(jobid) from cron.job where jobname = 'renew-subscriptions';
select cron.schedule('renew-subscriptions', '*/30 * * * *',
                     'select public.renew_due_subscriptions()');

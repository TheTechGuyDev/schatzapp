-- 037: Plan payment, final fix for error P3.
-- Works whether or not SQL 036 was run:
--  * the wallet status is compared as plain text (no enum list needed);
--  * if the wallet history rejects the 'subscription' type for any reason,
--    the payment is recorded as "money sent out" marked as a subscription.
-- Safe to run more than once.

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
  exception when others then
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

notify pgrst, 'reload schema';

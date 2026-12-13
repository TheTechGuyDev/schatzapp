-- 039: Wallet history uses 'success' (not 'completed') on this database.
-- Fixes two older functions that used the wrong word:
--  * donate_schatz: donations failed the same way as the plan payment;
--  * get_my_wallet_limits: daily/monthly sent and top-up totals were never
--    counted, so wallet limits were not enforced.
-- Also adds the missing wallet statuses (same as 036, harmless to repeat).
-- Safe to run more than once.

alter type public.wallet_status add value if not exists 'closed';
alter type public.wallet_status add value if not exists 'frozen';
alter type public.wallet_status add value if not exists 'blocked';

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
  if lower(coalesce(w.wallet_status::text, 'active')) in ('closed', 'frozen', 'blocked', 'suspended') then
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
    values (w.id, me, 'donation', 'success', p_sfz_amount, 'SFZ',
            coalesce(w.schatz_balance, 0) - p_sfz_amount, ref,
            jsonb_build_object('cause', cause, 'local_amount', local_amt),
            p_idempotency_key);
  exception when others then
    -- older type list: record it as money sent out, marked as a donation
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, currency, balance_after,
       reference, metadata, idempotency_key)
    values (w.id, me, 'send_money_out', 'success', p_sfz_amount, 'SFZ',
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
   where user_id = me and status::text in ('success', 'completed')
     and type::text in ('send_money_out', 'subscription', 'donation', 'airtime', 'data',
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

notify pgrst, 'reload schema';

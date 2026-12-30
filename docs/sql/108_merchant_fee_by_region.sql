-- 108: SchatzPay merchant fee by region.
-- Up to ₦30,000 (naira value of the payment): 0.5% of the payment.
-- Above ₦30,000: a flat fee by the merchant's region
--   Africa 10 SFZ, Asia 11 SFZ, Europe 20 SFZ, America and Canada 20 SFZ.
-- The merchant's region comes from their wallet currency. All of these can
-- be changed on SchatzPay Admin > Fees and limits.

alter table public.schatzpay_settings add column if not exists fee_small_max_ngn numeric not null default 30000;
alter table public.schatzpay_settings add column if not exists fee_small_pct     numeric not null default 0.5;
alter table public.schatzpay_settings add column if not exists fee_africa_sfz    numeric not null default 10;
alter table public.schatzpay_settings add column if not exists fee_asia_sfz      numeric not null default 11;
alter table public.schatzpay_settings add column if not exists fee_europe_sfz    numeric not null default 20;
alter table public.schatzpay_settings add column if not exists fee_america_sfz   numeric not null default 20;

-- Region from a currency code.
create or replace function public._sp_region(p_currency text)
returns text
language sql
immutable
as $$
  select case
    when upper(coalesce(p_currency, '')) = any (array[
      'EUR','GBP','CHF','SEK','NOK','DKK','PLN','CZK','HUF','RON','BGN','ISK',
      'RSD','UAH','TRY','ALL','BAM','MKD','MDL','GEL','AMD','BYN','RUB'])
      then 'europe'
    when upper(coalesce(p_currency, '')) = any (array[
      'USD','CAD','MXN','BRL','ARS','CLP','COP','PEN','UYU','PYG','BOB','VES',
      'GTQ','CRC','DOP','JMD','TTD','BSD','BBD','HNL','NIO','PAB','AUD','NZD'])
      then 'america'
    when upper(coalesce(p_currency, '')) = any (array[
      'INR','CNY','JPY','KRW','IDR','MYR','SGD','THB','VND','PHP','PKR','BDT',
      'LKR','NPR','AED','SAR','QAR','KWD','BHD','OMR','ILS','JOD','HKD','TWD',
      'KZT','UZS','MMK','KHR','LAK','MNT','AFN','IRR','IQD','LBP','SYP','YER',
      'AZN','KGS','TJS','TMT','BND','MOP','MVR','BTN'])
      then 'asia'
    else 'africa' end;
$$;

-- The fee (in SFZ) for a payment to a merchant.
create or replace function public.sp_fee_for(p_amount_sfz numeric, p_amount_ngn numeric, p_owner uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select case
    when coalesce(p_amount_ngn, 0) <= s.fee_small_max_ngn
      then round(p_amount_sfz * s.fee_small_pct / 100, 2)
    else case public._sp_region((select w.currency::text from public.wallets w where w.user_id = p_owner))
      when 'europe' then s.fee_europe_sfz
      when 'america' then s.fee_america_sfz
      when 'asia' then s.fee_asia_sfz
      else s.fee_africa_sfz end
    end
    from public.schatzpay_settings s where s.id = 1;
$$;
revoke all on function public.sp_fee_for(numeric, numeric, uuid) from public, anon, authenticated;
grant execute on function public.sp_fee_for(numeric, numeric, uuid) to service_role;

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
  -- Fee by the merchant's region (SQL 108, Fees and limits page).
  fee := round(public.sp_fee_for(amt, p.amount_ngn, m.owner_id), 2);
  net := amt - fee;
  if net <= 0 then raise exception 'Amount too small'; end if;
  if coalesce(w.schatz_balance, 0) < amt then raise exception 'Not enough Schatz in your wallet'; end if;
  -- One reference for this payment everywhere (app, checkout, dashboard, Admin).
  ref := p.sp_reference;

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
                             'merchant_reference', p.reference, 'payment_id', p.id,
                             'payment_reference', p.sp_reference),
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
  return jsonb_build_object('success', true, 'reference', ref, 'sp_reference', ref, 'amount_sfz', amt);
end; $$;
revoke all on function public.sp_charge(uuid, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.sp_charge(uuid, uuid, numeric, text) to service_role;

-- Fees and limits page: the new fee settings too.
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
    fee_small_max_ngn   = coalesce((p->>'fee_small_max_ngn')::numeric, fee_small_max_ngn),
    fee_small_pct       = coalesce((p->>'fee_small_pct')::numeric, fee_small_pct),
    fee_africa_sfz      = coalesce((p->>'fee_africa_sfz')::numeric, fee_africa_sfz),
    fee_asia_sfz        = coalesce((p->>'fee_asia_sfz')::numeric, fee_asia_sfz),
    fee_europe_sfz      = coalesce((p->>'fee_europe_sfz')::numeric, fee_europe_sfz),
    fee_america_sfz     = coalesce((p->>'fee_america_sfz')::numeric, fee_america_sfz),
    min_amount_sfz      = coalesce((p->>'min_amount_sfz')::numeric, min_amount_sfz),
    max_amount_sfz      = coalesce((p->>'max_amount_sfz')::numeric, max_amount_sfz),
    payment_ttl_minutes = coalesce((p->>'payment_ttl_minutes')::int, payment_ttl_minutes),
    updated_at = now()
  where id = 1;
end $$;
revoke all on function public.sp_admin_update_settings(jsonb) from public, anon;
grant execute on function public.sp_admin_update_settings(jsonb) to authenticated;

notify pgrst, 'reload schema';

-- 064: one payment reference everywhere.
-- Every SchatzPay payment gets one SchatzPay reference (SPY-...). The same
-- value is the payer's SchatzApp transaction reference and is shown on the
-- checkout, the merchant dashboard and Admin. The merchant's own reference
-- (order id) stays in sp_payments.reference for the API.

------------------------------------------------------------------------
-- 1. Column (each existing payment gets its own value)
------------------------------------------------------------------------
alter table public.sp_payments add column if not exists sp_reference text
  default ('SPY-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)));

-- Paid payments keep the reference the payer already sees in SchatzApp.
update public.sp_payments s
   set sp_reference = t.reference
  from public.wallet_transactions t
 where t.metadata->>'schatzpay' = 'payment'
   and t.metadata->>'payment_id' = s.id::text
   and s.sp_reference is distinct from t.reference;

update public.sp_payments
   set sp_reference = 'SPY-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
 where sp_reference is null;
alter table public.sp_payments alter column sp_reference set not null;
create unique index if not exists sp_payments_sp_reference_key on public.sp_payments (sp_reference);

------------------------------------------------------------------------
-- 2. Charging uses the payment's reference for the payer's transaction
------------------------------------------------------------------------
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

------------------------------------------------------------------------
-- 3. Refunds note which payment they belong to
------------------------------------------------------------------------
do $$
declare src text;
begin
  select pg_get_functiondef('public.sp_refund(uuid, uuid, numeric, text)'::regprocedure) into src;
  if src not like '%payment_reference%' then
    src := replace(src, '''payment_id'', p.id),',
                        '''payment_id'', p.id, ''payment_reference'', p.sp_reference),');
    execute src;
  end if;
end $$;

------------------------------------------------------------------------
-- 4. Lists return the reference
------------------------------------------------------------------------
drop function if exists public.sp_payment_list(uuid, int);
create function public.sp_payment_list(p_merchant uuid, p_limit int default 200)
returns table (id uuid, code text, reference text, sp_reference text, amount numeric, currency text, amount_ngn numeric,
               fee_ngn numeric, amount_sfz numeric, fee_sfz numeric, refunded_ngn numeric, status text,
               method text, source text, description text, payer_user_id uuid, payer_name text,
               payer_account text, paid_at timestamptz, created_at timestamptz, expires_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  perform public.sp_expire_payments();
  return query
  select s.id, s.code, s.reference, s.sp_reference, coalesce(s.amount, s.amount_ngn), coalesce(s.currency, 'NGN'),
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

drop function if exists public.sp_admin_payments(int);
create function public.sp_admin_payments(p_limit int default 500)
returns table (id uuid, reference text, sp_reference text, merchant_name text, amount numeric, currency text,
               amount_ngn numeric, fee_ngn numeric, amount_sfz numeric, fee_sfz numeric,
               refunded_ngn numeric, status text, method text,
               payer_name text, payer_account text, paid_at timestamptz, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select s.id, s.reference, s.sp_reference, m.business_name, coalesce(s.amount, s.amount_ngn), s.currency,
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

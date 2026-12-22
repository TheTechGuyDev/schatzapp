-- 078: person-to-person transfers are free (no SFZ 1.00 fee).
-- Also closes two holes in transfer_schatz:
--  * the old 6-argument version skipped the wallet PIN check; it is removed
--    (the app only uses the 7-argument version);
--  * the local-currency amounts came from the phone, so a changed app could
--    inflate someone's local balance. They are now worked out on the server
--    from the cached EUR rates (fx_rates), with a safe fallback.
-- Safe to run more than once.

drop function if exists public.transfer_schatz(uuid, uuid, numeric, text, numeric, numeric);

-- Local amount for a Schatz amount (1 SFZ = EUR 0.01).
create or replace function public._sfz_to_local(p_sfz numeric, p_currency text, p_client numeric)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  v_cur text := upper(coalesce(p_currency, 'EUR'));
  v_eur numeric := p_sfz / 100.0;
  v_rate numeric;
begin
  if v_cur = 'EUR' then return round(v_eur, 2); end if;
  select (rates->>v_cur)::numeric into v_rate from public.fx_rates where base = 'EUR';
  if v_rate is not null and v_rate > 0 then return round(v_eur * v_rate, 2); end if;
  -- No cached rate yet: accept the app's figure only within sane limits.
  return greatest(0, least(coalesce(p_client, 0), v_eur * 5000));
end $$;
revoke all on function public._sfz_to_local(numeric, text, numeric) from public, anon, authenticated;

create or replace function public.transfer_schatz(
  p_sender_id uuid, p_recipient_id uuid, p_sfz_amount numeric, p_note text,
  p_sender_local_delta numeric, p_recipient_local_delta numeric, p_idempotency_key uuid)
returns json
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_sender_wallet wallets%rowtype;
  v_recipient_wallet wallets%rowtype;
  v_reference_out uuid := gen_random_uuid();
  v_reference_in uuid := gen_random_uuid();
  v_new_sender_schatz numeric;
  v_new_sender_local numeric;
  v_new_recipient_schatz numeric;
  v_new_recipient_local numeric;
  v_fee_amount numeric := 0;   -- transfers between people are free
  v_total_debit numeric;
  v_sender_delta numeric;
  v_recipient_delta numeric;
  v_existing wallet_transactions%rowtype;
begin
  if auth.uid() is distinct from p_sender_id then
    return json_build_object('success', false, 'message', 'Not authorized');
  end if;

  if p_idempotency_key is not null then
    select * into v_existing from wallet_transactions
     where idempotency_key = p_idempotency_key and user_id = p_sender_id limit 1;
    if found then
      return json_build_object(
        'success', true,
        'newSchatzBalance', v_existing.balance_after,
        'newBalance', v_existing.balance_after,
        'feeAmount', v_existing.fee_amount,
        'reference', v_existing.reference,
        'createdAt', v_existing.created_at
      );
    end if;
  end if;

  if p_sender_id = p_recipient_id then
    return json_build_object('success', false, 'message', 'You cannot send money to yourself');
  end if;

  if p_sfz_amount is null or p_sfz_amount <= 0 then
    return json_build_object('success', false, 'message', 'Enter a valid amount');
  end if;
  if round(p_sfz_amount, 2) <> p_sfz_amount then
    return json_build_object('success', false, 'message', 'Use at most 2 decimal places');
  end if;

  select * into v_sender_wallet from wallets where user_id = p_sender_id for update;
  if not found then
    return json_build_object('success', false, 'message', 'Sender wallet not found');
  end if;

  if v_sender_wallet.pin_verified_until is null or v_sender_wallet.pin_verified_until < now() then
    return json_build_object('success', false, 'message', 'PIN verification required');
  end if;

  select * into v_recipient_wallet from wallets where user_id = p_recipient_id for update;
  if not found then
    return json_build_object('success', false, 'message', 'Recipient wallet not found');
  end if;

  v_total_debit := p_sfz_amount + v_fee_amount;

  if v_sender_wallet.schatz_balance < v_total_debit then
    return json_build_object('success', false, 'message', 'Insufficient wallet balance');
  end if;

  v_sender_delta := public._sfz_to_local(p_sfz_amount, v_sender_wallet.currency, p_sender_local_delta);
  v_recipient_delta := public._sfz_to_local(p_sfz_amount, v_recipient_wallet.currency, p_recipient_local_delta);

  v_new_sender_schatz := v_sender_wallet.schatz_balance - v_total_debit;
  v_new_sender_local := v_sender_wallet.balance - v_sender_delta;
  v_new_recipient_schatz := v_recipient_wallet.schatz_balance + p_sfz_amount;
  v_new_recipient_local := v_recipient_wallet.balance + v_recipient_delta;

  update wallets
     set schatz_balance = v_new_sender_schatz,
         balance = v_new_sender_local,
         pin_verified_until = null,
         updated_at = now()
   where user_id = p_sender_id;

  update wallets
     set schatz_balance = v_new_recipient_schatz,
         balance = v_new_recipient_local,
         updated_at = now()
   where user_id = p_recipient_id;

  insert into wallet_transactions (
    wallet_id, user_id, type, status, amount, fee_amount, currency, balance_after, provider,
    provider_reference, reference, metadata, idempotency_key
  ) values (
    v_sender_wallet.id, p_sender_id, 'send_money_out', 'success', p_sfz_amount, v_fee_amount,
    v_sender_wallet.currency, v_new_sender_local, 'internal', p_recipient_id::text, v_reference_out,
    json_build_object('note', p_note, 'recipientUserId', p_recipient_id, 'pairedReference', v_reference_in),
    p_idempotency_key
  );

  insert into wallet_transactions (
    wallet_id, user_id, type, status, amount, fee_amount, currency, balance_after, provider,
    provider_reference, reference, metadata
  ) values (
    v_recipient_wallet.id, p_recipient_id, 'send_money_in', 'success', p_sfz_amount, 0,
    v_recipient_wallet.currency, v_new_recipient_local, 'internal', p_sender_id::text, v_reference_in,
    json_build_object('note', p_note, 'senderUserId', p_sender_id, 'pairedReference', v_reference_out)
  );

  return json_build_object(
    'success', true,
    'newSchatzBalance', v_new_sender_schatz,
    'newBalance', v_new_sender_local,
    'feeAmount', v_fee_amount,
    'reference', v_reference_out,
    'createdAt', now()
  );
end;
$function$;
revoke all on function public.transfer_schatz(uuid, uuid, numeric, text, numeric, numeric, uuid) from public, anon;
grant execute on function public.transfer_schatz(uuid, uuid, numeric, text, numeric, numeric, uuid) to authenticated;

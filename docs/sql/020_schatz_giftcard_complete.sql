-- 020: Schatz gift card purchases showed "Pending" and "SCHATZ 0.00".
-- The purchase was debited correctly, but its transaction record kept
-- amount 0 and status "pending". This keeps the function exactly as it was
-- and, after the card is created, marks the record "success" with the real
-- Schatz amount. It also fixes earlier purchases left pending.
-- Safe to run more than once.

CREATE OR REPLACE FUNCTION public.purchase_schatz_giftcard(p_schatz_amount numeric, p_delivery_method text, p_recipient_input text DEFAULT NULL::text, p_idempotency_key text DEFAULT NULL::text, p_recipient_user_id_direct text DEFAULT NULL::text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_debit_result jsonb;
  v_reference text;
  v_existing_card record;
  v_code text;
  v_new_card_id uuid;
  v_final_delivery_method text;
  v_recipient_email text;
  v_recipient_user_id uuid;
  v_status gift_card_status;
  v_conversation_id uuid;
begin
  if v_user_id is null then
    return json_build_object('success', false, 'message', 'Not authenticated');
  end if;

  if p_schatz_amount is null or p_schatz_amount < 1000 or p_schatz_amount > 300000 then
    return json_build_object('success', false, 'message', 'Amount must be between 1,000 and 300,000 Schatz');
  end if;

  if p_delivery_method not in ('self', 'recipient') then
    return json_build_object('success', false, 'message', 'Invalid delivery method');
  end if;

  if p_delivery_method = 'self' then
    v_final_delivery_method := 'self';
    select email into v_recipient_email from public.wallets where user_id = v_user_id;
    v_recipient_user_id := null;
  elsif p_recipient_user_id_direct is not null and trim(p_recipient_user_id_direct) <> '' then
    v_final_delivery_method := 'contact';
    v_recipient_user_id := trim(p_recipient_user_id_direct)::uuid;
    v_recipient_email := null;
  else
    if p_recipient_input is null or trim(p_recipient_input) = '' then
      return json_build_object('success', false, 'message', 'Enter a recipient email or phone number');
    end if;

    if p_recipient_input like '%@%' then
      v_final_delivery_method := 'email';
      v_recipient_email := trim(p_recipient_input);
      v_recipient_user_id := null;
    else
      select id into v_recipient_user_id
      from public.profiles
      where phone_number = trim(p_recipient_input)
      limit 1;

      if v_recipient_user_id is null then
        return json_build_object('success', false, 'message', 'No registered user found with that phone number');
      end if;

      v_final_delivery_method := 'contact';
      v_recipient_email := null;
    end if;
  end if;

  v_status := case when v_final_delivery_method = 'self' then 'unclaimed' else 'sent' end;

  select to_jsonb(public.debit_wallet_for_purchase(
    p_type := 'giftcard_purchase',
    p_schatz_amount := p_schatz_amount,
    p_amount := 0,
    p_currency := 'SCHATZ',
    p_local_delta := 0,
    p_metadata := jsonb_build_object(
      'deliveryMethod', v_final_delivery_method,
      'recipientEmail', v_recipient_email,
      'recipientUserId', v_recipient_user_id
    ),
    p_idempotency_key := case when p_idempotency_key is not null and trim(p_idempotency_key) <> ''
                               then p_idempotency_key::uuid else gen_random_uuid() end
  )) into v_debit_result;

  if (v_debit_result->>'success')::boolean is not true then
    return json_build_object('success', false, 'message', coalesce(v_debit_result->>'message', 'Could not debit wallet'));
  end if;

  v_reference := v_debit_result->>'reference';

  select * into v_existing_card from public.schatz_giftcards where transaction_id = v_reference::uuid;
  if found then
    return json_build_object('success', true, 'code', v_existing_card.code, 'schatzAmount', v_existing_card.value, 'recipientEmail', v_existing_card.recipient_email);
  end if;

  v_code := public.generate_schatz_giftcard_code();

  insert into public.schatz_giftcards (
    code, transaction_id, purchased_by_user_id, value, currency, status,
    delivery_method, recipient_email, recipient_user_id
  ) values (
    v_code, v_reference::uuid, v_user_id, p_schatz_amount, 'SCHATZ', v_status,
    v_final_delivery_method, v_recipient_email, v_recipient_user_id
  )
  returning id into v_new_card_id;

  -- NEW: the card exists, so the purchase is complete. Show the real amount.
  update public.wallet_transactions
     set status = 'success',
         amount = p_schatz_amount,
         updated_at = now()
   where reference = v_reference
     and user_id = v_user_id;

  if v_final_delivery_method = 'contact' and v_recipient_user_id is not null then
    v_conversation_id := public.find_or_create_direct_conversation(v_user_id, v_recipient_user_id);

    insert into public.messages (conversation_id, sender_id, message_type, content)
    values (
      v_conversation_id,
      v_user_id,
      'gift_card',
      jsonb_build_object('amount', p_schatz_amount, 'code', v_code, 'giftCardId', v_new_card_id)::text
    );
  end if;

  return json_build_object('success', true, 'code', v_code, 'schatzAmount', p_schatz_amount, 'giftCardId', v_new_card_id, 'recipientEmail', v_recipient_email);
end;
$function$;

-- Earlier Schatz gift card purchases that were left "pending" with 0:
-- only those whose gift card was actually created.
update public.wallet_transactions t
   set status = 'success',
       amount = g.value,
       updated_at = now()
  from public.schatz_giftcards g
 where t.reference = g.transaction_id::text
   and t.type::text = 'giftcard_purchase'
   and t.status::text = 'pending';

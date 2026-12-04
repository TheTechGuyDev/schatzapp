-- 022: app lock, calls that stay deleted, live online status, mutual
-- contacts, live wallet updates, and the purchase receipt.
-- Safe to run more than once. Only the signed-in user's own data changes.

------------------------------------------------------------------------
-- 1. App lock: does this user have an App Password? (true/false only)
------------------------------------------------------------------------
create or replace function public.has_app_password()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select app_password_hash is not null and app_password_hash <> ''
      from public.profiles
     where id = auth.uid()
  ), false);
$$;
revoke all on function public.has_app_password() from public, anon;
grant execute on function public.has_app_password() to authenticated;

------------------------------------------------------------------------
-- 2. Deleted calls never come back: my hidden calls, plus every other
--    row of the same group call (same group, started within 2 minutes),
--    including rows saved after I deleted it.
------------------------------------------------------------------------
create or replace function public.my_hidden_call_ids()
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select h.call_id
    from public.call_hidden h
   where h.user_id = auth.uid()
  union
  select c2.id
    from public.call_hidden h
    join public.calls c1 on c1.id = h.call_id
    join public.calls c2
      on c2.conversation_id = c1.conversation_id
     and c2.is_group = true
     and abs(extract(epoch from (c2.started_at - c1.started_at))) < 120
   where h.user_id = auth.uid()
     and c1.is_group = true
     and c1.conversation_id is not null;
$$;
revoke all on function public.my_hidden_call_ids() from public, anon;
grant execute on function public.my_hidden_call_ids() to authenticated;

------------------------------------------------------------------------
-- 3. Online status worked out by the server: Online only while the app
--    is open and checked in within the last 75 seconds, and never for
--    people who hide it (Ghost mode / last seen nobody).
------------------------------------------------------------------------
-- The app checks in with the server's clock (a phone with a wrong clock
-- can't look online or offline by mistake).
create or replace function public.touch_presence(p_online boolean)
returns void
language sql
security definer
set search_path = public
as $$
  update public.profiles
     set is_online = coalesce(p_online, false),
         last_seen_at = now()
   where id = auth.uid();
$$;
revoke all on function public.touch_presence(boolean) from public, anon;
grant execute on function public.touch_presence(boolean) to authenticated;

create or replace function public.users_online(p_users uuid[])
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select p.id
    from public.profiles p
   where auth.uid() is not null
     and cardinality(p_users) <= 500
     and p.id = any(p_users)
     and p.is_online = true
     and p.last_seen_at > now() - interval '75 seconds'
     and not public.presence_hidden(p.id);
$$;
revoke all on function public.users_online(uuid[]) from public, anon;
grant execute on function public.users_online(uuid[]) to authenticated;

------------------------------------------------------------------------
-- 4. Mutual contacts: people saved by both of us. Only people in MY
--    contacts are returned, with the name I saved them as.
------------------------------------------------------------------------
create or replace function public.mutual_contacts(p_other uuid)
returns table (id uuid, name text, avatar_url text)
language sql
stable
security definer
set search_path = public
as $$
  select distinct on (p.id)
         p.id,
         coalesce(nullif(trim(mine.saved_name), ''),
                  nullif(trim(p.full_name), ''),
                  p.username, '') as name,
         p.avatar_url
    from public.contacts_directory mine
    join public.contacts_directory theirs
      on theirs.contact_user_id = mine.contact_user_id
     and theirs.owner_id = p_other
    join public.profiles p on p.id = mine.contact_user_id
   where auth.uid() is not null
     and mine.owner_id = auth.uid()
     and mine.contact_user_id is not null
     and mine.contact_user_id <> auth.uid()
     and mine.contact_user_id <> p_other
   order by p.id;
$$;
revoke all on function public.mutual_contacts(uuid) from public, anon;
grant execute on function public.mutual_contacts(uuid) to authenticated;

------------------------------------------------------------------------
-- 5. Live wallet and online status: send changes to the app at once.
--    (Each person still only receives rows they are allowed to read.)
------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['wallet_transactions', 'wallets', 'profiles'] loop
    if not exists (
      select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

------------------------------------------------------------------------
-- 6. The app may read its own rows of these tables (row security still
--    limits each person to their own rows). Only granted where row
--    security is switched on.
------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['call_hidden', 'story_hidden_users',
                           'story_subscriptions', 'active_devices'] loop
    if exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public' and c.relname = t and c.relrowsecurity) then
      execute format('grant select on table public.%I to authenticated', t);
    end if;
  end loop;
end $$;

------------------------------------------------------------------------
-- 7. Gift card purchase: same as before, and the reply now includes the
--    purchase reference, so the receipt always opens THIS purchase.
------------------------------------------------------------------------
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
    return json_build_object('success', true, 'reference', v_reference, 'code', v_existing_card.code, 'schatzAmount', v_existing_card.value, 'recipientEmail', v_existing_card.recipient_email);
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

  return json_build_object('success', true, 'reference', v_reference, 'code', v_code, 'schatzAmount', p_schatz_amount, 'giftCardId', v_new_card_id, 'recipientEmail', v_recipient_email);
end;
$function$;

-- 107: catalogue limits and the catalogue fee.
-- * Products: price up to 900,000,000; name 13, category 23, description 50
--   characters (checked when those fields are saved or changed), and at
--   most 100 products per business.
-- * Catalogue fee, paid by the business on every catalogue order (web store
--   and in-app): Africa and Asia 10 SFZ, everywhere else 20 SFZ.
-- * The fee shows in the business's wallet as "Catalogue fee -10 SFZ"
--   (the old rows that showed -0 are corrected).

------------------------------------------------------------------------
-- 1. Product limits
------------------------------------------------------------------------
create or replace function public._guard_catalogue_product()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from public.catalogue_products where owner_id = new.owner_id) >= 100 then
      raise exception 'You can have up to 100 products. Delete one to add another.';
    end if;
  end if;
  if new.price > 900000000 then
    raise exception 'The highest price is 900,000,000';
  end if;
  if (tg_op = 'INSERT' or new.name is distinct from old.name)
     and char_length(coalesce(new.name, '')) > 13 then
    raise exception 'Product name can be up to 13 characters';
  end if;
  if (tg_op = 'INSERT' or new.category is distinct from old.category)
     and char_length(coalesce(new.category, '')) > 23 then
    raise exception 'Category can be up to 23 characters';
  end if;
  if (tg_op = 'INSERT' or new.description is distinct from old.description)
     and char_length(coalesce(new.description, '')) > 50 then
    raise exception 'Description can be up to 50 characters';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_catalogue_product on public.catalogue_products;
create trigger trg_guard_catalogue_product
  before insert or update on public.catalogue_products
  for each row execute function public._guard_catalogue_product();

------------------------------------------------------------------------
-- 2. Catalogue fee prices
------------------------------------------------------------------------
insert into public.catalogue_web_fees (region, fee_sfz) values
  ('africa_asia', 10),
  ('europe_america', 20)
on conflict (region) do update set fee_sfz = excluded.fee_sfz;
comment on table public.catalogue_web_fees is
  'Catalogue fee per order (web and in-app). africa_asia = Africa and Asia; europe_america = every other country.';

-- Region of a business, from its wallet currency.
create or replace function public._catalogue_fee_region(p_currency text)
returns text
language sql
immutable
as $$
  select case when upper(coalesce(p_currency, 'NGN')) = any (array[
      'EUR','GBP','CHF','SEK','NOK','DKK','PLN','CZK','HUF','RON','BGN','ISK',
      'RSD','UAH','TRY','ALL','BAM','MKD','MDL','GEL','AMD','BYN','RUB',
      'USD','CAD','MXN','BRL','ARS','CLP','COP','PEN','UYU','PYG','BOB',
      'VES','GTQ','CRC','DOP','JMD','TTD','BSD','BBD','HNL','NIO','PAB',
      'AUD','NZD','FJD','PGK'])
    then 'europe_america' else 'africa_asia' end;
$$;

------------------------------------------------------------------------
-- 3. Take the fee when a catalogue order is saved (web and in-app)
------------------------------------------------------------------------
create or replace function public._catalogue_order_fee()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  w public.wallets;
  v_fee numeric;
begin
  select * into w from public.wallets where user_id = new.owner_id for update;
  if not found then return new; end if;

  select fee_sfz into v_fee from public.catalogue_web_fees
   where region = public._catalogue_fee_region(w.currency::text);
  v_fee := least(coalesce(v_fee, 0), greatest(coalesce(new.sfz_amount, 0), 0));
  if v_fee <= 0 then return new; end if;

  update public.wallets
     set schatz_balance = schatz_balance - v_fee,
         balance = greatest(coalesce(balance, 0) - public._sfz_to_local(v_fee, w.currency::text, 0), 0),
         updated_at = now()
   where id = w.id;

  begin
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, fee_amount, currency, balance_after,
       provider, reference, metadata)
    values (w.id, new.owner_id, 'send_money_out', 'success', v_fee, 0, 'SFZ',
            coalesce(w.schatz_balance, 0) - v_fee, 'internal', 'FEE-' || new.reference,
            jsonb_build_object('note', 'Catalogue fee', 'kind', 'catalogue_fee',
                               'recipient_handle', 'Catalogue fee',
                               'order_reference', new.reference));
  exception when others then
    raise notice 'fee record skipped: %', sqlerrm;
  end;
  return new;
end;
$$;
revoke all on function public._catalogue_order_fee() from public, anon, authenticated;

drop trigger if exists trg_catalogue_order_fee on public.catalogue_orders;
create trigger trg_catalogue_order_fee
  after insert on public.catalogue_orders
  for each row execute function public._catalogue_order_fee();

-- Web store payment no longer takes its own fee (the order's fee covers it).
create or replace function public.catalogue_web_pay(p_web_order uuid, p_customer uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  o public.catalogue_web_orders;
  b public.business_profiles;
  v_conv uuid;
  v_res jsonb;
  v_order public.catalogue_orders;
  v_cname text;
  v_cacct text;
  v_receipt jsonb;
  v_items jsonb;
begin
  select * into o from public.catalogue_web_orders where id = p_web_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.status = 'paid' then return o.receipt; end if;
  if o.status <> 'pending' or o.expires_at < now() then
    raise exception 'This order has expired. Go back to the store and try again.';
  end if;
  if o.owner_id = p_customer then raise exception 'You cannot buy from your own store'; end if;

  -- The 1:1 chat, when they already have one (for the order card and receipt).
  select c.id into v_conv from public.conversations c
   where (c.user_a_id = p_customer and c.user_b_id = o.owner_id)
      or (c.user_a_id = o.owner_id and c.user_b_id = p_customer)
   limit 1;

  -- Act as the customer for the payment (PIN and code were checked).
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_customer, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_customer::text, true);

  v_res := public.catalogue_checkout(o.owner_id, o.items, v_conv, o.id);
  if coalesce((v_res->>'success')::boolean, false) is not true then
    raise exception '%', coalesce(v_res->>'message', 'Payment did not go through');
  end if;
  select * into v_order from public.catalogue_orders where id = (v_res->>'order_id')::uuid;

  -- The catalogue fee is now taken when the order is saved (SQL 107),
  -- for web and in-app payments alike.

  select * into b from public.business_profiles where user_id = o.owner_id;
  select coalesce(nullif(trim(full_name), ''), 'Customer') into v_cname
    from public.profiles where id = p_customer;
  select schatz_account_number into v_cacct from public.wallets where user_id = p_customer;
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', x->>'name', 'qty', (x->>'qty')::int, 'price', (x->>'price')::numeric)), '[]')
    into v_items
    from jsonb_array_elements(v_order.items) x;

  v_receipt := jsonb_build_object(
    'reference', v_order.reference,
    'paid_at', v_order.created_at,
    'business_name', b.business_name,
    'business_address', b.address,
    'business_email', b.email,
    'customer_name', v_cname,
    'customer_account', case when length(coalesce(v_cacct, '')) > 6
                             then left(v_cacct, 3) || repeat('•', length(v_cacct) - 7) || right(v_cacct, 4)
                             else coalesce(v_cacct, '') end,
    'items', v_items,
    'total', v_order.total,
    'currency', v_order.currency,
    'method', 'SchatzWallet',
    'status', 'Paid');

  update public.catalogue_web_orders
     set status = 'paid', customer_id = p_customer, order_id = v_order.id, receipt = v_receipt
   where id = o.id;
  return v_receipt;
end;
$$;
revoke all on function public.catalogue_web_pay(uuid, uuid) from public, anon, authenticated;
grant execute on function public.catalogue_web_pay(uuid, uuid) to service_role;
revoke all on function public.catalogue_web_pay(uuid, uuid) from public, anon, authenticated;
grant execute on function public.catalogue_web_pay(uuid, uuid) to service_role;

------------------------------------------------------------------------
-- 4. Correct the old fee rows that showed -0
------------------------------------------------------------------------
update public.wallet_transactions
   set amount = fee_amount,
       fee_amount = 0,
       currency = 'SFZ',
       metadata = coalesce(metadata, '{}'::jsonb)
                  || jsonb_build_object('note', 'Catalogue fee', 'recipient_handle', 'Catalogue fee')
 where metadata->>'kind' = 'catalogue_web_fee'
   and coalesce(amount, 0) = 0
   and coalesce(fee_amount, 0) > 0;

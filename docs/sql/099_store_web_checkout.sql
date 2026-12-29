-- 099: pay for a web store cart on checkout.schatzpay.com.
--
-- Flow (edge function "schatzpay", routes /store/...):
--   1. The cart becomes a web order (prices checked on the server).
--   2. The customer enters their SchatzWallet account and PIN; a 6-digit
--      code appears in their SchatzApp (same sheet as SchatzPay codes).
--   3. With the right code the order is paid: Schatz moves from the
--      customer to the business, the business pays the web store fee,
--      the order is saved, and the order card and receipt are posted in
--      their chat if they already have one.
-- Fee: flat, taken from the business, per web store order only (orders
-- placed inside SchatzApp have no fee).

create table if not exists public.catalogue_web_fees (
  region  text primary key,          -- 'africa_asia' | 'europe_america'
  fee_sfz numeric not null check (fee_sfz >= 0)
);
insert into public.catalogue_web_fees (region, fee_sfz) values
  ('africa_asia', 2.5),
  ('europe_america', 2.5)   -- change when the client confirms this rate
on conflict (region) do nothing;
alter table public.catalogue_web_fees enable row level security;
grant all on public.catalogue_web_fees to service_role;

create table if not exists public.catalogue_web_orders (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique,
  owner_id    uuid not null,
  items       jsonb not null,
  total       numeric not null,
  currency    text not null,
  status      text not null default 'pending'
              check (status in ('pending', 'paid', 'expired')),
  customer_id uuid,
  order_id    uuid,
  receipt     jsonb,
  expires_at  timestamptz not null default now() + interval '1 hour',
  created_at  timestamptz not null default now()
);
alter table public.catalogue_web_orders enable row level security;
grant all on public.catalogue_web_orders to service_role;

create table if not exists public.catalogue_web_approvals (
  id           uuid primary key default gen_random_uuid(),
  web_order_id uuid not null references public.catalogue_web_orders(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  code         text not null,
  attempts     int not null default 0,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'expired')),
  expires_at   timestamptz not null,
  created_at   timestamptz not null default now()
);
create index if not exists catalogue_web_approvals_user
  on public.catalogue_web_approvals (user_id, created_at desc);
alter table public.catalogue_web_approvals enable row level security;
drop policy if exists catalogue_web_approvals_own on public.catalogue_web_approvals;
create policy catalogue_web_approvals_own on public.catalogue_web_approvals
  for select to authenticated using (user_id = auth.uid());
grant select on public.catalogue_web_approvals to authenticated;
grant all on public.catalogue_web_approvals to service_role;

-- 1. Cart -> web order.
create or replace function public.catalogue_web_create(p_slug text, p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  b public.business_profiles;
  it jsonb;
  p public.catalogue_products;
  v_qty int;
  v_lines jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_cur text;
  v_code text;
begin
  select * into b from public.business_profiles where store_slug = lower(trim(p_slug));
  if not found or not public._catalogue_open(b.user_id) then
    raise exception 'This store is not available';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Your cart is empty';
  end if;
  if jsonb_array_length(p_items) > 50 then
    raise exception 'Too many items in one order';
  end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_qty := coalesce((it->>'qty')::int, 0);
    if v_qty < 1 or v_qty > 99 then raise exception 'Check the quantities in your cart'; end if;
    select * into p from public.catalogue_products
     where id = (it->>'product_id')::uuid and owner_id = b.user_id and active;
    if not found then raise exception 'An item in your cart is no longer available'; end if;
    if v_cur is null then v_cur := upper(p.currency);
    elsif v_cur <> upper(p.currency) then raise exception 'Items use different currencies';
    end if;
    v_total := v_total + p.price * v_qty;
    v_lines := v_lines || jsonb_build_object('product_id', p.id, 'qty', v_qty);
  end loop;
  v_code := 'co_' || replace(gen_random_uuid()::text, '-', '');
  insert into public.catalogue_web_orders (code, owner_id, items, total, currency)
  values (v_code, b.user_id, v_lines, v_total, v_cur);
  return jsonb_build_object('code', v_code, 'total', v_total, 'currency', v_cur,
                            'business_name', b.business_name);
end;
$$;
revoke all on function public.catalogue_web_create(text, jsonb) from public, anon, authenticated;
grant execute on function public.catalogue_web_create(text, jsonb) to service_role;

-- 3. Pay it as the customer (called by the edge function after the code).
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
  v_fee numeric;
  w public.wallets;
  v_europe text[] := array['EUR','GBP','CHF','SEK','NOK','DKK','PLN','CZK',
                           'HUF','RON','BGN','ISK','USD','CAD'];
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

  -- Web store fee, paid by the business (flat, by the business's region).
  select * into w from public.wallets where user_id = o.owner_id for update;
  select fee_sfz into v_fee from public.catalogue_web_fees
   where region = case when upper(coalesce(w.currency::text, 'NGN')) = any (v_europe)
                       then 'europe_america' else 'africa_asia' end;
  v_fee := least(coalesce(v_fee, 0), greatest(v_order.sfz_amount, 0));
  if v_fee > 0 and coalesce((v_res->>'duplicate')::boolean, false) is not true then
    update public.wallets
       set schatz_balance = schatz_balance - v_fee,
           balance = greatest(coalesce(balance, 0) - public._sfz_to_local(v_fee, w.currency::text, 0), 0),
           updated_at = now()
     where user_id = o.owner_id;
    begin
      insert into public.wallet_transactions
        (wallet_id, user_id, type, status, amount, fee_amount, currency, balance_after,
         provider, reference, metadata)
      values (w.id, o.owner_id, 'send_money_out', 'success', 0, v_fee, w.currency,
              coalesce(w.balance, 0), 'internal', 'FEE-' || v_order.reference,
              json_build_object('note', 'Web store fee', 'kind', 'catalogue_web_fee',
                                'order_reference', v_order.reference));
    exception when others then
      raise notice 'fee record skipped: %', sqlerrm;
    end;
  end if;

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

-- Codes waiting in my SchatzApp for a web store payment.
create or replace function public.catalogue_my_codes()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'kind', 'code', 'code', a.code, 'expires_at', a.expires_at,
           'merchant_name', coalesce(nullif(trim(bp.business_name), ''), 'Business'),
           'amount', o.total, 'currency', o.currency)
           order by a.created_at desc), '[]'::jsonb)
    from public.catalogue_web_approvals a
    join public.catalogue_web_orders o on o.id = a.web_order_id
    left join public.business_profiles bp on bp.user_id = o.owner_id
   where a.user_id = auth.uid()
     and a.status = 'pending'
     and a.expires_at > now();
$$;
revoke all on function public.catalogue_my_codes() from public, anon;
grant execute on function public.catalogue_my_codes() to authenticated, service_role;

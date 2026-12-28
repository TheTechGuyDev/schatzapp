-- 092: Business catalogue, Pay with Schatz checkout, and reviews.
--
-- catalogue_products  the owner's products (price in the owner's wallet
--                     currency). Customers see them while the owner has
--                     the Business plan and the catalogue switched on.
-- catalogue_orders    paid orders. Checkout reprices every item on the
--                     server, moves Schatz with transfer_schatz (PIN
--                     needed), then posts an order card and a receipt in
--                     the 1:1 chat.
-- catalogue_reviews   one review per customer per business, open for one
--                     month after the customer's latest catalogue purchase.

-- New chat card types: catalogue_order and catalogue_receipt
-- (works whether message_type is an enum or a text check list).
do $$
declare
  t text;
  c record;
  def text;
  v text;
begin
  select format('%I.%I', n.nspname, ty.typname) into t
    from pg_attribute a
    join pg_class cl on cl.oid = a.attrelid
    join pg_namespace cn on cn.oid = cl.relnamespace
    join pg_type ty on ty.oid = a.atttypid
    join pg_namespace n on n.oid = ty.typnamespace
   where cn.nspname = 'public' and cl.relname = 'messages'
     and a.attname = 'message_type' and ty.typtype = 'e';
  foreach v in array array['catalogue_order', 'catalogue_receipt'] loop
    if t is not null then
      execute format('alter type %s add value if not exists %L', t, v);
    end if;
    for c in
      select con.conname, pg_get_constraintdef(con.oid) as d
        from pg_constraint con
        join pg_class cl on cl.oid = con.conrelid
        join pg_namespace cn on cn.oid = cl.relnamespace
       where cn.nspname = 'public' and cl.relname = 'messages'
         and con.contype = 'c'
         and pg_get_constraintdef(con.oid) ilike '%message_type%'
         and pg_get_constraintdef(con.oid) not ilike ('%''' || v || '''%')
    loop
      def := c.d;
      if def ilike '%ARRAY[%' then
        def := regexp_replace(def, 'ARRAY\[', 'ARRAY[''' || v || '''::text, ', 'i');
        execute format('alter table public.messages drop constraint %I', c.conname);
        execute format('alter table public.messages add constraint %I %s', c.conname, def);
      end if;
    end loop;
  end loop;
end $$;

create table if not exists public.catalogue_products (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 60),
  price       numeric not null check (price > 0 and price < 100000000),
  currency    text not null default 'NGN' check (char_length(currency) = 3),
  category    text not null default '' check (char_length(category) <= 30),
  description text not null default '' check (char_length(description) <= 400),
  photo_url   text not null default '' check (char_length(photo_url) <= 600),
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);
create index if not exists catalogue_products_owner on public.catalogue_products (owner_id, created_at desc);

create or replace function public._catalogue_open(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = public, extensions
as $$
  select public._has_business_plan(p_owner) and exists (
    select 1 from public.business_profiles
     where user_id = p_owner and catalogue_enabled);
$$;
revoke all on function public._catalogue_open(uuid) from public, anon;
grant execute on function public._catalogue_open(uuid) to authenticated, service_role;

alter table public.catalogue_products enable row level security;
drop policy if exists catalogue_products_read on public.catalogue_products;
create policy catalogue_products_read on public.catalogue_products
  for select to authenticated
  using (owner_id = auth.uid() or (active and public._catalogue_open(owner_id)));
drop policy if exists catalogue_products_insert on public.catalogue_products;
create policy catalogue_products_insert on public.catalogue_products
  for insert to authenticated
  with check (owner_id = auth.uid() and public._has_business_plan(auth.uid()));
drop policy if exists catalogue_products_update on public.catalogue_products;
create policy catalogue_products_update on public.catalogue_products
  for update to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid());
drop policy if exists catalogue_products_delete on public.catalogue_products;
create policy catalogue_products_delete on public.catalogue_products
  for delete to authenticated
  using (owner_id = auth.uid());
grant select, insert, update, delete on public.catalogue_products to authenticated;
grant all on public.catalogue_products to service_role;

create table if not exists public.catalogue_orders (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null,
  customer_id     uuid not null,
  conversation_id uuid,
  items           jsonb not null,
  total           numeric not null,
  currency        text not null,
  sfz_amount      numeric not null,
  reference       text not null,
  idempotency_key uuid not null,
  created_at      timestamptz not null default now(),
  unique (customer_id, idempotency_key)
);
alter table public.catalogue_orders enable row level security;
drop policy if exists catalogue_orders_read on public.catalogue_orders;
create policy catalogue_orders_read on public.catalogue_orders
  for select to authenticated
  using (owner_id = auth.uid() or customer_id = auth.uid());
grant select on public.catalogue_orders to authenticated;
grant all on public.catalogue_orders to service_role;

create table if not exists public.catalogue_reviews (
  owner_id    uuid not null,
  customer_id uuid not null,
  stars       int not null check (stars between 1 and 5),
  body        text not null default '' check (char_length(body) <= 500),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (owner_id, customer_id)
);
alter table public.catalogue_reviews enable row level security;
drop policy if exists catalogue_reviews_read on public.catalogue_reviews;
create policy catalogue_reviews_read on public.catalogue_reviews
  for select to authenticated using (true);
grant select on public.catalogue_reviews to authenticated;
grant all on public.catalogue_reviews to service_role;

-- Pay for a cart. p_items: [{"product_id": "...", "qty": 2}, ...]
create or replace function public.catalogue_checkout(
  p_owner uuid,
  p_items jsonb,
  p_conversation_id uuid,
  p_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
  v_existing public.catalogue_orders;
  it jsonb;
  p public.catalogue_products;
  v_qty int;
  v_lines jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_cur text;
  v_rate numeric;
  v_sfz numeric;
  v_res json;
  v_ref text;
  v_order uuid;
  v_name text;
  v_count int := 0;
begin
  if v_me is null then raise exception 'Not signed in'; end if;
  if p_owner = v_me then raise exception 'You cannot buy from your own catalogue'; end if;
  if p_key is null then raise exception 'Missing request id'; end if;

  select * into v_existing from public.catalogue_orders
   where customer_id = v_me and idempotency_key = p_key;
  if found then
    return jsonb_build_object('success', true, 'order_id', v_existing.id,
                              'reference', v_existing.reference, 'duplicate', true);
  end if;

  if not public._catalogue_open(p_owner) then
    raise exception 'This catalogue is not available';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Your cart is empty';
  end if;
  if jsonb_array_length(p_items) > 50 then
    raise exception 'Too many items in one order';
  end if;

  -- The chat must be the 1:1 chat between the two.
  if p_conversation_id is not null and not exists (
    select 1 from public.conversations c
     where c.id = p_conversation_id
       and ((c.user_a_id = v_me and c.user_b_id = p_owner)
         or (c.user_a_id = p_owner and c.user_b_id = v_me))
  ) then
    raise exception 'Chat not found';
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    v_qty := coalesce((it->>'qty')::int, 0);
    if v_qty < 1 or v_qty > 99 then raise exception 'Check the quantities in your cart'; end if;
    select * into p from public.catalogue_products
     where id = (it->>'product_id')::uuid and owner_id = p_owner and active;
    if not found then raise exception 'An item in your cart is no longer available'; end if;
    if v_cur is null then v_cur := upper(p.currency);
    elsif v_cur <> upper(p.currency) then raise exception 'Items use different currencies';
    end if;
    v_total := v_total + p.price * v_qty;
    v_count := v_count + v_qty;
    v_lines := v_lines || jsonb_build_object(
      'product_id', p.id, 'name', p.name, 'price', p.price, 'qty', v_qty,
      'photo_url', p.photo_url);
  end loop;

  v_rate := case when v_cur = 'EUR' then 1 else (
    select nullif((rates->>v_cur)::numeric, 0) from public.fx_rates where base = 'EUR') end;
  if v_rate is null then raise exception 'Could not get the exchange rate. Try again.'; end if;
  v_sfz := round(v_total / v_rate * 100, 2);
  if v_sfz <= 0 then raise exception 'Could not price this order'; end if;

  select coalesce(nullif(trim(business_name), ''), 'Business') into v_name
    from public.business_profiles where user_id = p_owner;

  v_res := public.transfer_schatz(v_me, p_owner, v_sfz,
             'Catalogue order: ' || coalesce(v_name, 'Business'), null, null, p_key);
  if coalesce((v_res->>'success')::boolean, false) is not true then
    raise exception '%', coalesce(v_res->>'message', 'Payment did not go through');
  end if;

  v_ref := 'ORD-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
  insert into public.catalogue_orders
    (owner_id, customer_id, conversation_id, items, total, currency, sfz_amount, reference, idempotency_key)
  values (p_owner, v_me, p_conversation_id, v_lines, v_total, v_cur, v_sfz, v_ref, p_key)
  returning id into v_order;

  if p_conversation_id is not null then
    insert into public.messages (conversation_id, sender_id, message_type, content)
    values (p_conversation_id, v_me, 'catalogue_order', jsonb_build_object(
      'order_id', v_order, 'reference', v_ref, 'business', v_name,
      'items', v_lines, 'count', v_count, 'total', v_total, 'currency', v_cur)::text);
    insert into public.messages (conversation_id, sender_id, message_type, content)
    values (p_conversation_id, v_me, 'catalogue_receipt', jsonb_build_object(
      'order_id', v_order, 'reference', v_ref, 'business', v_name,
      'count', v_count, 'total', v_total, 'currency', v_cur,
      'paid_at', now(), 'payment_ref', v_res->>'reference')::text);
  end if;

  return jsonb_build_object('success', true, 'order_id', v_order, 'reference', v_ref,
                            'total', v_total, 'currency', v_cur);
end;
$$;
revoke all on function public.catalogue_checkout(uuid, jsonb, uuid, uuid) from public, anon;
grant execute on function public.catalogue_checkout(uuid, jsonb, uuid, uuid) to authenticated, service_role;

-- Can I review this business? Open for 1 month after my latest order.
create or replace function public.catalogue_can_review(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = public, extensions
as $$
  select exists (
    select 1 from public.catalogue_orders
     where owner_id = p_owner and customer_id = auth.uid()
       and created_at > now() - interval '1 month');
$$;
revoke all on function public.catalogue_can_review(uuid) from public, anon;
grant execute on function public.catalogue_can_review(uuid) to authenticated, service_role;

create or replace function public.catalogue_review(p_owner uuid, p_stars int, p_body text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if not public.catalogue_can_review(p_owner) then
    raise exception 'Only customers who bought from this catalogue in the last month can review';
  end if;
  if p_stars is null or p_stars < 1 or p_stars > 5 then
    raise exception 'Choose 1 to 5 stars';
  end if;
  insert into public.catalogue_reviews (owner_id, customer_id, stars, body)
  values (p_owner, auth.uid(), p_stars, left(coalesce(trim(p_body), ''), 500))
  on conflict (owner_id, customer_id) do update
    set stars = excluded.stars, body = excluded.body, updated_at = now();
end;
$$;
revoke all on function public.catalogue_review(uuid, int, text) from public, anon;
grant execute on function public.catalogue_review(uuid, int, text) to authenticated, service_role;

create or replace function public.catalogue_rating(p_owner uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select jsonb_build_object(
    'average', coalesce(round(avg(stars)::numeric, 1), 0),
    'count', count(*))
  from public.catalogue_reviews where owner_id = p_owner;
$$;
revoke all on function public.catalogue_rating(uuid) from public, anon;
grant execute on function public.catalogue_rating(uuid) to authenticated, service_role;

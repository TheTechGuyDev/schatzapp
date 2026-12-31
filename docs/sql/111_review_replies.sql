-- 111: sellers reply to product reviews, and review notifications.
-- * The seller of an item can reply to each review once (edit or delete it).
-- * New or updated review: the seller gets a notification.
-- * Seller's reply: the buyer gets a notification.
-- Tapping either notification opens that item's reviews.

-- Product reviews table and buyer check (also in SQL 109; safe to run again).
create table if not exists public.catalogue_product_reviews (
  product_id  uuid not null references public.catalogue_products(id) on delete cascade,
  customer_id uuid not null,
  stars       int not null check (stars between 1 and 5),
  body        text not null default '' check (char_length(body) <= 500),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (product_id, customer_id)
);
alter table public.catalogue_product_reviews enable row level security;
-- Read and write only through the functions below.
revoke all on public.catalogue_product_reviews from anon, authenticated;
grant all on public.catalogue_product_reviews to service_role;

-- Did this person buy this product in the last 2 months?
create or replace function public._bought_product_recently(p_product uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_user is not null and exists (
    select 1 from public.catalogue_orders o
     where o.customer_id = p_user
       and o.created_at > now() - interval '2 months'
       and exists (select 1 from jsonb_array_elements(o.items) it
                    where it->>'product_id' = p_product::text));
$$;
revoke all on function public._bought_product_recently(uuid, uuid) from public, anon, authenticated;


alter table public.catalogue_product_reviews add column if not exists reply text;
alter table public.catalogue_product_reviews add column if not exists reply_at timestamptz;
alter table public.notifications add column if not exists data jsonb;

create or replace function public.catalogue_product_info(p_product uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  p public.catalogue_products;
  v_owner boolean;
  v_rating jsonb;
  v_reviews jsonb;
  v_mine jsonb;
  v_business text;
begin
  select * into p from public.catalogue_products where id = p_product and active;
  if not found then return null; end if;
  v_owner := auth.uid() is not null and auth.uid() = p.owner_id;

  select coalesce(nullif(trim(business_name), ''), 'the seller') into v_business
    from public.business_profiles where user_id = p.owner_id;

  select jsonb_build_object('average', coalesce(round(avg(stars)::numeric, 1), 0),
                            'count', count(*))
    into v_rating
    from public.catalogue_product_reviews where product_id = p.id;

  select coalesce(jsonb_agg(x order by at desc), '[]'::jsonb) into v_reviews
    from (select jsonb_build_object(
                   'name', coalesce(nullif(split_part(trim(pr.full_name), ' ', 1), ''), 'Customer'),
                   'stars', r.stars,
                   'body', r.body,
                   'date', r.updated_at,
                   'reply', r.reply,
                   'reply_at', r.reply_at,
                   -- Only the seller gets the key needed to reply.
                   'key', case when v_owner then r.customer_id end) as x,
                 r.updated_at as at
            from public.catalogue_product_reviews r
            left join public.profiles pr on pr.id = r.customer_id
           where r.product_id = p.id
           order by r.updated_at desc
           limit 40) q;

  if auth.uid() is not null then
    select jsonb_build_object('stars', stars, 'body', body) into v_mine
      from public.catalogue_product_reviews
     where product_id = p.id and customer_id = auth.uid();
  end if;

  return jsonb_build_object(
    'id', p.id,
    'name', p.name,
    'description', p.description,
    'business', coalesce(v_business, 'the seller'),
    'is_owner', v_owner,
    'rating', v_rating,
    'reviews', v_reviews,
    'can_review', not v_owner and public._bought_product_recently(p.id, auth.uid()),
    'my_review', v_mine);
end;
$$;
revoke all on function public.catalogue_product_info(uuid) from public;
grant execute on function public.catalogue_product_info(uuid) to anon, authenticated, service_role;

create or replace function public.catalogue_product_review(p_product uuid, p_stars int, p_body text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  p public.catalogue_products;
  v_body text := left(coalesce(trim(p_body), ''), 500);
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into p from public.catalogue_products where id = p_product;
  if not found then raise exception 'Item not found'; end if;
  if p.owner_id = auth.uid() then raise exception 'You cannot review your own item'; end if;
  if not public._bought_product_recently(p_product, auth.uid()) then
    raise exception 'Only customers who bought this item in the last 2 months can review it';
  end if;
  if p_stars is null or p_stars < 1 or p_stars > 5 then
    raise exception 'Choose 1 to 5 stars';
  end if;
  insert into public.catalogue_product_reviews (product_id, customer_id, stars, body)
  values (p_product, auth.uid(), p_stars, v_body)
  on conflict (product_id, customer_id) do update
    set stars = excluded.stars, body = excluded.body, updated_at = now();

  -- Tell the seller.
  begin
    insert into public.notifications (user_id, from_user_id, type, title, body, data)
    values (p.owner_id, auth.uid(), 'product_review',
            'New ' || repeat('⭐', p_stars) || ' review on ' || p.name,
            case when v_body = '' then 'A customer rated your item.' else left(v_body, 140) end,
            jsonb_build_object('product_id', p.id));
  exception when others then null;
  end;
end;
$$;
revoke all on function public.catalogue_product_review(uuid, int, text) from public, anon;
grant execute on function public.catalogue_product_review(uuid, int, text) to authenticated, service_role;

-- Seller's reply to one review. An empty reply deletes it.
create or replace function public.catalogue_product_reply(p_product uuid, p_customer uuid, p_reply text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  p public.catalogue_products;
  v_reply text := nullif(left(coalesce(trim(p_reply), ''), 500), '');
  v_business text;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into p from public.catalogue_products where id = p_product;
  if not found or p.owner_id <> auth.uid() then
    raise exception 'Only the seller of this item can reply';
  end if;
  update public.catalogue_product_reviews
     set reply = v_reply,
         reply_at = case when v_reply is null then null else now() end
   where product_id = p_product and customer_id = p_customer;
  if not found then raise exception 'Review not found'; end if;

  if v_reply is not null then
    select coalesce(nullif(trim(business_name), ''), 'The seller') into v_business
      from public.business_profiles where user_id = p.owner_id;
    begin
      insert into public.notifications (user_id, from_user_id, type, title, body, data)
      values (p_customer, auth.uid(), 'review_reply',
              coalesce(v_business, 'The seller') || ' replied to your review',
              left(v_reply, 140),
              jsonb_build_object('product_id', p.id));
    exception when others then null;
    end;
  end if;
end;
$$;
revoke all on function public.catalogue_product_reply(uuid, uuid, text) from public, anon;
grant execute on function public.catalogue_product_reply(uuid, uuid, text) to authenticated, service_role;

-- Business reviews: open for 2 months after the latest order.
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
       and created_at > now() - interval '2 months');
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
    raise exception 'Only customers who bought from this catalogue in the last 2 months can review';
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

notify pgrst, 'reload schema';

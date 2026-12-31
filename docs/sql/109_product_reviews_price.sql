-- 109: product prices up to 900,000,000, and reviews per product.
-- * The old price rule stopped at 99,999,999.
-- * Reviews are now for a product: only someone who bought that product can
--   rate and review it, within 2 months of their latest purchase of it.
-- * catalogue_product_info(product): description, rating, reviews and
--   whether I can review it (for the "View description" pop-up; the web
--   store can read it without signing in).
-- * Business reviews (the ⋯ sheet) also stay open for 2 months.

alter table public.catalogue_products
  drop constraint if exists catalogue_products_price_check;
alter table public.catalogue_products
  add constraint catalogue_products_price_check
  check (price > 0 and price <= 900000000);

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

create or replace function public.catalogue_product_info(p_product uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  p public.catalogue_products;
  v_rating jsonb;
  v_reviews jsonb;
  v_mine jsonb;
begin
  select * into p from public.catalogue_products where id = p_product and active;
  if not found then return null; end if;

  select jsonb_build_object('average', coalesce(round(avg(stars)::numeric, 1), 0),
                            'count', count(*))
    into v_rating
    from public.catalogue_product_reviews where product_id = p.id;

  select coalesce(jsonb_agg(x order by x.at desc), '[]'::jsonb) into v_reviews
    from (select jsonb_build_object(
                   'name', coalesce(nullif(split_part(trim(pr.full_name), ' ', 1), ''), 'Customer'),
                   'stars', r.stars,
                   'body', r.body,
                   'date', r.updated_at) as x,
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
    'rating', v_rating,
    'reviews', v_reviews,
    'can_review', public._bought_product_recently(p.id, auth.uid()),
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
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if not public._bought_product_recently(p_product, auth.uid()) then
    raise exception 'Only customers who bought this item in the last 2 months can review it';
  end if;
  if p_stars is null or p_stars < 1 or p_stars > 5 then
    raise exception 'Choose 1 to 5 stars';
  end if;
  insert into public.catalogue_product_reviews (product_id, customer_id, stars, body)
  values (p_product, auth.uid(), p_stars, left(coalesce(trim(p_body), ''), 500))
  on conflict (product_id, customer_id) do update
    set stars = excluded.stars, body = excluded.body, updated_at = now();
end;
$$;
revoke all on function public.catalogue_product_review(uuid, int, text) from public, anon;
grant execute on function public.catalogue_product_review(uuid, int, text) to authenticated, service_role;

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

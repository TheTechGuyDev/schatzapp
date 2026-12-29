-- 097: up to 4 photos per product, and a public store link
-- (checkout.schatzpay.com/store/<slug>) that opens in any browser.

alter table public.catalogue_products
  add column if not exists photos text[] not null default '{}';

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'catalogue_products_photos_max4'
  ) then
    alter table public.catalogue_products
      add constraint catalogue_products_photos_max4
      check (coalesce(array_length(photos, 1), 0) <= 4);
  end if;
end $$;

-- Products saved before this keep their one photo.
update public.catalogue_products
   set photos = array[photo_url]
 where photo_url <> '' and coalesce(array_length(photos, 1), 0) = 0;

alter table public.business_profiles
  add column if not exists store_slug text;

create unique index if not exists business_profiles_store_slug
  on public.business_profiles (store_slug);

-- vastagency, vastagency2, ... made from the business name.
create or replace function public._business_set_slug()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_base text;
  v_slug text;
  n int := 1;
begin
  if new.store_slug is not null and new.store_slug <> '' then
    return new;
  end if;
  v_base := left(regexp_replace(lower(coalesce(new.business_name, '')), '[^a-z0-9]+', '', 'g'), 30);
  if v_base = '' then
    v_base := 'store';
  end if;
  v_slug := v_base;
  while exists (select 1 from public.business_profiles
                 where store_slug = v_slug and user_id <> new.user_id) loop
    n := n + 1;
    v_slug := v_base || n::text;
  end loop;
  new.store_slug := v_slug;
  return new;
end;
$$;
revoke all on function public._business_set_slug() from public, anon, authenticated;

drop trigger if exists trg_business_set_slug on public.business_profiles;
create trigger trg_business_set_slug
  before insert or update on public.business_profiles
  for each row execute function public._business_set_slug();

-- Give existing businesses their slug.
update public.business_profiles set updated_at = updated_at where store_slug is null;

-- The public store: business details and products. No sign-in needed.
create or replace function public.store_public(p_slug text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  b public.business_profiles;
  v_avatar text;
  v_rating jsonb;
  v_products jsonb;
begin
  select * into b from public.business_profiles
   where store_slug = lower(trim(p_slug));
  if not found or not b.catalogue_enabled
     or not public._has_business_plan(b.user_id) then
    return null;
  end if;
  select avatar_url into v_avatar from public.profiles where id = b.user_id;
  select jsonb_build_object('average', coalesce(round(avg(stars)::numeric, 1), 0),
                            'count', count(*))
    into v_rating
    from public.catalogue_reviews where owner_id = b.user_id;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', p.id, 'name', p.name, 'price', p.price, 'currency', p.currency,
           'category', p.category, 'description', p.description,
           'photos', case when coalesce(array_length(p.photos, 1), 0) > 0
                          then to_jsonb(p.photos)
                          when p.photo_url <> '' then jsonb_build_array(p.photo_url)
                          else '[]'::jsonb end)
           order by p.created_at desc), '[]'::jsonb)
    into v_products
    from public.catalogue_products p
   where p.owner_id = b.user_id and p.active;
  return jsonb_build_object(
    'owner_id', b.user_id,
    'slug', b.store_slug,
    'business_name', b.business_name,
    'category', b.category,
    'about', b.about,
    'cover_url', b.cover_url,
    'avatar_url', coalesce(v_avatar, ''),
    'hours', b.hours,
    'address', b.address,
    'map_link', b.map_link,
    'email', b.email,
    'phone', b.phone,
    'rating', v_rating,
    'products', v_products);
end;
$$;
revoke all on function public.store_public(text) from public;
grant execute on function public.store_public(text) to anon, authenticated, service_role;

-- business_public also returns the store link slug.
create or replace function public.business_public(p_owner uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  b public.business_profiles;
  v_acct text;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into b from public.business_profiles where user_id = p_owner;
  if not found or not public._has_business_plan(p_owner) then
    return null;
  end if;
  if b.payment_enabled then
    select schatz_account_number into v_acct
      from public.wallets where user_id = p_owner;
  end if;
  return jsonb_build_object(
    'user_id', b.user_id,
    'business_name', b.business_name,
    'category', b.category,
    'about', b.about,
    'cover_url', b.cover_url,
    'hours', b.hours,
    'address', b.address,
    'map_link', b.map_link,
    'email', b.email,
    'phone', b.phone,
    'catalogue_enabled', b.catalogue_enabled,
    'payment_enabled', b.payment_enabled,
    'store_slug', b.store_slug,
    'account_number', case when b.payment_enabled then v_acct end);
end;
$$;
revoke all on function public.business_public(uuid) from public, anon;
grant execute on function public.business_public(uuid) to authenticated, service_role;

-- My catalogue purchases, newest first (purchase history).
create or replace function public.my_catalogue_orders()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', o.id, 'reference', o.reference, 'total', o.total,
           'currency', o.currency, 'items', o.items, 'created_at', o.created_at,
           'owner_id', o.owner_id,
           'business_name', coalesce(nullif(trim(bp.business_name), ''), 'Business'))
           order by o.created_at desc), '[]'::jsonb)
    from public.catalogue_orders o
    left join public.business_profiles bp on bp.user_id = o.owner_id
   where o.customer_id = auth.uid();
$$;
revoke all on function public.my_catalogue_orders() from public, anon;
grant execute on function public.my_catalogue_orders() to authenticated, service_role;

-- 114: reviews and replies can't be edited.
-- * A buyer posts one review per item, and it can't be changed.
-- * A seller replies once per review, and it can't be changed or deleted.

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
  -- One review per item; it can't be changed after posting.
  if exists (select 1 from public.catalogue_product_reviews
              where product_id = p_product and customer_id = auth.uid()) then
    raise exception 'You have already reviewed this item';
  end if;
  insert into public.catalogue_product_reviews (product_id, customer_id, stars, body)
  values (p_product, auth.uid(), p_stars, v_body);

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

revoke all on function public.catalogue_product_review(uuid, int, text) from public, anon;
grant execute on function public.catalogue_product_review(uuid, int, text) to authenticated, service_role;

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
  if v_reply is null then raise exception 'Write a reply'; end if;
  -- One reply per review; it can't be changed after posting.
  update public.catalogue_product_reviews
     set reply = v_reply, reply_at = now()
   where product_id = p_product and customer_id = p_customer
     and coalesce(reply, '') = '';
  if not found then
    if exists (select 1 from public.catalogue_product_reviews
                where product_id = p_product and customer_id = p_customer) then
      raise exception 'You have already replied to this review';
    end if;
    raise exception 'Review not found';
  end if;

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

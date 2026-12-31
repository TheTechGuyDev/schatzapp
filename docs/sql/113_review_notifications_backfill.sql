-- 113 (step 2 of 2): send the review notifications that were missed
-- (reviews and replies made before step 1). Each one only once.
insert into public.notifications (user_id, from_user_id, type, title, body, data)
select p.owner_id, r.customer_id, 'product_review',
       'New ' || repeat('⭐', r.stars) || ' review on ' || p.name,
       case when coalesce(r.body, '') = '' then 'A customer rated your item.' else left(r.body, 140) end,
       jsonb_build_object('product_id', p.id)
  from public.catalogue_product_reviews r
  join public.catalogue_products p on p.id = r.product_id
 where p.owner_id <> r.customer_id
   and not exists (select 1 from public.notifications n
                    where n.user_id = p.owner_id
                      and n.type::text = 'product_review'
                      and n.data->>'product_id' = p.id::text
                      and n.from_user_id = r.customer_id);

insert into public.notifications (user_id, from_user_id, type, title, body, data)
select r.customer_id, p.owner_id, 'review_reply',
       coalesce(nullif(trim(b.business_name), ''), 'The seller') || ' replied to your review',
       left(r.reply, 140),
       jsonb_build_object('product_id', p.id)
  from public.catalogue_product_reviews r
  join public.catalogue_products p on p.id = r.product_id
  left join public.business_profiles b on b.user_id = p.owner_id
 where coalesce(r.reply, '') <> ''
   and not exists (select 1 from public.notifications n
                    where n.user_id = r.customer_id
                      and n.type::text = 'review_reply'
                      and n.data->>'product_id' = p.id::text);

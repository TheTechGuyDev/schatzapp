-- 112 (step 1 of 2): allow the two new notification kinds. The review
-- notification was being refused because "product_review" and
-- "review_reply" were not allowed notification types yet.
do $$
begin
  if exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
              where n.nspname = 'public' and t.typname = 'notification_type') then
    execute 'alter type public.notification_type add value if not exists ''product_review''';
    execute 'alter type public.notification_type add value if not exists ''review_reply''';
  end if;
end $$;

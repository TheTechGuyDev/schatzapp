-- 112 (step 1 of 2): allow the two new notification kinds. The review
-- notification was being refused because "product_review" and
-- "review_reply" were not allowed notification types yet.
do $$
declare r record; def text;
begin
  -- A check rule on notifications.type: add the two kinds to its list.
  for r in
    select c.conname, pg_get_constraintdef(c.oid) as d
      from pg_constraint c
     where c.contype = 'c'
       and c.conrelid = 'public.notifications'::regclass
       and pg_get_constraintdef(c.oid) ilike '%type%'
  loop
    def := r.d;
    if def ilike '%product_review%' then continue; end if;
    if def ilike '%ARRAY[%' then
      def := regexp_replace(def, 'ARRAY\[', 'ARRAY[''product_review''::text, ''review_reply''::text, ');
    elsif def ilike '% IN (%' then
      def := regexp_replace(def, ' IN \(', ' IN (''product_review'', ''review_reply'', ', 'i');
    else
      continue;
    end if;
    execute format('alter table public.notifications drop constraint %I', r.conname);
    execute format('alter table public.notifications add constraint %I %s', r.conname, def);
  end loop;
  -- Or a list type for notifications.type: add the two kinds.
  if exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
              where n.nspname = 'public' and t.typname = 'notification_type') then
    execute 'alter type public.notification_type add value if not exists ''product_review''';
    execute 'alter type public.notification_type add value if not exists ''review_reply''';
  end if;
end $$;

-- 034: Make sure the subscription plans exist and are active, and refresh
-- the API cache so the new tables from 033 are visible straight away.
-- Safe to run more than once.

insert into public.subscription_plans (id, months, price_ngn, active) values
  ('ai_companion', 1, 4000, true),
  ('business',     1, 2000, true),
  ('merchant',    12, 15000, true),
  ('merchant',    24, 30000, true),
  ('merchant',    48, 40000, true)
on conflict (id, months) do update
  set price_ngn = excluded.price_ngn,
      active = true;

grant select on public.subscription_plans to authenticated, service_role;
grant select on public.user_subscriptions to authenticated, service_role;
grant select, insert, update, delete on public.subscription_payments to service_role;
grant select, insert, update, delete on public.user_subscriptions to service_role;
grant select, insert, update, delete on public.ai_companions to authenticated, service_role;
grant select, insert, delete on public.ai_companion_messages to authenticated;
grant select, insert, update, delete on public.ai_companion_messages to service_role;

notify pgrst, 'reload schema';

-- Shows the plans (you should see 5 rows, all active = true).
select id, months, price_ngn, active from public.subscription_plans order by id, months;

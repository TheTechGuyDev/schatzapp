-- 045: SchatzPay table permissions (fix "permission denied for table
-- merchant_members"). This database does not give new tables to signed-in
-- users automatically. Row security still decides WHICH rows each person
-- sees; writes still only happen through the SchatzPay functions.
-- Safe to run more than once.

grant select on public.schatzpay_settings         to anon, authenticated;
grant select on public.merchants                  to authenticated;
grant select on public.merchant_members           to authenticated;
grant select on public.merchant_webhooks          to authenticated;
grant select on public.sp_payments                to authenticated;
grant select on public.sp_approvals               to authenticated;
grant select on public.sp_refunds                 to authenticated;
grant select on public.merchant_blocked_customers to authenticated;
grant select on public.merchant_ledger            to authenticated;
-- API keys: everything except the secret hash.
grant select (id, merchant_id, public_key, secret_last4, created_at, revoked_at)
  on public.merchant_api_keys to authenticated;

-- The server (edge function) can read and write everything.
grant all on public.schatzpay_settings, public.merchants, public.merchant_members,
             public.merchant_api_keys, public.merchant_webhooks, public.sp_payments,
             public.sp_approvals, public.sp_checkout_locks, public.sp_refunds,
             public.merchant_blocked_customers, public.merchant_ledger, public.sp_fee_ledger
  to service_role;

notify pgrst, 'reload schema';

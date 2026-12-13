-- 046: Let the SchatzPay server (edge function) find wallets by SFZ number
-- (fix "SchatzWallet account not found"). Only the server key gets these
-- rights; apps and websites are not affected. Safe to run more than once.

grant execute on function public._sp_user_by_account(text) to service_role;
grant select, update on public.wallets  to service_role;
grant select on public.profiles         to service_role;
grant select, insert on public.wallet_transactions to service_role;
grant select on public.user_subscriptions to service_role;

notify pgrst, 'reload schema';

-- Quick check: should return one user id.
select public._sp_user_by_account('SFZ81390227392') as owner_user_id;

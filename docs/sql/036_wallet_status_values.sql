-- 036: Fix plan payment (error P3: invalid input value for enum
-- wallet_status: "closed").
-- The wallet checks (plan payment, donations, closing an account) look for
-- the statuses 'closed', 'frozen' and 'blocked', but this database's
-- wallet_status list doesn't have them yet, so every check failed.
-- This only ADDS the missing values; no wallet is changed.
-- Safe to run more than once.

alter type public.wallet_status add value if not exists 'closed';
alter type public.wallet_status add value if not exists 'frozen';
alter type public.wallet_status add value if not exists 'blocked';

notify pgrst, 'reload schema';

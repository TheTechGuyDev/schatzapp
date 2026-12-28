-- 093: the exchange-rate cache (fx_rates) was never saved, so plan prices,
-- catalogue checkout and local wallet amounts had no rate. The server
-- functions can now write it.

grant select, insert, update, delete on public.fx_rates to service_role;
revoke all on public.fx_rates from anon, authenticated;

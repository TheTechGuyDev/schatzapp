-- 080: closes the Supabase "Table publicly accessible" warning
-- (rls_disabled_in_public) on the last two tables without row rules.
-- Safe to run more than once.

-- account_number_sequences: used only inside database functions to make
-- new account numbers. Nobody may read or change it from the app.
alter table public.account_number_sequences enable row level security;
revoke all on table public.account_number_sequences from anon, authenticated;

-- country_dialing: country names and dial codes (public reference data).
-- Signed-in users and visitors may read it; nobody may change it from the app.
alter table public.country_dialing enable row level security;
revoke insert, update, delete, truncate on table public.country_dialing from anon, authenticated;
grant select on table public.country_dialing to anon, authenticated;
drop policy if exists country_dialing_read on public.country_dialing;
create policy country_dialing_read on public.country_dialing
  for select to anon, authenticated using (true);

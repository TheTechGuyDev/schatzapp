-- 070: Exchange rate cache for the fx-rate function.
-- The old rate feed hit its monthly limit ("quota-reached"), so every
-- NGN/local amount showed 0. fx-rate now fetches at most once an hour and
-- keeps the rates here. Only the function (service_role) uses this table.
create table if not exists public.fx_rates (
  base       text primary key,
  rates      jsonb not null,
  fetched_at timestamptz not null default now()
);
alter table public.fx_rates enable row level security;
-- No policies: apps read rates through the fx-rate function only.

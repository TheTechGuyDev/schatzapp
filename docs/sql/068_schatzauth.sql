-- 068: SchatzAuth, verification codes delivered inside SchatzApp.
-- A business buys a monthly plan (paid from its Merchant Wallet in Schatz),
-- then sends codes to SchatzApp users through the API. Each code delivered
-- uses 1 credit: monthly credits first (they expire at month end), then
-- extra credits (they never expire). Failed sends are not recorded or charged.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 0. Allow the new kinds on existing checks (merchant ledger, notifications).
------------------------------------------------------------------------
do $$
declare r record; def text;
begin
  for r in
    select c.conname, c.conrelid::regclass::text as tbl, pg_get_constraintdef(c.oid) as d
      from pg_constraint c
     where c.contype = 'c'
       and ((c.conrelid = 'public.merchant_ledger'::regclass and pg_get_constraintdef(c.oid) ilike '%kind%')
         or (c.conrelid = 'public.notifications'::regclass and pg_get_constraintdef(c.oid) ilike '%type%'))
  loop
    def := r.d;
    if def ilike '%schatzauth%' then continue; end if;
    if def ilike '%ARRAY[%' then
      def := regexp_replace(def, 'ARRAY\[', 'ARRAY[''schatzauth''::text, ');
    elsif def ilike '% IN (%' then
      def := regexp_replace(def, ' IN \(', ' IN (''schatzauth'', ', 'i');
    else
      continue;
    end if;
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
    execute format('alter table %s add constraint %I %s', r.tbl, r.conname, def);
  end loop;
  if exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
              where n.nspname = 'public' and t.typname = 'notification_type') then
    execute 'alter type public.notification_type add value if not exists ''schatzauth''';
  end if;
end $$;

------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------
-- Plans (SchatzPay Admin can edit; prices in NGN, paid in Schatz at the rate
-- of the day).
create table if not exists public.sa_plans (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 1 and 40),
  price_ngn  numeric not null check (price_ngn > 0),
  credits    int not null check (credits > 0),
  active     boolean not null default true,
  sort       int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
insert into public.sa_plans (name, price_ngn, credits, sort)
select * from (values ('Starter', 5000, 500, 1), ('Business', 15000, 2000, 2), ('Pro', 50000, 8000, 3)) v
 where not exists (select 1 from public.sa_plans);

create table if not exists public.sa_settings (
  id             int primary key default 1 check (id = 1),
  extra_price_ngn numeric not null default 2000,
  extra_credits  int not null default 250,
  extra_min_left int not null default 20,   -- buy extra only below this
  sfz_per_ngn    numeric,                    -- last rate seen (auto-renew uses it)
  rate_at        timestamptz,
  updated_at     timestamptz not null default now()
);
insert into public.sa_settings (id) values (1) on conflict do nothing;

-- One row per business.
create table if not exists public.sa_accounts (
  merchant_id     uuid primary key references public.merchants(id) on delete cascade,
  plan_id         uuid references public.sa_plans(id) on delete set null,
  plan_name       text,
  period          date,                -- month the monthly credits belong to
  monthly_credits int not null default 0,
  monthly_used    int not null default 0,
  extra_credits   int not null default 0,   -- never expire
  auto_renew      boolean not null default false,
  renew_note      text,
  updated_at      timestamptz not null default now()
);

-- Per month: bought / used, for Monthly Records.
create table if not exists public.sa_months (
  merchant_id   uuid not null references public.merchants(id) on delete cascade,
  period        date not null,
  plan_credits  int not null default 0,
  extra_bought  int not null default 0,
  monthly_used  int not null default 0,
  extra_used    int not null default 0,
  primary key (merchant_id, period)
);

create table if not exists public.sa_purchases (
  id          uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  kind        text not null check (kind in ('plan', 'renewal', 'extra')),
  plan_id     uuid,
  name        text,
  credits     int not null,
  price_ngn   numeric not null,
  amount_sfz  numeric not null,
  bought_by   uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists sa_purchases_m on public.sa_purchases (merchant_id, created_at desc);

-- Codes delivered (only successful sends are stored).
create table if not exists public.sa_codes (
  id           uuid primary key default gen_random_uuid(),
  merchant_id  uuid not null references public.merchants(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  recipient    text not null,       -- masked phone
  code_hash    text not null,
  source       text not null check (source in ('monthly', 'extra')),
  period       date not null,
  tries        int not null default 0,
  expires_at   timestamptz not null,
  verified_at  timestamptz,
  created_at   timestamptz not null default now()
);
create index if not exists sa_codes_m on public.sa_codes (merchant_id, period, created_at desc);

alter table public.sa_plans enable row level security;
alter table public.sa_settings enable row level security;
alter table public.sa_accounts enable row level security;
alter table public.sa_months enable row level security;
alter table public.sa_purchases enable row level security;
alter table public.sa_codes enable row level security;
revoke all on public.sa_plans, public.sa_settings, public.sa_accounts, public.sa_months,
              public.sa_purchases, public.sa_codes from anon, authenticated;

------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------
create or replace function public._sa_mask(p text)
returns text language sql immutable as $$
  select case when length(d) <= 4 then '••••'
              else '+' || left(d, 3) || ' ••• ••• ' || right(d, 4) end
    from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') as d) x;
$$;

-- Moves Schatz out of the Merchant Wallet and records it.
create or replace function public._sa_charge(p_merchant uuid, p_sfz numeric, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare bal numeric;
begin
  select balance_sfz into bal from public.merchants where id = p_merchant for update;
  if bal is null then raise exception 'Business not found'; end if;
  if bal < p_sfz then raise exception 'Not enough Schatz in your Merchant Wallet'; end if;
  update public.merchants set balance_sfz = balance_sfz - p_sfz, updated_at = now() where id = p_merchant;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, note)
  values (p_merchant, 'schatzauth', -p_sfz, bal - p_sfz, p_note);
end $$;

-- New month: monthly credits expire; auto-renew buys the same plan again.
create or replace function public._sa_roll(p_merchant uuid)
returns public.sa_accounts language plpgsql security definer set search_path = public as $$
declare
  a public.sa_accounts;
  pl public.sa_plans;
  st public.sa_settings;
  cur date := date_trunc('month', now())::date;
  sfz numeric;
begin
  select * into a from public.sa_accounts where merchant_id = p_merchant for update;
  if not found or a.period is null or a.period >= cur then return a; end if;
  -- Last month's monthly credits are gone.
  update public.sa_accounts
     set monthly_credits = 0, monthly_used = 0, period = null, updated_at = now()
   where merchant_id = p_merchant returning * into a;
  if a.auto_renew and a.plan_id is not null then
    select * into pl from public.sa_plans where id = a.plan_id and active;
    select * into st from public.sa_settings where id = 1;
    if pl.id is null then
      update public.sa_accounts set renew_note = 'Auto-renew stopped: the plan is no longer offered.'
       where merchant_id = p_merchant returning * into a;
    elsif st.sfz_per_ngn is null then
      update public.sa_accounts set renew_note = 'Auto-renew could not run. Please buy your plan.'
       where merchant_id = p_merchant returning * into a;
    else
      sfz := round(pl.price_ngn * st.sfz_per_ngn, 2);
      begin
        perform public._sa_charge(p_merchant, sfz, 'SchatzAuth ' || pl.name || ' (auto-renew)');
        update public.sa_accounts
           set period = cur, monthly_credits = pl.credits, monthly_used = 0,
               plan_name = pl.name, renew_note = null, updated_at = now()
         where merchant_id = p_merchant returning * into a;
        insert into public.sa_purchases (merchant_id, kind, plan_id, name, credits, price_ngn, amount_sfz)
        values (p_merchant, 'renewal', pl.id, pl.name, pl.credits, pl.price_ngn, sfz);
        insert into public.sa_months (merchant_id, period, plan_credits) values (p_merchant, cur, pl.credits)
          on conflict (merchant_id, period) do update set plan_credits = sa_months.plan_credits + excluded.plan_credits;
      exception when others then
        update public.sa_accounts
           set renew_note = 'Auto-renew failed: not enough Schatz in your Merchant Wallet.'
         where merchant_id = p_merchant returning * into a;
      end;
    end if;
  end if;
  return a;
end $$;

create or replace function public.sa_renew_all()
returns void language plpgsql security definer set search_path = public as $$
declare m uuid;
begin
  for m in select merchant_id from public.sa_accounts
            where period is not null and period < date_trunc('month', now())::date loop
    perform public._sa_roll(m);
  end loop;
end $$;

revoke all on function public._sa_mask(text) from public, anon, authenticated;
revoke all on function public._sa_charge(uuid, numeric, text) from public, anon, authenticated;
revoke all on function public._sa_roll(uuid) from public, anon, authenticated;
revoke all on function public.sa_renew_all() from public, anon, authenticated;

------------------------------------------------------------------------
-- 3. Merchant dashboard (signed-in team members)
------------------------------------------------------------------------
create or replace function public.sa_dashboard(p_merchant uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sa_accounts; st public.sa_settings; cur date := date_trunc('month', now())::date;
  mo public.sa_months;
begin
  if not public.sp_is_member(p_merchant, array['developer']) then raise exception 'Not allowed'; end if;
  a := public._sa_roll(p_merchant);
  select * into st from public.sa_settings where id = 1;
  select * into mo from public.sa_months where merchant_id = p_merchant and period = cur;
  return jsonb_build_object(
    'active', coalesce(a.period = cur, false),
    'plan_id', a.plan_id, 'plan_name', a.plan_name,
    'monthly_credits', coalesce(a.monthly_credits, 0),
    'monthly_used', coalesce(a.monthly_used, 0),
    'monthly_left', greatest(coalesce(a.monthly_credits, 0) - coalesce(a.monthly_used, 0), 0),
    'extra_left', coalesce(a.extra_credits, 0),
    'auto_renew', coalesce(a.auto_renew, false),
    'renew_note', a.renew_note,
    'expires_at', (cur + interval '1 month')::date,
    'sent_this_month', coalesce(mo.monthly_used, 0) + coalesce(mo.extra_used, 0),
    'verified_this_month', (select count(*) from public.sa_codes
                             where merchant_id = p_merchant and period = cur and verified_at is not null),
    'can_manage', public._sp_is_boss(p_merchant),
    'extra', jsonb_build_object('price_ngn', st.extra_price_ngn, 'credits', st.extra_credits,
                                'min_left', st.extra_min_left),
    'plans', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name,
                         'price_ngn', price_ngn, 'credits', credits) order by sort, price_ngn)
                         from public.sa_plans where active), '[]'::jsonb));
end $$;

create or replace function public.sa_set_auto_renew(p_merchant uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public._sp_is_boss(p_merchant) then raise exception 'Only the owner or a Director can change this'; end if;
  insert into public.sa_accounts (merchant_id, auto_renew) values (p_merchant, coalesce(p_on, false))
    on conflict (merchant_id) do update set auto_renew = coalesce(p_on, false), renew_note = null, updated_at = now();
end $$;

-- Monthly Records: one row per month, plus the codes of a chosen month.
create or replace function public.sa_records(p_merchant uuid, p_period date default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare per date := date_trunc('month', coalesce(p_period, now()))::date;
begin
  if not public.sp_is_member(p_merchant, array['developer']) then raise exception 'Not allowed'; end if;
  perform public._sa_roll(p_merchant);
  return jsonb_build_object(
    'months', coalesce((select jsonb_agg(jsonb_build_object(
        'period', period,
        'bought', plan_credits + extra_bought,
        'used', monthly_used + extra_used,
        'unused', greatest(plan_credits + extra_bought - monthly_used - extra_used, 0))
        order by period desc)
        from public.sa_months where merchant_id = p_merchant), '[]'::jsonb),
    'period', per,
    'codes', coalesce((select jsonb_agg(jsonb_build_object(
        'recipient', recipient, 'sent_at', created_at,
        'verified', verified_at is not null, 'verified_at', verified_at,
        'expired', verified_at is null and expires_at < now(),
        'credits', 1) order by created_at desc)
        from (select * from public.sa_codes where merchant_id = p_merchant and period = per
               order by created_at desc limit 1000) c), '[]'::jsonb));
end $$;

revoke all on function public.sa_dashboard(uuid) from public, anon;
revoke all on function public.sa_set_auto_renew(uuid, boolean) from public, anon;
revoke all on function public.sa_records(uuid, date) from public, anon;
grant execute on function public.sa_dashboard(uuid) to authenticated;
grant execute on function public.sa_set_auto_renew(uuid, boolean) to authenticated;
grant execute on function public.sa_records(uuid, date) to authenticated;

------------------------------------------------------------------------
-- 4. Buying (called by the schatzpay edge function, which works out the
--    Schatz price at today's rate).
------------------------------------------------------------------------
create or replace function public.sa_buy(p_user uuid, p_merchant uuid, p_kind text,
                                         p_plan uuid, p_sfz_per_ngn numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  a public.sa_accounts;
  pl public.sa_plans;
  st public.sa_settings;
  cur date := date_trunc('month', now())::date;
  sfz numeric;
begin
  if not exists (select 1 from public.merchant_members
                  where merchant_id = p_merchant and user_id = p_user
                    and roles && array['owner', 'director']::text[]) then
    raise exception 'Only the owner or a Director can buy SchatzAuth credits';
  end if;
  if p_sfz_per_ngn is null or p_sfz_per_ngn <= 0 then raise exception 'Exchange rate unavailable. Try again.'; end if;
  update public.sa_settings set sfz_per_ngn = p_sfz_per_ngn, rate_at = now() where id = 1;
  select * into st from public.sa_settings where id = 1;
  insert into public.sa_accounts (merchant_id) values (p_merchant) on conflict do nothing;
  a := public._sa_roll(p_merchant);

  if p_kind = 'plan' then
    select * into pl from public.sa_plans where id = p_plan and active;
    if pl.id is null then raise exception 'Choose a plan'; end if;
    if a.period = cur and a.monthly_credits - a.monthly_used > 0 then
      raise exception 'You already have an active plan this month. You can buy extra credits instead.';
    end if;
    sfz := round(pl.price_ngn * p_sfz_per_ngn, 2);
    perform public._sa_charge(p_merchant, sfz, 'SchatzAuth ' || pl.name || ' plan');
    update public.sa_accounts
       set plan_id = pl.id, plan_name = pl.name, period = cur,
           monthly_credits = pl.credits, monthly_used = 0, renew_note = null, updated_at = now()
     where merchant_id = p_merchant;
    insert into public.sa_purchases (merchant_id, kind, plan_id, name, credits, price_ngn, amount_sfz, bought_by)
    values (p_merchant, 'plan', pl.id, pl.name, pl.credits, pl.price_ngn, sfz, p_user);
    insert into public.sa_months (merchant_id, period, plan_credits) values (p_merchant, cur, pl.credits)
      on conflict (merchant_id, period) do update set plan_credits = sa_months.plan_credits + excluded.plan_credits;
    return jsonb_build_object('success', true, 'amount_sfz', sfz, 'credits', pl.credits);

  elsif p_kind = 'extra' then
    if a.period is distinct from cur then
      raise exception 'Extra credits need an active monthly plan';
    end if;
    if a.extra_credits >= st.extra_min_left then
      raise exception 'You can buy extra credits when you have fewer than % left', st.extra_min_left;
    end if;
    sfz := round(st.extra_price_ngn * p_sfz_per_ngn, 2);
    perform public._sa_charge(p_merchant, sfz, 'SchatzAuth extra credits');
    update public.sa_accounts set extra_credits = extra_credits + st.extra_credits, updated_at = now()
     where merchant_id = p_merchant;
    insert into public.sa_purchases (merchant_id, kind, name, credits, price_ngn, amount_sfz, bought_by)
    values (p_merchant, 'extra', 'Extra credits', st.extra_credits, st.extra_price_ngn, sfz, p_user);
    insert into public.sa_months (merchant_id, period, extra_bought) values (p_merchant, cur, st.extra_credits)
      on conflict (merchant_id, period) do update set extra_bought = sa_months.extra_bought + excluded.extra_bought;
    return jsonb_build_object('success', true, 'amount_sfz', sfz, 'credits', st.extra_credits);
  end if;
  raise exception 'Bad request';
end $$;
revoke all on function public.sa_buy(uuid, uuid, text, uuid, numeric) from public, anon, authenticated;
grant execute on function public.sa_buy(uuid, uuid, text, uuid, numeric) to service_role;

------------------------------------------------------------------------
-- 5. API: send and verify (edge function with the business secret key).
------------------------------------------------------------------------
create or replace function public.sa_send(p_merchant uuid, p_phone text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  a public.sa_accounts;
  cur date := date_trunc('month', now())::date;
  digits text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
  target uuid;
  code text;
  src text;
  biz text;
  rid uuid;
begin
  if length(digits) < 8 then raise exception 'Enter a valid phone number with country code'; end if;
  select id into target from public.profiles
   where regexp_replace(coalesce(phone_number, ''), '\D', '', 'g') = digits limit 1;
  if target is null then raise exception 'This phone number is not on SchatzApp'; end if;
  -- One live code per person per business every 30 seconds.
  if exists (select 1 from public.sa_codes where merchant_id = p_merchant and user_id = target
              and created_at > now() - interval '30 seconds') then
    raise exception 'Please wait 30 seconds before sending another code';
  end if;

  a := public._sa_roll(p_merchant);
  if a.merchant_id is null then raise exception 'No SchatzAuth plan. Buy a plan in your dashboard.'; end if;
  if a.period = cur and a.monthly_credits - a.monthly_used > 0 then
    src := 'monthly';
    update public.sa_accounts set monthly_used = monthly_used + 1, updated_at = now() where merchant_id = p_merchant;
  elsif a.period = cur and a.extra_credits > 0 then
    src := 'extra';
    update public.sa_accounts set extra_credits = extra_credits - 1, updated_at = now() where merchant_id = p_merchant;
  else
    raise exception 'No SchatzAuth credits left';
  end if;

  code := lpad((abs(('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  insert into public.sa_codes (merchant_id, user_id, recipient, code_hash, source, period, expires_at)
  values (p_merchant, target, public._sa_mask(digits), '', src, cur, now() + interval '10 minutes')
  returning id into rid;
  update public.sa_codes set code_hash = encode(digest(rid::text || ':' || code, 'sha256'), 'hex') where id = rid;
  insert into public.sa_months (merchant_id, period, monthly_used, extra_used)
  values (p_merchant, cur, (src = 'monthly')::int, (src = 'extra')::int)
    on conflict (merchant_id, period) do update
      set monthly_used = sa_months.monthly_used + (src = 'monthly')::int,
          extra_used = sa_months.extra_used + (src = 'extra')::int;

  select coalesce(nullif(business_name, ''), 'A business') into biz from public.merchants where id = p_merchant;
  insert into public.notifications (user_id, type, title, body)
  values (target, 'schatzauth', 'SchatzAuth code',
          code || ' is your ' || biz || ' verification code. It expires in 10 minutes. Never share it with anyone.');

  return jsonb_build_object('success', true, 'request_id', rid,
    'recipient', public._sa_mask(digits), 'expires_in', 600);
end $$;

create or replace function public.sa_verify(p_merchant uuid, p_request uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.sa_codes;
begin
  select * into c from public.sa_codes where id = p_request and merchant_id = p_merchant for update;
  if not found then raise exception 'Code request not found'; end if;
  if c.verified_at is not null then return jsonb_build_object('success', true, 'verified', true, 'already', true); end if;
  if c.expires_at < now() then raise exception 'This code has expired'; end if;
  if c.tries >= 5 then raise exception 'Too many wrong tries. Send a new code.'; end if;
  if encode(digest(c.id::text || ':' || btrim(coalesce(p_code, '')), 'sha256'), 'hex') <> c.code_hash then
    update public.sa_codes set tries = tries + 1 where id = c.id;
    return jsonb_build_object('success', false, 'verified', false, 'tries_left', 4 - c.tries);
  end if;
  update public.sa_codes set verified_at = now() where id = c.id;
  return jsonb_build_object('success', true, 'verified', true);
end $$;

revoke all on function public.sa_send(uuid, text) from public, anon, authenticated;
revoke all on function public.sa_verify(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.sa_send(uuid, text) to service_role;
grant execute on function public.sa_verify(uuid, uuid, text) to service_role;

------------------------------------------------------------------------
-- 6. SchatzPay Admin: edit plans and the extra-credit pack (Finance).
------------------------------------------------------------------------
create or replace function public.sa_admin_get()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['finance']) then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'plans', coalesce((select jsonb_agg(to_jsonb(p) order by sort, price_ngn) from public.sa_plans p), '[]'::jsonb),
    'settings', (select to_jsonb(s) from public.sa_settings s where id = 1),
    'businesses', (select count(*) from public.sa_accounts
                    where period = date_trunc('month', now())::date),
    'codes_this_month', (select count(*) from public.sa_codes
                          where period = date_trunc('month', now())::date));
end $$;

create or replace function public.sa_admin_plan_save(p_id uuid, p_name text, p_price_ngn numeric,
                                                     p_credits int, p_active boolean, p_sort int)
returns uuid language plpgsql security definer set search_path = public as $$
declare rid uuid;
begin
  if not public.sp_admin_has(array['finance']) then raise exception 'Not allowed'; end if;
  if btrim(coalesce(p_name, '')) = '' then raise exception 'Enter a plan name'; end if;
  if coalesce(p_price_ngn, 0) <= 0 then raise exception 'Enter a price'; end if;
  if coalesce(p_credits, 0) <= 0 then raise exception 'Enter the number of credits'; end if;
  if p_id is null then
    insert into public.sa_plans (name, price_ngn, credits, active, sort)
    values (btrim(p_name), p_price_ngn, p_credits, coalesce(p_active, true), coalesce(p_sort, 0))
    returning id into rid;
  else
    update public.sa_plans set name = btrim(p_name), price_ngn = p_price_ngn, credits = p_credits,
           active = coalesce(p_active, true), sort = coalesce(p_sort, sort), updated_at = now()
     where id = p_id returning id into rid;
    if rid is null then raise exception 'Plan not found'; end if;
  end if;
  return rid;
end $$;

create or replace function public.sa_admin_extra_save(p_price_ngn numeric, p_credits int, p_min_left int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['finance']) then raise exception 'Not allowed'; end if;
  if coalesce(p_price_ngn, 0) <= 0 or coalesce(p_credits, 0) <= 0 or coalesce(p_min_left, -1) < 0 then
    raise exception 'Enter a price, credits and minimum';
  end if;
  update public.sa_settings set extra_price_ngn = p_price_ngn, extra_credits = p_credits,
         extra_min_left = p_min_left, updated_at = now() where id = 1;
end $$;

revoke all on function public.sa_admin_get() from public, anon;
revoke all on function public.sa_admin_plan_save(uuid, text, numeric, int, boolean, int) from public, anon;
revoke all on function public.sa_admin_extra_save(numeric, int, int) from public, anon;
grant execute on function public.sa_admin_get() to authenticated;
grant execute on function public.sa_admin_plan_save(uuid, text, numeric, int, boolean, int) to authenticated;
grant execute on function public.sa_admin_extra_save(numeric, int, int) to authenticated;

------------------------------------------------------------------------
-- 7. Auto-renew at 00:05 on the 1st of each month (when pg_cron is on;
--    it also runs whenever the business opens SchatzAuth or sends a code).
------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'schatzauth-renew';
    perform cron.schedule('schatzauth-renew', '5 0 1 * *', 'select public.sa_renew_all()');
  end if;
exception when others then
  raise notice 'pg_cron not scheduled: %', sqlerrm;
end $$;

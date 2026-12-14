-- 057 SchatzPay: Manager role, withdrawals with approval, audit log
-- * Roles: owner, director (max 5), manager, refunds, blocking, support.
--   Owner, Directors and Managers can do everything in the dashboard.
--   Only the owner and Directors can see the balance (Managers see •••).
-- * Staff do not need the Merchant plan (only the owner does).
-- * Merchant Wallet in SchatzApp: owner and Directors only.
--   The owner can move money out directly. A Director requests a
--   withdrawal; the owner or another Director approves it with their PIN.
-- * Audit log (owner, Directors, Managers): members added / removed /
--   changed, withdrawals requested / approved / declined, owner payouts,
--   and members away from the dashboard for more than 20 minutes.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. ROLES
------------------------------------------------------------------------
alter table public.merchant_members drop constraint if exists merchant_members_role_check;
alter table public.merchant_members add constraint merchant_members_role_check
  check (role in ('owner', 'director', 'manager', 'refunds', 'blocking', 'support'));
alter table public.merchant_members drop constraint if exists merchant_members_roles_check;
alter table public.merchant_members add constraint merchant_members_roles_check
  check (cardinality(roles) >= 1
         and roles <@ array['owner', 'director', 'manager', 'refunds', 'blocking', 'support']::text[]);

create or replace function public._sp_member_role_sync()
returns trigger language plpgsql as $$
begin
  if new.roles is null or cardinality(new.roles) = 0 then
    new.roles := array[new.role];
  end if;
  new.role := case
    when 'owner' = any(new.roles) then 'owner'
    when 'director' = any(new.roles) then 'director'
    when 'manager' = any(new.roles) then 'manager'
    else new.roles[1] end;
  return new;
end $$;

-- Owner, Directors and Managers pass every dashboard role check.
create or replace function public.sp_is_member(p_merchant uuid, p_roles text[] default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.merchant_members m
     where m.merchant_id = p_merchant and m.user_id = auth.uid()
       and (p_roles is null
            or m.roles && p_roles
            or m.roles && array['owner', 'director', 'manager']::text[]));
$$;
grant execute on function public.sp_is_member(uuid, text[]) to authenticated;

-- Owner or Director (money and balance).
create or replace function public._sp_is_boss(p_merchant uuid, p_user uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.merchant_members m
     where m.merchant_id = p_merchant and m.user_id = coalesce(p_user, auth.uid())
       and m.roles && array['owner', 'director']::text[]);
$$;
revoke all on function public._sp_is_boss(uuid, uuid) from public, anon;
grant execute on function public._sp_is_boss(uuid, uuid) to authenticated;

------------------------------------------------------------------------
-- 2. AUDIT LOG
------------------------------------------------------------------------
create table if not exists public.merchant_audit (
  id          uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  actor_id    uuid,
  actor_name  text,
  action      text not null,
  details     jsonb not null default '{}',
  at          timestamptz not null default now()
);
create index if not exists merchant_audit_idx on public.merchant_audit (merchant_id, at desc);
alter table public.merchant_audit enable row level security;
drop policy if exists merchant_audit_read on public.merchant_audit;
create policy merchant_audit_read on public.merchant_audit
  for select to authenticated using (
    exists (select 1 from public.merchant_members m
             where m.merchant_id = merchant_audit.merchant_id and m.user_id = auth.uid()
               and m.roles && array['owner', 'director', 'manager']::text[]));
grant select on public.merchant_audit to authenticated;
grant all on public.merchant_audit to service_role;

create or replace function public._sp_audit(p_merchant uuid, p_action text, p_details jsonb,
                                             p_actor uuid default null, p_at timestamptz default null)
returns void language plpgsql security definer set search_path = public as $$
declare a uuid := coalesce(p_actor, auth.uid());
begin
  insert into public.merchant_audit (merchant_id, actor_id, actor_name, action, details, at)
  values (p_merchant, a,
          case when a is null then 'System'
               else coalesce((select coalesce(full_name, username) from public.profiles where id = a), 'Member') end,
          p_action, coalesce(p_details, '{}'), coalesce(p_at, now()));
end $$;
revoke all on function public._sp_audit(uuid, text, jsonb, uuid, timestamptz) from public, anon, authenticated;

-- Presence: the dashboard sends a heartbeat every minute while it is open
-- and visible. 20+ minutes without one = "Out" (logged at the last seen time).
create table if not exists public.merchant_presence (
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  last_seen   timestamptz not null default now(),
  out_logged  boolean not null default false,
  primary key (merchant_id, user_id)
);
alter table public.merchant_presence enable row level security;
grant all on public.merchant_presence to service_role;

create or replace function public.sp_audit_sweep(p_merchant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select * from public.merchant_presence
            where merchant_id = p_merchant and not out_logged
              and last_seen < now() - interval '20 minutes' loop
    perform public._sp_audit(r.merchant_id, 'out',
      jsonb_build_object('left_at', r.last_seen), r.user_id, r.last_seen);
    update public.merchant_presence set out_logged = true
     where merchant_id = r.merchant_id and user_id = r.user_id;
  end loop;
end $$;
revoke all on function public.sp_audit_sweep(uuid) from public, anon;
grant execute on function public.sp_audit_sweep(uuid) to authenticated;

create or replace function public.sp_dashboard_heartbeat(p_merchant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); p public.merchant_presence;
begin
  if not public.sp_is_member(p_merchant) then return; end if;
  perform public.sp_audit_sweep(p_merchant);
  select * into p from public.merchant_presence where merchant_id = p_merchant and user_id = me;
  if found and p.out_logged then
    perform public._sp_audit(p_merchant, 'back',
      jsonb_build_object('away_since', p.last_seen), me);
  end if;
  insert into public.merchant_presence (merchant_id, user_id, last_seen, out_logged)
  values (p_merchant, me, now(), false)
  on conflict (merchant_id, user_id) do update set last_seen = now(), out_logged = false;
end $$;
revoke all on function public.sp_dashboard_heartbeat(uuid) from public, anon;
grant execute on function public.sp_dashboard_heartbeat(uuid) to authenticated;

create or replace function public.sp_audit_list(p_merchant uuid, p_limit int default 300)
returns setof public.merchant_audit language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.merchant_members m
                  where m.merchant_id = p_merchant and m.user_id = auth.uid()
                    and m.roles && array['owner', 'director', 'manager']::text[]) then
    raise exception 'Only the owner, Directors and Managers can see the audit log';
  end if;
  perform public.sp_audit_sweep(p_merchant);
  return query select * from public.merchant_audit where merchant_id = p_merchant
                order by at desc limit least(greatest(coalesce(p_limit, 300), 1), 2000);
end $$;
revoke all on function public.sp_audit_list(uuid, int) from public, anon;
grant execute on function public.sp_audit_list(uuid, int) to authenticated;

------------------------------------------------------------------------
-- 3. TEAM (max 5 Directors, Manager, no plan for staff, audited)
------------------------------------------------------------------------
create or replace function public.sp_set_member_roles(p_merchant uuid, p_account text, p_roles text[])
returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid; m public.merchants; nm text; r text[]; old text[]; dirs int;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner, a Director or a Manager can manage the team';
  end if;
  r := array(select distinct x from unnest(coalesce(p_roles, '{}')) x
              where x in ('director', 'manager', 'refunds', 'blocking', 'support'));
  if cardinality(r) = 0 then raise exception 'Choose at least one role'; end if;
  if 'director' = any(r) then r := array['director'];
  elsif 'manager' = any(r) then r := array['manager'];
  end if;

  select * into m from public.merchants where id = p_merchant;
  uid := public._sp_user_by_account(p_account);
  if uid is null then raise exception 'No SchatzApp account with that SFZ number'; end if;
  if uid = m.owner_id then raise exception 'That is the owner account'; end if;

  if 'director' = any(r) then
    select count(*) into dirs from public.merchant_members
     where merchant_id = p_merchant and 'director' = any(roles) and user_id <> uid;
    if dirs >= 5 then raise exception 'A business can have at most 5 Directors'; end if;
  end if;

  if 'support' = any(r) then
    if not exists (select 1 from public.wallets
                    where user_id = uid and lower(coalesce(kyc_status::text, '')) in ('verified', 'approved')) then
      raise exception 'Customer support agents must verify their SchatzWallet first';
    end if;
  end if;

  select roles into old from public.merchant_members where merchant_id = p_merchant and user_id = uid;
  insert into public.merchant_members (merchant_id, user_id, role, roles, added_by)
  values (p_merchant, uid, r[1], r, auth.uid())
  on conflict (merchant_id, user_id) do update set roles = excluded.roles;
  select coalesce(full_name, username, 'SchatzApp user') into nm from public.profiles where id = uid;

  perform public._sp_audit(p_merchant,
    case when old is null then 'member_added' else 'roles_changed' end,
    jsonb_build_object('member', nm, 'member_id', uid, 'roles', r, 'old_roles', old));
  return jsonb_build_object('user_id', uid, 'name', nm, 'roles', r);
end; $$;
revoke all on function public.sp_set_member_roles(uuid, text, text[]) from public, anon;
grant execute on function public.sp_set_member_roles(uuid, text, text[]) to authenticated;

create or replace function public.sp_remove_member(p_merchant uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare nm text; old text[];
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner, a Director or a Manager can manage the team';
  end if;
  select roles into old from public.merchant_members
   where merchant_id = p_merchant and user_id = p_user and not ('owner' = any(roles));
  if old is null then return; end if;
  delete from public.merchant_members
   where merchant_id = p_merchant and user_id = p_user and not ('owner' = any(roles));
  delete from public.merchant_presence where merchant_id = p_merchant and user_id = p_user;
  select coalesce(full_name, username, 'SchatzApp user') into nm from public.profiles where id = p_user;
  perform public._sp_audit(p_merchant, 'member_removed',
    jsonb_build_object('member', nm, 'member_id', p_user, 'roles', old));
end; $$;
revoke all on function public.sp_remove_member(uuid, uuid) from public, anon;
grant execute on function public.sp_remove_member(uuid, uuid) to authenticated;

------------------------------------------------------------------------
-- 4. BALANCE: only the owner and Directors can read it
------------------------------------------------------------------------
-- Members read merchants through these functions; the balance column itself
-- is no longer readable from the app (column privileges below).
create or replace function public.sp_my_merchant_rows()
returns setof jsonb language sql stable security definer set search_path = public as $$
  select case when mm.roles && array['owner', 'director']::text[]
              then to_jsonb(m)
              else to_jsonb(m) - 'balance_sfz' end
         || jsonb_build_object('my_roles', mm.roles)
    from public.merchant_members mm
    join public.merchants m on m.id = mm.merchant_id
   where mm.user_id = auth.uid();
$$;
revoke all on function public.sp_my_merchant_rows() from public, anon;
grant execute on function public.sp_my_merchant_rows() to authenticated;

-- Admins: one merchant with everything.
create or replace function public.sp_admin_merchant(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
  return (select to_jsonb(m) from public.merchants m where m.id = p_id);
end $$;
revoke all on function public.sp_admin_merchant(uuid) from public, anon;
grant execute on function public.sp_admin_merchant(uuid) to authenticated;

do $$
declare cols text;
begin
  select string_agg(quote_ident(column_name), ', ') into cols
    from information_schema.columns
   where table_schema = 'public' and table_name = 'merchants' and column_name <> 'balance_sfz';
  execute 'revoke select on public.merchants from authenticated, anon';
  execute 'grant select (' || cols || ') on public.merchants to authenticated';
end $$;
grant all on public.merchants to service_role;

-- The ledger shows running balances: owner and Directors only.
drop policy if exists merchant_ledger_team_read on public.merchant_ledger;
create policy merchant_ledger_team_read on public.merchant_ledger
  for select to authenticated using (public._sp_is_boss(merchant_id));

------------------------------------------------------------------------
-- 5. MERCHANT WALLET IN SCHATZAPP + WITHDRAWALS
------------------------------------------------------------------------
-- Businesses whose Merchant Wallet I can open (owner or Director).
create or replace function public.sp_my_wallet_merchants()
returns setof jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(m) || jsonb_build_object('my_roles', mm.roles,
                                           'is_owner', m.owner_id = auth.uid())
    from public.merchant_members mm
    join public.merchants m on m.id = mm.merchant_id
   where mm.user_id = auth.uid() and mm.roles && array['owner', 'director']::text[]
   order by (m.owner_id = auth.uid()) desc, m.business_name;
$$;
revoke all on function public.sp_my_wallet_merchants() from public, anon;
grant execute on function public.sp_my_wallet_merchants() to authenticated;

create table if not exists public.merchant_withdrawals (
  id           uuid primary key default gen_random_uuid(),
  merchant_id  uuid not null references public.merchants(id) on delete cascade,
  requested_by uuid not null references auth.users(id) on delete cascade,
  amount_sfz   numeric not null check (amount_sfz > 0),
  note         text,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'declined', 'cancelled')),
  decided_by   uuid references auth.users(id) on delete set null,
  decided_at   timestamptz,
  reference    text,
  created_at   timestamptz not null default now()
);
create index if not exists merchant_withdrawals_idx on public.merchant_withdrawals (merchant_id, created_at desc);
alter table public.merchant_withdrawals enable row level security;
drop policy if exists merchant_withdrawals_read on public.merchant_withdrawals;
create policy merchant_withdrawals_read on public.merchant_withdrawals
  for select to authenticated using (public._sp_is_boss(merchant_id));
grant select on public.merchant_withdrawals to authenticated;
grant all on public.merchant_withdrawals to service_role;

-- Pays the merchant's money into a person's SchatzWallet (internal).
create or replace function public._sp_payout(p_merchant uuid, p_user uuid, p_amount_sfz numeric, p_note text)
returns text language plpgsql security definer set search_path = public as $$
declare m public.merchants; w public.wallets; ref text;
begin
  select * into m from public.merchants where id = p_merchant for update;
  if m.balance_sfz < p_amount_sfz then raise exception 'Not enough in the Merchant Wallet'; end if;
  select * into w from public.wallets where user_id = p_user for update;
  if not found then raise exception 'Wallet not found'; end if;
  ref := 'SPO-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
  update public.merchants set balance_sfz = balance_sfz - p_amount_sfz, updated_at = now()
   where id = p_merchant;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, note)
  values (p_merchant, 'payout', -p_amount_sfz, m.balance_sfz - p_amount_sfz, coalesce(p_note, ref));
  update public.wallets set schatz_balance = coalesce(schatz_balance, 0) + p_amount_sfz, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata, idempotency_key)
  values (w.id, p_user, 'send_money_in', 'success', p_amount_sfz, 'SFZ',
          coalesce(w.schatz_balance, 0) + p_amount_sfz, ref,
          jsonb_build_object('schatzpay', 'payout', 'merchant', m.business_name,
                             'sender_handle', m.business_name || ' (Merchant Wallet)'),
          gen_random_uuid());
  return ref;
end $$;
revoke all on function public._sp_payout(uuid, uuid, numeric, text) from public, anon, authenticated;

-- The PIN must have just been checked in the app (verify_wallet_pin).
create or replace function public._sp_pin_ok(p_user uuid)
returns boolean language sql security definer set search_path = public as $$
  update public.wallets set pin_verified_until = null
   where user_id = p_user and pin_verified_until is not null and pin_verified_until > now()
  returning true;
$$;
revoke all on function public._sp_pin_ok(uuid) from public, anon, authenticated;

-- Owner: move money directly.
create or replace function public.sp_move_to_personal(p_merchant uuid, p_amount_sfz numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); ref text;
begin
  if not exists (select 1 from public.merchants where id = p_merchant and owner_id = me) then
    raise exception 'Only the owner can move money directly';
  end if;
  if p_amount_sfz is null or p_amount_sfz <= 0 then raise exception 'Enter an amount'; end if;
  if not coalesce(public._sp_pin_ok(me), false) then raise exception 'Enter your wallet PIN again'; end if;
  ref := public._sp_payout(p_merchant, me, p_amount_sfz, null);
  perform public._sp_audit(p_merchant, 'withdrawal_owner',
    jsonb_build_object('amount_sfz', p_amount_sfz, 'reference', ref));
  return jsonb_build_object('success', true, 'reference', ref);
end $$;
revoke all on function public.sp_move_to_personal(uuid, numeric) from public, anon;
grant execute on function public.sp_move_to_personal(uuid, numeric) to authenticated;

-- Director: ask to withdraw (to their own SchatzWallet).
create or replace function public.sp_withdraw_request(p_merchant uuid, p_amount_sfz numeric, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); bal numeric; v_id uuid;
begin
  if not exists (select 1 from public.merchant_members where merchant_id = p_merchant
                  and user_id = me and 'director' = any(roles)) then
    raise exception 'Only Directors can request a withdrawal';
  end if;
  if p_amount_sfz is null or p_amount_sfz <= 0 then raise exception 'Enter an amount'; end if;
  select balance_sfz into bal from public.merchants where id = p_merchant;
  if bal < p_amount_sfz then raise exception 'Not enough in the Merchant Wallet'; end if;
  if not coalesce(public._sp_pin_ok(me), false) then raise exception 'Enter your wallet PIN again'; end if;
  insert into public.merchant_withdrawals (merchant_id, requested_by, amount_sfz, note)
  values (p_merchant, me, p_amount_sfz, left(p_note, 200)) returning merchant_withdrawals.id into v_id;
  perform public._sp_audit(p_merchant, 'withdrawal_requested',
    jsonb_build_object('amount_sfz', p_amount_sfz, 'withdrawal_id', v_id));
  return jsonb_build_object('success', true, 'id', v_id);
end $$;
revoke all on function public.sp_withdraw_request(uuid, numeric, text) from public, anon;
grant execute on function public.sp_withdraw_request(uuid, numeric, text) to authenticated;

-- Owner or another Director: approve or decline (PIN needed to approve).
create or replace function public.sp_withdraw_decide(p_id uuid, p_approve boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); w public.merchant_withdrawals; ref text; who text;
begin
  select * into w from public.merchant_withdrawals where id = p_id for update;
  if not found or w.status <> 'pending' then raise exception 'This request is no longer pending'; end if;
  if not public._sp_is_boss(w.merchant_id, me) then raise exception 'Only the owner or a Director can decide'; end if;
  if w.requested_by = me then raise exception 'Someone else must approve your own request'; end if;
  select coalesce(full_name, username, 'Member') into who from public.profiles where id = w.requested_by;
  if p_approve then
    if not coalesce(public._sp_pin_ok(me), false) then raise exception 'Enter your wallet PIN again'; end if;
    ref := public._sp_payout(w.merchant_id, w.requested_by, w.amount_sfz, 'Withdrawal by ' || who);
    update public.merchant_withdrawals
       set status = 'approved', decided_by = me, decided_at = now(), reference = ref where id = w.id;
    perform public._sp_audit(w.merchant_id, 'withdrawal_approved',
      jsonb_build_object('amount_sfz', w.amount_sfz, 'requested_by', who, 'reference', ref));
  else
    update public.merchant_withdrawals
       set status = 'declined', decided_by = me, decided_at = now() where id = w.id;
    perform public._sp_audit(w.merchant_id, 'withdrawal_declined',
      jsonb_build_object('amount_sfz', w.amount_sfz, 'requested_by', who));
  end if;
  return jsonb_build_object('success', true, 'reference', ref);
end $$;
revoke all on function public.sp_withdraw_decide(uuid, boolean) from public, anon;
grant execute on function public.sp_withdraw_decide(uuid, boolean) to authenticated;

-- Withdrawals of a business (owner / Directors), with names.
create or replace function public.sp_withdraw_list(p_merchant uuid)
returns table (id uuid, amount_sfz numeric, note text, status text, requested_by uuid,
               requested_name text, decided_name text, decided_at timestamptz,
               reference text, created_at timestamptz, mine boolean)
language sql stable security definer set search_path = public as $$
  select w.id, w.amount_sfz, w.note, w.status, w.requested_by,
         coalesce(p1.full_name, p1.username), coalesce(p2.full_name, p2.username),
         w.decided_at, w.reference, w.created_at, w.requested_by = auth.uid()
    from public.merchant_withdrawals w
    left join public.profiles p1 on p1.id = w.requested_by
    left join public.profiles p2 on p2.id = w.decided_by
   where w.merchant_id = p_merchant and public._sp_is_boss(p_merchant)
   order by w.created_at desc limit 50;
$$;
revoke all on function public.sp_withdraw_list(uuid) from public, anon;
grant execute on function public.sp_withdraw_list(uuid) to authenticated;

do $$
begin
  begin
    alter publication supabase_realtime add table public.merchant_withdrawals;
  exception when duplicate_object then null; end;
  begin
    alter publication supabase_realtime add table public.merchant_audit;
  exception when duplicate_object then null; end;
end $$;

notify pgrst, 'reload schema';

select m.business_name, coalesce(p.full_name, p.username) as member, mm.roles
  from public.merchant_members mm
  join public.merchants m on m.id = mm.merchant_id
  left join public.profiles p on p.id = mm.user_id
 order by m.business_name;

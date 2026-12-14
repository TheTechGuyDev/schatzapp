-- 051 SchatzPay team roles
-- * A member can have several roles: director, refunds, blocking, support
--   (support = Customer support). The owner is 'owner'.
-- * A Director (and the owner) can do everything, except moving money out
--   of the Merchant Wallet, which stays owner-only.
-- * Customer support agents must have a verified SchatzWallet (their legal
--   first name is shown to customers) and the owner needs the Merchant plan.
-- Safe to run more than once.

alter table public.merchant_members add column if not exists roles text[];
update public.merchant_members set roles = array[role] where roles is null or cardinality(roles) = 0;
alter table public.merchant_members alter column roles set default '{}';
alter table public.merchant_members alter column roles set not null;

alter table public.merchant_members drop constraint if exists merchant_members_role_check;
alter table public.merchant_members add constraint merchant_members_role_check
  check (role in ('owner', 'director', 'refunds', 'blocking', 'support'));
alter table public.merchant_members drop constraint if exists merchant_members_roles_check;
alter table public.merchant_members add constraint merchant_members_roles_check
  check (cardinality(roles) >= 1
         and roles <@ array['owner', 'director', 'refunds', 'blocking', 'support']::text[]);

-- Keep the single 'role' column (shown in older screens) in step with 'roles'.
create or replace function public._sp_member_role_sync()
returns trigger language plpgsql as $$
begin
  if new.roles is null or cardinality(new.roles) = 0 then
    new.roles := array[new.role];
  end if;
  new.role := case
    when 'owner' = any(new.roles) then 'owner'
    when 'director' = any(new.roles) then 'director'
    else new.roles[1] end;
  return new;
end $$;
drop trigger if exists sp_member_role_sync on public.merchant_members;
create trigger sp_member_role_sync before insert or update on public.merchant_members
  for each row execute function public._sp_member_role_sync();

-- Is the signed-in user on this team with one of these roles?
-- The owner and Directors pass every role check.
create or replace function public.sp_is_member(p_merchant uuid, p_roles text[] default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.merchant_members m
     where m.merchant_id = p_merchant and m.user_id = auth.uid()
       and (p_roles is null
            or m.roles && p_roles
            or m.roles && array['owner', 'director']::text[]));
$$;
grant execute on function public.sp_is_member(uuid, text[]) to authenticated;

-- My roles on a merchant (for the dashboard menu).
create or replace function public.sp_my_roles(p_merchant uuid)
returns text[] language sql stable security definer set search_path = public as $$
  select coalesce((select roles from public.merchant_members
                    where merchant_id = p_merchant and user_id = auth.uid()), '{}');
$$;
revoke all on function public.sp_my_roles(uuid) from public, anon;
grant execute on function public.sp_my_roles(uuid) to authenticated;

-- Add a member or change their roles (owner or Director).
create or replace function public.sp_set_member_roles(p_merchant uuid, p_account text, p_roles text[])
returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid; m public.merchants; nm text; r text[];
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner or a Director can manage the team';
  end if;
  r := array(select distinct x from unnest(coalesce(p_roles, '{}')) x
              where x in ('director', 'refunds', 'blocking', 'support'));
  if cardinality(r) = 0 then raise exception 'Choose at least one role'; end if;
  if 'director' = any(r) then r := array['director']; end if;

  select * into m from public.merchants where id = p_merchant;
  uid := public._sp_user_by_account(p_account);
  if uid is null then raise exception 'No SchatzApp account with that SFZ number'; end if;
  if uid = m.owner_id then raise exception 'That is the owner account'; end if;

  if 'support' = any(r) then
    if not public.sp_owner_has_plan(m.owner_id) then
      raise exception 'Customer support needs an active Merchant plan';
    end if;
    if not exists (select 1 from public.wallets
                    where user_id = uid and lower(coalesce(kyc_status::text, '')) in ('verified', 'approved')) then
      raise exception 'Customer support agents must verify their SchatzWallet first';
    end if;
  end if;

  insert into public.merchant_members (merchant_id, user_id, role, roles, added_by)
  values (p_merchant, uid, r[1], r, auth.uid())
  on conflict (merchant_id, user_id) do update set roles = excluded.roles;
  select coalesce(full_name, username, 'SchatzApp user') into nm from public.profiles where id = uid;
  return jsonb_build_object('user_id', uid, 'name', nm, 'roles', r);
end; $$;
revoke all on function public.sp_set_member_roles(uuid, text, text[]) from public, anon;
grant execute on function public.sp_set_member_roles(uuid, text, text[]) to authenticated;

-- Old single-role version, kept so nothing breaks.
create or replace function public.sp_set_member(p_merchant uuid, p_account text, p_role text)
returns jsonb language sql security definer set search_path = public as $$
  select public.sp_set_member_roles(p_merchant, p_account, array[p_role]);
$$;
revoke all on function public.sp_set_member(uuid, text, text) from public, anon;
grant execute on function public.sp_set_member(uuid, text, text) to authenticated;

create or replace function public.sp_remove_member(p_merchant uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner or a Director can manage the team';
  end if;
  delete from public.merchant_members
   where merchant_id = p_merchant and user_id = p_user and not ('owner' = any(roles));
end; $$;
revoke all on function public.sp_remove_member(uuid, uuid) from public, anon;
grant execute on function public.sp_remove_member(uuid, uuid) to authenticated;

-- Team list with names and roles (members only).
drop function if exists public.sp_team(uuid);
create function public.sp_team(p_merchant uuid)
returns table (user_id uuid, role text, roles text[], name text, account_number text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select m.user_id, m.role, m.roles,
         coalesce(p.full_name, p.username, 'SchatzApp user'),
         w.schatz_account_number, m.created_at
    from public.merchant_members m
    left join public.profiles p on p.id = m.user_id
    left join public.wallets w on w.user_id = m.user_id
   where m.merchant_id = p_merchant and public.sp_is_member(p_merchant)
   order by ('owner' = any(m.roles)) desc, ('director' = any(m.roles)) desc, m.created_at;
$$;
revoke all on function public.sp_team(uuid) from public, anon;
grant execute on function public.sp_team(uuid) to authenticated;

-- Refunds: owner, Director or the Refunds role.
create or replace function public.sp_refund(p_by uuid, p_payment uuid, p_amount_ngn numeric, p_reason text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare p public.sp_payments; m public.merchants; w public.wallets; sfz numeric; ref text;
begin
  select * into p from public.sp_payments where id = p_payment for update;
  if not found then raise exception 'Payment not found'; end if;
  if not exists (select 1 from public.merchant_members
                  where merchant_id = p.merchant_id and user_id = p_by
                    and roles && array['owner', 'director', 'refunds']) then
    raise exception 'You are not allowed to refund';
  end if;
  if p.status not in ('success', 'partially_refunded') then
    raise exception 'Only paid payments can be refunded';
  end if;
  if p_amount_ngn is null or p_amount_ngn <= 0 or p_amount_ngn > p.amount_ngn - p.refunded_ngn then
    raise exception 'Refund amount is more than what is left to refund';
  end if;
  sfz := round(p.amount_sfz * p_amount_ngn / p.amount_ngn, 2);

  select * into m from public.merchants where id = p.merchant_id for update;
  if m.balance_sfz < sfz then raise exception 'Not enough in the Merchant Wallet for this refund'; end if;
  select * into w from public.wallets where user_id = p.payer_user_id for update;
  if not found then raise exception 'Customer wallet not found'; end if;
  ref := 'SPR-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.merchants set balance_sfz = balance_sfz - sfz, updated_at = now() where id = m.id;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, payment_id, note)
  values (m.id, 'refund', -sfz, m.balance_sfz - sfz, p.id, ref);

  update public.wallets set schatz_balance = coalesce(schatz_balance, 0) + sfz, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata,
     idempotency_key)
  values (w.id, p.payer_user_id, 'send_money_in', 'success', sfz, 'SFZ',
          coalesce(w.schatz_balance, 0) + sfz, ref,
          jsonb_build_object('schatzpay', 'refund', 'merchant', m.business_name,
                             'sender_handle', m.business_name || ' (refund)',
                             'amount_ngn', p_amount_ngn, 'payment_id', p.id),
          gen_random_uuid());

  insert into public.sp_refunds (payment_id, merchant_id, amount_ngn, amount_sfz, reason, created_by)
  values (p.id, m.id, p_amount_ngn, sfz, p_reason, p_by);
  update public.sp_payments
     set refunded_ngn = refunded_ngn + p_amount_ngn,
         status = case when refunded_ngn + p_amount_ngn >= amount_ngn then 'refunded'
                       else 'partially_refunded' end
   where id = p.id;
  return jsonb_build_object('success', true, 'reference', ref, 'amount_sfz', sfz);
end; $$;
revoke all on function public.sp_refund(uuid, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.sp_refund(uuid, uuid, numeric, text) to service_role;

-- Move money: the real owner only.
create or replace function public.sp_move_to_personal(p_merchant uuid, p_amount_sfz numeric)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m public.merchants; w public.wallets; ref text;
begin
  -- Only the real owner: the money goes into the caller's own wallet.
  if not exists (select 1 from public.merchants where id = p_merchant and owner_id = me) then
    raise exception 'Only the owner can move money';
  end if;
  if p_amount_sfz is null or p_amount_sfz <= 0 then raise exception 'Enter an amount'; end if;
  select * into m from public.merchants where id = p_merchant for update;
  if m.balance_sfz < p_amount_sfz then raise exception 'Not enough in your Merchant Wallet'; end if;
  select * into w from public.wallets where user_id = me for update;
  if not found then raise exception 'Wallet not found'; end if;
  if w.pin_verified_until is null or w.pin_verified_until < now() then
    raise exception 'Enter your wallet PIN again';
  end if;
  ref := 'SPO-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.merchants set balance_sfz = balance_sfz - p_amount_sfz, updated_at = now()
   where id = p_merchant;
  insert into public.merchant_ledger (merchant_id, kind, amount_sfz, balance_after, note)
  values (p_merchant, 'payout', -p_amount_sfz, m.balance_sfz - p_amount_sfz, ref);

  update public.wallets set schatz_balance = coalesce(schatz_balance, 0) + p_amount_sfz,
         pin_verified_until = null, updated_at = now()
   where id = w.id;
  insert into public.wallet_transactions
    (wallet_id, user_id, type, status, amount, currency, balance_after, reference, metadata,
     idempotency_key)
  values (w.id, me, 'send_money_in', 'success', p_amount_sfz, 'SFZ',
          coalesce(w.schatz_balance, 0) + p_amount_sfz, ref,
          jsonb_build_object('schatzpay', 'payout', 'merchant', m.business_name,
                             'sender_handle', m.business_name || ' (Merchant Wallet)'),
          gen_random_uuid());
  return jsonb_build_object('success', true, 'reference', ref);
end; $$;
revoke all on function public.sp_move_to_personal(uuid, numeric) from public, anon;
grant execute on function public.sp_move_to_personal(uuid, numeric) to authenticated;

grant select on public.merchant_members to authenticated;
grant all on public.merchant_members to service_role;

notify pgrst, 'reload schema';

select m.business_name, coalesce(p.full_name, p.username) as member, mm.roles
  from public.merchant_members mm
  join public.merchants m on m.id = mm.merchant_id
  left join public.profiles p on p.id = mm.user_id
 order by m.business_name;

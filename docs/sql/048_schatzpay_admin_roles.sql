-- 048 SchatzPay admin roles
-- * Two roles: 'main' (can add and remove admins) and 'admin' (reviews only).
-- * Main admins add or remove admins from the admin dashboard by SFZ number.
-- * The last main admin can never be removed or downgraded.
-- * Nobody can change sp_admins directly; only through these functions.
-- Safe to run more than once.

alter table public.sp_admins add column if not exists role text not null default 'admin';
alter table public.sp_admins add column if not exists added_by uuid;
alter table public.sp_admins drop constraint if exists sp_admins_role_check;
alter table public.sp_admins add constraint sp_admins_role_check check (role in ('main', 'admin'));

-- Existing admins (the first one) become main admins.
update public.sp_admins set role = 'main' where role = 'admin'
  and not exists (select 1 from public.sp_admins where role = 'main');

create or replace function public.sp_is_main_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.sp_admins where user_id = auth.uid() and role = 'main');
$$;
revoke all on function public.sp_is_main_admin() from public, anon;
grant execute on function public.sp_is_main_admin() to authenticated;

-- List of admins (any admin can see the list).
create or replace function public.sp_admin_list()
returns table (user_id uuid, name text, account text, role text, added_at timestamptz, is_me boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
  return query
  select a.user_id,
         coalesce(p.full_name, p.username, 'SchatzApp user')::text,
         w.schatz_account_number::text,
         a.role, a.added_at, a.user_id = auth.uid()
    from public.sp_admins a
    left join public.profiles p on p.id = a.user_id
    left join public.wallets  w on w.user_id = a.user_id
   order by (a.role = 'main') desc, a.added_at;
end $$;
revoke all on function public.sp_admin_list() from public, anon;
grant execute on function public.sp_admin_list() to authenticated;

-- Add an admin, or change the role of an existing one (main admins only).
create or replace function public.sp_admin_add(p_account text, p_role text default 'admin')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid;
  mains int;
begin
  if not public.sp_is_main_admin() then raise exception 'Only a main admin can add admins'; end if;
  if p_role not in ('main', 'admin') then raise exception 'Unknown role'; end if;
  select w.user_id into uid from public.wallets w
   where upper(w.schatz_account_number) = upper(trim(p_account)) limit 1;
  if uid is null then raise exception 'SchatzWallet account not found'; end if;

  -- Do not downgrade the last main admin.
  if p_role = 'admin' then
    select count(*) into mains from public.sp_admins where role = 'main' and user_id <> uid;
    if mains = 0 then raise exception 'There must be at least one main admin'; end if;
  end if;

  insert into public.sp_admins (user_id, role, added_by)
  values (uid, p_role, auth.uid())
  on conflict (user_id) do update set role = excluded.role;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_add(text, text) from public, anon;
grant execute on function public.sp_admin_add(text, text) to authenticated;

-- Remove an admin (main admins only). The last main admin stays.
create or replace function public.sp_admin_remove(p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r text;
  mains int;
begin
  if not public.sp_is_main_admin() then raise exception 'Only a main admin can remove admins'; end if;
  select role into r from public.sp_admins where user_id = p_user;
  if r is null then raise exception 'Admin not found'; end if;
  if r = 'main' then
    select count(*) into mains from public.sp_admins where role = 'main' and user_id <> p_user;
    if mains = 0 then raise exception 'There must be at least one main admin'; end if;
  end if;
  delete from public.sp_admins where user_id = p_user;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_remove(uuid) from public, anon;
grant execute on function public.sp_admin_remove(uuid) to authenticated;

-- Fee settings: main admins only.
create or replace function public.sp_admin_update_settings(p jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_main_admin() then raise exception 'Only a main admin can change fees'; end if;
  update public.schatzpay_settings set
    fee_threshold_ngn = coalesce((p->>'fee_threshold_ngn')::numeric, fee_threshold_ngn),
    fee_below_ngn     = coalesce((p->>'fee_below_ngn')::numeric, fee_below_ngn),
    fee_above_ngn     = coalesce((p->>'fee_above_ngn')::numeric, fee_above_ngn),
    min_amount_ngn    = coalesce((p->>'min_amount_ngn')::numeric, min_amount_ngn),
    max_amount_ngn    = coalesce((p->>'max_amount_ngn')::numeric, max_amount_ngn),
    payment_ttl_minutes = coalesce((p->>'payment_ttl_minutes')::int, payment_ttl_minutes),
    updated_at = now()
  where id = 1;
end; $$;
revoke all on function public.sp_admin_update_settings(jsonb) from public, anon;
grant execute on function public.sp_admin_update_settings(jsonb) to authenticated;

notify pgrst, 'reload schema';

select w.schatz_account_number as account, a.role
  from public.sp_admins a join public.wallets w on w.user_id = a.user_id;

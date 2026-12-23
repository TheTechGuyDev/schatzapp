-- 079: fixes "permission denied for table sp_merchant_accounts" when a
-- payment link is made for a merchant account, and limits staff to the
-- merchant accounts they are linked to.
-- * Table permissions for the server (edge functions) on the tables made in
--   076 and 077, and read access for signed-in users where row rules exist.
-- * Owners, Directors and Managers see every account and every payment.
--   Other staff linked to accounts only see those accounts in the payment
--   link picker and only those accounts' payments. Staff not linked to any
--   account see the normal payment list and no account picker.
-- * Notification role check now uses the team member's roles list.
-- Safe to run more than once.

do $$
declare t text;
begin
  foreach t in array array[
    'sp_merchant_accounts', 'sp_account_links', 'sp_account_limit_requests',
    'sp_notices', 'sp_notice_reads',
    'fraud_moves', 'fraud_signals', 'fraud_devices', 'fraud_events', 'fraud_notes',
    'ai_companion_memory'] loop
    if to_regclass('public.' || t) is not null then
      execute format('grant select, insert, update, delete on public.%I to service_role', t);
    end if;
  end loop;
  -- Signed-in users: reads are still limited by each table's row rules.
  grant select on public.sp_notices to authenticated;
  grant select on public.fraud_events to authenticated;
  grant select, delete on public.ai_companion_memory to authenticated;
end $$;

grant usage, select on all sequences in schema public to service_role;

-- Is this team member someone who sees every account?
create or replace function public._sp_sees_all_accounts(p_merchant uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.merchant_members m
     where m.merchant_id = p_merchant and m.user_id = auth.uid()
       and coalesce(m.roles, array[m.role]) && array['owner', 'director', 'manager']::text[]);
$$;
revoke all on function public._sp_sees_all_accounts(uuid) from public, anon;
grant execute on function public._sp_sees_all_accounts(uuid) to authenticated;

-- Accounts of this business the signed-in person is linked to.
create or replace function public._sp_my_linked_accounts(p_merchant uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(a.id), '{}')
    from public.sp_merchant_accounts a
    join public.sp_account_links l on l.account_id = a.id and l.user_id = auth.uid()
   where a.merchant_id = p_merchant;
$$;
revoke all on function public._sp_my_linked_accounts(uuid) from public, anon;
grant execute on function public._sp_my_linked_accounts(uuid) to authenticated;

-- Account list: adds see_all and linked_to_me for the payment link picker.
create or replace function public.sp_accounts(p_merchant uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  m public.merchants;
  v_mine uuid[] := public._sp_my_linked_accounts(p_merchant);
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  select * into m from public.merchants where id = p_merchant;
  return jsonb_build_object(
    'limit', m.account_limit,
    'business_name', m.business_name,
    'verified', m.verified and m.status = 'approved',
    'see_all', public._sp_sees_all_accounts(p_merchant),
    'pending_request', exists (select 1 from public.sp_account_limit_requests
                                where merchant_id = p_merchant and status = 'pending'),
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'account_number', a.account_number, 'alias', a.alias,
               'status', a.status, 'suspended_by_admin', a.suspended_by_admin,
               'linked_to_me', a.id = any(v_mine),
               'created_at', a.created_at,
               'period_start', public._sp_period_start(a.created_at),
               'period_end', public._sp_period_start(a.created_at) + interval '18 months',
               'received_eur', public._sp_account_received(a.id, public._sp_period_start(a.created_at)),
               'received_total_eur', public._sp_account_received(a.id, null),
               'payments', (select count(*) from public.sp_payments p
                             where p.account_id = a.id and p.status in ('success', 'partially_refunded')
                               and p.created_at >= public._sp_period_start(a.created_at)),
               'linked', coalesce((select jsonb_agg(jsonb_build_object(
                             'user_id', l.user_id,
                             'name', coalesce(pr.full_name, pr.username, 'User'),
                             'username', pr.username) order by l.created_at)
                            from public.sp_account_links l
                            left join public.profiles pr on pr.id = l.user_id
                           where l.account_id = a.id), '[]'::jsonb))
             order by a.created_at)
        from public.sp_merchant_accounts a where a.merchant_id = p_merchant), '[]'::jsonb));
end $$;
revoke all on function public.sp_accounts(uuid) from public, anon;
grant execute on function public.sp_accounts(uuid) to authenticated;

-- Payments list: linked staff see only their accounts' payments.
create or replace function public.sp_payment_list(p_merchant uuid, p_limit int default 200)
returns table (id uuid, code text, reference text, sp_reference text, amount numeric, currency text, amount_ngn numeric,
               fee_ngn numeric, amount_sfz numeric, fee_sfz numeric, refunded_ngn numeric, status text,
               method text, source text, description text, payer_user_id uuid, payer_name text,
               payer_account text, paid_at timestamptz, created_at timestamptz, expires_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare
  v_mine uuid[];
  v_only boolean;
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  v_mine := public._sp_my_linked_accounts(p_merchant);
  v_only := not public._sp_sees_all_accounts(p_merchant) and cardinality(v_mine) > 0;
  perform public.sp_expire_payments();
  return query
  select s.id, s.code, s.reference, s.sp_reference, coalesce(s.amount, s.amount_ngn), coalesce(s.currency, 'NGN'),
         s.amount_ngn, s.fee_ngn, s.amount_sfz, s.fee_sfz, s.refunded_ngn, s.status::text, s.method,
         s.source, case when s.description_hidden then null else s.description end, s.payer_user_id,
         coalesce(p.full_name, p.username), w.schatz_account_number, s.paid_at, s.created_at, s.expires_at
    from public.sp_payments s
    left join public.profiles p on p.id = s.payer_user_id
    left join public.wallets w on w.user_id = s.payer_user_id
   where s.merchant_id = p_merchant
     and (s.source = 'link' or s.status in ('success', 'refunded', 'partially_refunded'))
     and (not v_only or s.account_id = any(v_mine))
   order by s.created_at desc
   limit least(greatest(p_limit, 1), 1000);
end $$;
revoke all on function public.sp_payment_list(uuid, int) from public, anon;
grant execute on function public.sp_payment_list(uuid, int) to authenticated;

-- Notifications: check the member's roles list (not the old single role).
create or replace function public._sp_can_see_notice(n public.sp_notices)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.merchant_members m
                  where m.merchant_id = n.merchant_id and m.user_id = auth.uid()
                    and (n.roles is null
                         or coalesce(m.roles, array[m.role]) && array['owner', 'director', 'manager']::text[]
                         or coalesce(m.roles, array[m.role]) && n.roles));
$$;
revoke all on function public._sp_can_see_notice(public.sp_notices) from public, anon;
grant execute on function public._sp_can_see_notice(public.sp_notices) to authenticated;

-- 054 Admin dashboard: monitor all customer support chats (read only).
-- SchatzPay admins (sp_admins) can read every business's support cases and
-- messages, including finished ones. They cannot send or change anything.
-- Safe to run more than once.

drop policy if exists support_cases_admin_read on public.support_cases;
create policy support_cases_admin_read on public.support_cases
  for select to authenticated using (public.sp_is_admin());

drop policy if exists support_messages_admin_read on public.support_messages;
create policy support_messages_admin_read on public.support_messages
  for select to authenticated using (public.sp_is_admin());

-- Cases for the admin list. p_status: all | ai | waiting | answering |
-- pending | resolved | closed. p_merchant: null = every business.
create or replace function public.sp_admin_support_cases(p_status text, p_merchant uuid, p_limit int)
returns table (id uuid, case_no text, status text, merchant_id uuid, merchant_name text,
               customer_name text, customer_account text, agent_label text,
               messages bigint, last_body text, last_sender text, last_at timestamptz,
               created_at timestamptz, resolved_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
  return query
  select c.id, c.case_no, c.status, c.merchant_id, m.business_name,
         coalesce(p.full_name, p.username, 'Customer'), w.schatz_account_number,
         public.sp_agent_label(c.merchant_id, coalesce(c.assigned_to, c.resolved_by)),
         (select count(*) from public.support_messages x where x.case_id = c.id),
         lm.body, lm.sender, coalesce(lm.created_at, c.created_at),
         c.created_at, coalesce(c.resolved_at, c.closed_at)
    from public.support_cases c
    join public.merchants m on m.id = c.merchant_id
    left join public.profiles p on p.id = c.customer_id
    left join public.wallets w on w.user_id = c.customer_id
    left join lateral (select x.body, x.sender, x.created_at from public.support_messages x
                        where x.case_id = c.id order by x.created_at desc limit 1) lm on true
   where (coalesce(p_status, 'all') = 'all' or c.status = p_status)
     and (p_merchant is null or c.merchant_id = p_merchant)
   order by coalesce(lm.created_at, c.created_at) desc
   limit least(greatest(coalesce(p_limit, 200), 1), 1000);
end $$;
revoke all on function public.sp_admin_support_cases(text, uuid, int) from public, anon;
grant execute on function public.sp_admin_support_cases(text, uuid, int) to authenticated;

notify pgrst, 'reload schema';

select count(*) as support_cases_total from public.support_cases;

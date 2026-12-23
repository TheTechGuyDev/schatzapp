-- 085: receipt shows which merchant account (alias and MP number) a
-- SchatzPay payment went to. Only the payer or the business's team can see it.
-- Safe to run more than once.
create or replace function public.sp_payment_account(p_payment uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('account_number', a.account_number, 'alias', a.alias)
    from public.sp_payments p
    join public.sp_merchant_accounts a on a.id = p.account_id
   where p.id = p_payment
     and (p.payer_user_id = auth.uid() or public.sp_is_member(p.merchant_id));
$$;
revoke all on function public.sp_payment_account(uuid) from public, anon;
grant execute on function public.sp_payment_account(uuid) to authenticated;

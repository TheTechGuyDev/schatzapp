-- 044: Approve a SchatzPay merchant for testing (until the admin dashboard
-- is built). Change the SFZ account number below to the OWNER's SchatzWallet
-- account, then run. Safe to run more than once.

update public.merchants m
   set status = 'approved', verified = true, status_reason = null,
       approved_at = now(), updated_at = now()
  from public.wallets w
 where w.user_id = m.owner_id
   and upper(w.schatz_account_number) = upper('SFZ0000000000');   -- <-- owner's SFZ account

-- Shows every merchant and its status.
select m.business_name, m.status, m.verified, w.schatz_account_number as owner_account, m.created_at
  from public.merchants m
  left join public.wallets w on w.user_id = m.owner_id
 order by m.created_at desc;

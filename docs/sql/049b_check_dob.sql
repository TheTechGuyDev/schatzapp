-- 049b Read-only check: how the date of birth was saved at wallet verification.
-- Changes nothing.
select k.date_of_birth::text as raw_date_of_birth,
       public._parse_dob(k.date_of_birth::text) as read_as
  from public.kyc_submissions k
  join public.wallets w on w.user_id = k.user_id
 where upper(w.schatz_account_number) = 'SFZ81390227392';

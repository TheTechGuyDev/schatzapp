-- 047: SchatzPay merchant verification (KYC) and the admin dashboard.
--  * New business details, documents and directors for every merchant.
--  * Private storage for documents, selfies and signatures: only the
--    business owner and SchatzPay admins can open them.
--  * Admins (sp_admins) can see every merchant and payment, and approve,
--    reject or suspend merchants.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. ADMINS
------------------------------------------------------------------------
create table if not exists public.sp_admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  added_at   timestamptz not null default now()
);
alter table public.sp_admins enable row level security;

create or replace function public.sp_is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.sp_admins where user_id = auth.uid());
$$;
grant execute on function public.sp_is_admin() to authenticated;

drop policy if exists sp_admins_self_read on public.sp_admins;
create policy sp_admins_self_read on public.sp_admins
  for select to authenticated using (user_id = auth.uid());
grant select on public.sp_admins to authenticated;
grant all on public.sp_admins to service_role;

------------------------------------------------------------------------
-- 2. BUSINESS DETAILS (slide 1) AND DOCUMENTS (slide 2) ON merchants
------------------------------------------------------------------------
alter table public.merchants
  add column if not exists trading_name            text,
  add column if not exists registration_number     text,
  add column if not exists country_of_registration text,
  add column if not exists business_type           text,
  add column if not exists registration_date       date,
  add column if not exists tin                     text,
  add column if not exists doc_certificate         text,   -- storage paths
  add column if not exists doc_tax_certificate     text,
  add column if not exists doc_address_proof       text,
  add column if not exists kyc_submitted_at        timestamptz,
  add column if not exists reviewed_by             uuid,
  add column if not exists reviewed_at             timestamptz;

------------------------------------------------------------------------
-- 3. OWNERS AND DIRECTORS (slide 3)
------------------------------------------------------------------------
create table if not exists public.merchant_directors (
  id                   uuid primary key default gen_random_uuid(),
  merchant_id          uuid not null references public.merchants(id) on delete cascade,
  full_name            text not null check (char_length(full_name) between 2 and 120),
  role                 text not null default 'director' check (role in ('owner', 'director')),
  date_of_birth        date,
  nationality          text,
  residential_address  text,
  id_type              text,
  id_number            text,
  id_document          text,   -- storage paths
  selfie               text,
  signature            text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create index if not exists merchant_directors_idx on public.merchant_directors (merchant_id);
alter table public.merchant_directors enable row level security;
drop policy if exists merchant_directors_read on public.merchant_directors;
create policy merchant_directors_read on public.merchant_directors
  for select to authenticated
  using (public.sp_is_member(merchant_id, array['owner']) or public.sp_is_admin());
grant select on public.merchant_directors to authenticated;
grant all on public.merchant_directors to service_role;

------------------------------------------------------------------------
-- 4. ADMIN CAN READ EVERYTHING SCHATZPAY
------------------------------------------------------------------------
drop policy if exists merchants_admin_read on public.merchants;
create policy merchants_admin_read on public.merchants
  for select to authenticated using (public.sp_is_admin());
drop policy if exists sp_payments_admin_read on public.sp_payments;
create policy sp_payments_admin_read on public.sp_payments
  for select to authenticated using (public.sp_is_admin());
drop policy if exists sp_refunds_admin_read on public.sp_refunds;
create policy sp_refunds_admin_read on public.sp_refunds
  for select to authenticated using (public.sp_is_admin());
drop policy if exists merchant_ledger_admin_read on public.merchant_ledger;
create policy merchant_ledger_admin_read on public.merchant_ledger
  for select to authenticated using (public.sp_is_admin());
drop policy if exists merchant_members_admin_read on public.merchant_members;
create policy merchant_members_admin_read on public.merchant_members
  for select to authenticated using (public.sp_is_admin());
drop policy if exists sp_fee_ledger_admin_read on public.sp_fee_ledger;
create policy sp_fee_ledger_admin_read on public.sp_fee_ledger
  for select to authenticated using (public.sp_is_admin());
grant select on public.sp_fee_ledger to authenticated;

------------------------------------------------------------------------
-- 5. PRIVATE DOCUMENT STORAGE  (path: <merchant id>/<file>)
------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('merchant-kyc', 'merchant-kyc', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create or replace function public._sp_kyc_owner(p_name text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare mid uuid;
begin
  begin
    mid := (storage.foldername(p_name))[1]::uuid;
  exception when others then
    return false;
  end;
  return public.sp_is_member(mid, array['owner']);
end; $$;
grant execute on function public._sp_kyc_owner(text) to authenticated;

drop policy if exists merchant_kyc_insert on storage.objects;
create policy merchant_kyc_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'merchant-kyc' and public._sp_kyc_owner(name));

drop policy if exists merchant_kyc_update on storage.objects;
create policy merchant_kyc_update on storage.objects
  for update to authenticated
  using (bucket_id = 'merchant-kyc' and public._sp_kyc_owner(name));

drop policy if exists merchant_kyc_read on storage.objects;
create policy merchant_kyc_read on storage.objects
  for select to authenticated
  using (bucket_id = 'merchant-kyc' and (public._sp_kyc_owner(name) or public.sp_is_admin()));

drop policy if exists merchant_kyc_delete on storage.objects;
create policy merchant_kyc_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'merchant-kyc' and public._sp_kyc_owner(name));

------------------------------------------------------------------------
-- 6. OWNER ACTIONS: save details, directors, submit for review
------------------------------------------------------------------------
-- A storage path must be inside this merchant's folder (or empty).
create or replace function public._sp_own_path(p_merchant uuid, p_path text)
returns text language plpgsql stable as $$
begin
  if p_path is null or p_path = '' then return null; end if;
  if p_path not like p_merchant::text || '/%' then
    raise exception 'Upload the file again';
  end if;
  return p_path;
end; $$;

-- Slides 1 and 2 (any field left null keeps the old value).
create or replace function public.sp_save_business(p_merchant uuid, p jsonb)
returns void
language plpgsql security definer set search_path = public as $$
declare m public.merchants;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change business details';
  end if;
  select * into m from public.merchants where id = p_merchant for update;
  update public.merchants set
    business_name           = coalesce(nullif(trim(p->>'business_name'), ''), m.business_name),
    trading_name            = case when p ? 'trading_name' then nullif(trim(p->>'trading_name'), '') else m.trading_name end,
    registration_number     = case when p ? 'registration_number' then nullif(trim(p->>'registration_number'), '') else m.registration_number end,
    country_of_registration = case when p ? 'country_of_registration' then nullif(trim(p->>'country_of_registration'), '') else m.country_of_registration end,
    business_type           = case when p ? 'business_type' then nullif(trim(p->>'business_type'), '') else m.business_type end,
    registration_date       = case when p ? 'registration_date' then nullif(p->>'registration_date', '')::date else m.registration_date end,
    category                = case when p ? 'category' then nullif(trim(p->>'category'), '') else m.category end,
    description             = case when p ? 'description' then nullif(trim(p->>'description'), '') else m.description end,
    business_email          = case when p ? 'business_email' then nullif(trim(p->>'business_email'), '') else m.business_email end,
    business_phone          = case when p ? 'business_phone' then nullif(trim(p->>'business_phone'), '') else m.business_phone end,
    website                 = case when p ? 'website' then nullif(trim(p->>'website'), '') else m.website end,
    address                 = case when p ? 'address' then nullif(trim(p->>'address'), '') else m.address end,
    logo_url                = case when p ? 'logo_url' then nullif(trim(p->>'logo_url'), '') else m.logo_url end,
    tin                     = case when p ? 'tin' then nullif(trim(p->>'tin'), '') else m.tin end,
    doc_certificate         = case when p ? 'doc_certificate' then public._sp_own_path(p_merchant, p->>'doc_certificate') else m.doc_certificate end,
    doc_tax_certificate     = case when p ? 'doc_tax_certificate' then public._sp_own_path(p_merchant, p->>'doc_tax_certificate') else m.doc_tax_certificate end,
    doc_address_proof       = case when p ? 'doc_address_proof' then public._sp_own_path(p_merchant, p->>'doc_address_proof') else m.doc_address_proof end,
    -- A new name needs a new review.
    status   = case when m.status = 'approved' and coalesce(nullif(trim(p->>'business_name'), ''), m.business_name) <> m.business_name
                    then 'pending' else m.status end,
    verified = case when coalesce(nullif(trim(p->>'business_name'), ''), m.business_name) <> m.business_name
                    then false else m.verified end,
    updated_at = now()
  where id = p_merchant;
end; $$;
revoke all on function public.sp_save_business(uuid, jsonb) from public, anon;
grant execute on function public.sp_save_business(uuid, jsonb) to authenticated;

-- Add or update a director (p->>'id' empty = new).
create or replace function public.sp_save_director(p_merchant uuid, p jsonb)
returns uuid
language plpgsql security definer set search_path = public as $$
declare did uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change directors';
  end if;
  if coalesce(trim(p->>'full_name'), '') = '' then raise exception 'Enter the full legal name'; end if;
  if did is null then
    insert into public.merchant_directors (merchant_id, full_name, role, date_of_birth, nationality,
      residential_address, id_type, id_number, id_document, selfie, signature)
    values (p_merchant, trim(p->>'full_name'), coalesce(nullif(p->>'role', ''), 'director'),
      nullif(p->>'date_of_birth', '')::date, nullif(trim(p->>'nationality'), ''),
      nullif(trim(p->>'residential_address'), ''), nullif(p->>'id_type', ''),
      nullif(trim(p->>'id_number'), ''),
      public._sp_own_path(p_merchant, p->>'id_document'),
      public._sp_own_path(p_merchant, p->>'selfie'),
      public._sp_own_path(p_merchant, p->>'signature'))
    returning id into did;
  else
    update public.merchant_directors set
      full_name = trim(p->>'full_name'),
      role = coalesce(nullif(p->>'role', ''), role),
      date_of_birth = nullif(p->>'date_of_birth', '')::date,
      nationality = nullif(trim(p->>'nationality'), ''),
      residential_address = nullif(trim(p->>'residential_address'), ''),
      id_type = nullif(p->>'id_type', ''),
      id_number = nullif(trim(p->>'id_number'), ''),
      id_document = coalesce(public._sp_own_path(p_merchant, p->>'id_document'), id_document),
      selfie = coalesce(public._sp_own_path(p_merchant, p->>'selfie'), selfie),
      signature = coalesce(public._sp_own_path(p_merchant, p->>'signature'), signature),
      updated_at = now()
    where id = did and merchant_id = p_merchant;
    if not found then raise exception 'Director not found'; end if;
  end if;
  return did;
end; $$;
revoke all on function public.sp_save_director(uuid, jsonb) from public, anon;
grant execute on function public.sp_save_director(uuid, jsonb) to authenticated;

create or replace function public.sp_delete_director(p_merchant uuid, p_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change directors';
  end if;
  delete from public.merchant_directors where id = p_id and merchant_id = p_merchant;
end; $$;
revoke all on function public.sp_delete_director(uuid, uuid) from public, anon;
grant execute on function public.sp_delete_director(uuid, uuid) to authenticated;

-- Submit (or resubmit) for review. Checks the required items.
create or replace function public.sp_submit_kyc(p_merchant uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare m public.merchants; missing text[] := '{}'; registered boolean; d record; n int := 0;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can submit for review';
  end if;
  select * into m from public.merchants where id = p_merchant for update;
  registered := coalesce(m.business_type, '') not in ('', 'Individual (not registered)');

  if coalesce(m.business_name, '') = '' then missing := missing || 'Business name'; end if;
  if coalesce(m.country_of_registration, '') = '' then missing := missing || 'Country of registration'; end if;
  if coalesce(m.business_type, '') = '' then missing := missing || 'Business type'; end if;
  if coalesce(m.category, '') = '' then missing := missing || 'Industry / category'; end if;
  if coalesce(m.description, '') = '' then missing := missing || 'Description of business activities'; end if;
  if registered and coalesce(m.registration_number, '') = '' then missing := missing || 'Registration number'; end if;
  if registered and m.registration_date is null then missing := missing || 'Date of registration'; end if;
  if registered and coalesce(m.doc_certificate, '') = '' then missing := missing || 'Certificate of Incorporation'; end if;
  if registered and coalesce(m.tin, '') = '' then missing := missing || 'Tax Identification Number (TIN)'; end if;
  if coalesce(m.doc_address_proof, '') = '' then missing := missing || 'Proof of business address'; end if;

  for d in select * from public.merchant_directors where merchant_id = p_merchant loop
    n := n + 1;
    if d.date_of_birth is null or coalesce(d.nationality, '') = '' or coalesce(d.residential_address, '') = ''
       or coalesce(d.id_document, '') = '' or coalesce(d.selfie, '') = '' or coalesce(d.signature, '') = '' then
      missing := missing || ('Details for ' || d.full_name);
    end if;
  end loop;
  if n = 0 then missing := missing || 'At least one owner or director'; end if;

  if array_length(missing, 1) > 0 then
    return jsonb_build_object('success', false, 'missing', to_jsonb(missing));
  end if;

  update public.merchants
     set kyc_submitted_at = now(),
         status = case when status in ('rejected') then 'pending' else status end,
         status_reason = case when status = 'rejected' then null else status_reason end,
         updated_at = now()
   where id = p_merchant;
  return jsonb_build_object('success', true);
end; $$;
revoke all on function public.sp_submit_kyc(uuid) from public, anon;
grant execute on function public.sp_submit_kyc(uuid) to authenticated;

------------------------------------------------------------------------
-- 7. ADMIN ACTIONS
------------------------------------------------------------------------
create or replace function public.sp_admin_set_status(p_merchant uuid, p_status text, p_reason text,
                                                      p_verified boolean)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
  if p_status not in ('pending', 'approved', 'suspended', 'rejected') then
    raise exception 'Unknown status';
  end if;
  if p_status in ('rejected', 'suspended') and coalesce(trim(p_reason), '') = '' then
    raise exception 'Give a reason';
  end if;
  update public.merchants set
    status = p_status,
    status_reason = case when p_status in ('rejected', 'suspended') then trim(p_reason) else null end,
    verified = case when p_status = 'approved' then coalesce(p_verified, verified) else false end,
    approved_at = case when p_status = 'approved' then coalesce(approved_at, now()) else approved_at end,
    reviewed_by = auth.uid(), reviewed_at = now(), updated_at = now()
  where id = p_merchant;
end; $$;
revoke all on function public.sp_admin_set_status(uuid, text, text, boolean) from public, anon;
grant execute on function public.sp_admin_set_status(uuid, text, text, boolean) to authenticated;

-- Merchants with owner name and SFZ account (admins).
create or replace function public.sp_admin_merchants()
returns table (id uuid, business_name text, status text, verified boolean, category text,
               balance_sfz numeric, created_at timestamptz, kyc_submitted_at timestamptz,
               owner_name text, owner_account text, payments bigint, volume_ngn numeric)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.status, m.verified, m.category, m.balance_sfz, m.created_at,
         m.kyc_submitted_at, coalesce(p.full_name, p.username), w.schatz_account_number,
         (select count(*) from public.sp_payments s where s.merchant_id = m.id and s.status <> 'pending' and s.status <> 'expired'),
         (select coalesce(sum(amount_ngn), 0) from public.sp_payments s
           where s.merchant_id = m.id and s.status in ('success', 'refunded', 'partially_refunded'))
    from public.merchants m
    left join public.profiles p on p.id = m.owner_id
    left join public.wallets w on w.user_id = m.owner_id
   where public.sp_is_admin()
   order by (m.status = 'pending') desc, m.kyc_submitted_at desc nulls last, m.created_at desc;
$$;
grant execute on function public.sp_admin_merchants() to authenticated;

-- All payments with merchant and payer names (admins).
create or replace function public.sp_admin_payments(p_limit int default 500)
returns table (id uuid, reference text, merchant_name text, amount_ngn numeric, fee_ngn numeric,
               amount_sfz numeric, refunded_ngn numeric, status text, method text,
               payer_name text, payer_account text, paid_at timestamptz, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select s.id, s.reference, m.business_name, s.amount_ngn, s.fee_ngn, s.amount_sfz, s.refunded_ngn,
         s.status, s.method, coalesce(p.full_name, p.username), w.schatz_account_number,
         s.paid_at, s.created_at
    from public.sp_payments s
    join public.merchants m on m.id = s.merchant_id
    left join public.profiles p on p.id = s.payer_user_id
    left join public.wallets w on w.user_id = s.payer_user_id
   where public.sp_is_admin()
   order by s.created_at desc
   limit least(greatest(p_limit, 1), 2000);
$$;
grant execute on function public.sp_admin_payments(int) to authenticated;

-- Fees and limits (admins).
create or replace function public.sp_admin_update_settings(p jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Admins only'; end if;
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

-- Make the Vast Agency owner an admin (change the SFZ number to add others).
insert into public.sp_admins (user_id)
select user_id from public.wallets where upper(schatz_account_number) = upper('SFZ81390227392')
on conflict (user_id) do nothing;

notify pgrst, 'reload schema';

select w.schatz_account_number as admin_account
  from public.sp_admins a join public.wallets w on w.user_id = a.user_id;

-- 063 Business logo uploads, admin history by period, deleting flagged content
-- Run AFTER 062.

------------------------------------------------------------------------
-- 1. LOGO UPLOADS (PNG / JPG / JPEG, up to 2 MB, shown publicly)
------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('merchant-logos', 'merchant-logos', true, 2097152, array['image/png', 'image/jpeg'])
on conflict (id) do update
   set public = true, file_size_limit = 2097152, allowed_mime_types = array['image/png', 'image/jpeg'];

-- Folder = the business id (owner, Directors, Managers), or "u-<your id>"
-- while a new business is being set up.
create or replace function public._sp_logo_folder_ok(p_folder text)
returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if p_folder = 'u-' || auth.uid()::text then return true; end if;
  begin
    return public._sp_is_boss(p_folder::uuid) or public.sp_is_member(p_folder::uuid, array['owner', 'director', 'manager']);
  exception when others then
    return false;
  end;
end $$;
grant execute on function public._sp_logo_folder_ok(text) to authenticated;

drop policy if exists merchant_logos_insert on storage.objects;
create policy merchant_logos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'merchant-logos' and public._sp_logo_folder_ok((storage.foldername(name))[1]));
drop policy if exists merchant_logos_update on storage.objects;
create policy merchant_logos_update on storage.objects for update to authenticated
  using (bucket_id = 'merchant-logos' and public._sp_logo_folder_ok((storage.foldername(name))[1]));
drop policy if exists merchant_logos_delete on storage.objects;
create policy merchant_logos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'merchant-logos' and public._sp_logo_folder_ok((storage.foldername(name))[1]));

-- Admin merchant list now includes the logo.
drop function if exists public.sp_admin_merchants();
create function public.sp_admin_merchants()
returns table (id uuid, business_name text, status text, verified boolean, category text,
               balance_sfz numeric, created_at timestamptz, kyc_submitted_at timestamptz,
               owner_name text, owner_account text, payments bigint, volume_ngn numeric, logo_url text)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.status, m.verified, m.category, m.balance_sfz, m.created_at,
         m.kyc_submitted_at, coalesce(p.full_name, p.username), w.schatz_account_number,
         (select count(*) from public.sp_payments s where s.merchant_id = m.id and s.status <> 'pending' and s.status <> 'expired'),
         (select coalesce(sum(amount_ngn), 0) from public.sp_payments s
           where s.merchant_id = m.id and s.status in ('success', 'refunded', 'partially_refunded')),
         case when 'logo_url' = any (m.safety_hidden) then null else m.logo_url end
    from public.merchants m
    left join public.profiles p on p.id = m.owner_id
    left join public.wallets w on w.user_id = m.owner_id
   where public.sp_is_admin()
   order by (m.status = 'pending') desc, m.kyc_submitted_at desc nulls last, m.created_at desc;
$$;
revoke all on function public.sp_admin_merchants() from public, anon;
grant execute on function public.sp_admin_merchants() to authenticated;

------------------------------------------------------------------------
-- 2. ADMIN HISTORY BY PERIOD (day, week, month, year, all)
------------------------------------------------------------------------
-- Only periods that had payments, newest first. The current period is
-- included and marked "so far".
create or replace function public.sp_admin_history(p_period text default 'month')
returns table (period_start date, label text, current_period boolean,
               volume_sfz numeric, fees_sfz numeric, payments bigint)
language plpgsql stable security definer set search_path = public as $$
declare
  v_unit text := case p_period when 'day' then 'day' when 'week' then 'week'
                               when 'year' then 'year' else 'month' end;
  v_from timestamptz := case p_period
    when 'day'  then date_trunc('day', now()) - interval '60 days'
    when 'week' then date_trunc('week', now()) - interval '52 weeks'
    when 'month' then date_trunc('month', now()) - interval '24 months'
    else '-infinity'::timestamptz end;
begin
  if not public.sp_is_admin() then raise exception 'Not allowed'; end if;
  return query
  with paid as (
    select date_trunc(v_unit, p.paid_at) as b, p.amount_sfz, p.fee_sfz
      from public.sp_payments p
     where p.status in ('success', 'refunded', 'partially_refunded') and p.paid_at >= v_from)
  select x.b::date,
         case v_unit
           when 'day' then to_char(x.b, 'FMDay, FMDD FMMonth YYYY')
           when 'week' then 'Week of ' || to_char(x.b, 'FMDD FMMon YYYY')
           when 'year' then to_char(x.b, 'YYYY')
           else to_char(x.b, 'FMMonth YYYY') end,
         x.b = date_trunc(v_unit, now()),
         coalesce(sum(x.amount_sfz), 0), coalesce(sum(x.fee_sfz), 0), count(*)
    from paid x
   group by x.b
   order by x.b desc;
end $$;
revoke all on function public.sp_admin_history(text) from public, anon;
grant execute on function public.sp_admin_history(text) to authenticated;

-- "All" = one line for all time.
create or replace function public.sp_admin_all_time()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_is_admin() then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'volume_sfz', coalesce((select sum(amount_sfz) from public.sp_payments
                             where status in ('success', 'refunded', 'partially_refunded')), 0),
    'fees_sfz', coalesce((select sum(fee_sfz) from public.sp_payments
                           where status in ('success', 'refunded', 'partially_refunded')), 0),
    'payments', (select count(*) from public.sp_payments
                  where status in ('success', 'refunded', 'partially_refunded')),
    'first_at', (select min(paid_at) from public.sp_payments
                  where status in ('success', 'refunded', 'partially_refunded')));
end $$;
revoke all on function public.sp_admin_all_time() from public, anon;
grant execute on function public.sp_admin_all_time() to authenticated;

------------------------------------------------------------------------
-- 3. DELETE FLAGGED CONTENT (any time, also after review)
------------------------------------------------------------------------
-- Admins (Support and above) may remove a flagged file from storage.
drop policy if exists safety_flag_files_delete on storage.objects;
create policy safety_flag_files_delete on storage.objects for delete to authenticated
  using (bucket_id in ('support-files', 'merchant-kyc', 'merchant-logos')
         and public._sp_flag_file_ok(bucket_id, name));

create or replace function public.sp_admin_flag_action(p_flag uuid, p_action text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare f public.safety_flags;
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  select * into f from public.safety_flags where id = p_flag for update;
  if not found then raise exception 'Flag not found'; end if;

  if p_action = 'restore' then
    perform public._sp_safety_hide(f.source, f.ref_id, f.field, false);
    update public.safety_flags set status = 'restored', decided_by = auth.uid(), decided_at = now() where id = f.id;

  elsif p_action = 'delete' then
    -- Remove the content itself. The file is removed by the admin app
    -- (storage) just before this call.
    if f.source = 'support_message' then
      delete from public.support_messages where id = f.ref_id;
    elsif f.source = 'inbox_message' then
      delete from public.merchant_admin_messages where id = f.ref_id;
    elsif f.source = 'merchant_profile' and f.field in ('description', 'support_notes', 'website', 'category', 'logo_url') then
      execute format('update public.merchants set %I = null, safety_hidden = array_remove(safety_hidden, %L) where id = $1',
                     f.field, f.field) using f.ref_id;
    elsif f.source = 'merchant_profile' and f.field = 'business_name' then
      update public.merchants set business_name = 'Business', safety_hidden = array_remove(safety_hidden, 'business_name')
       where id = f.ref_id;
    elsif f.source = 'merchant_kyc' and f.field in ('doc_certificate', 'doc_tax_certificate', 'doc_address_proof') then
      execute format('update public.merchants set %I = null where id = $1', f.field) using f.ref_id;
    elsif f.source = 'director_kyc' and f.field in ('id_document', 'selfie', 'signature') then
      execute format('update public.merchant_directors set %I = null where id = $1', f.field) using f.ref_id;
    elsif f.source = 'payment_description' then
      update public.sp_payments set description = null, description_hidden = false where id = f.ref_id;
    end if;
    update public.safety_flags
       set status = 'deleted', decided_by = auth.uid(), decided_at = now(),
           excerpt = case when f.file_path is not null then '[deleted] ' || coalesce(f.excerpt, '') else f.excerpt end,
           file_path = null
     where id = f.id;

  elsif p_action = 'suspend' then
    if f.merchant_id is null then raise exception 'No business on this flag'; end if;
    update public.merchants set status = 'suspended' where id = f.merchant_id;
    update public.safety_flags set status = 'deleted', decided_by = auth.uid(), decided_at = now()
     where id = f.id and f.source = 'payment_fraud';

  elsif p_action = 'dismiss' then
    update public.safety_flags set status = 'restored', decided_by = auth.uid(), decided_at = now() where id = f.id;
  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_flag_action(uuid, text) from public, anon;
grant execute on function public.sp_admin_flag_action(uuid, text) to authenticated;

notify pgrst, 'reload schema';

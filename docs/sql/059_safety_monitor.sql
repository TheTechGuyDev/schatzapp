-- 059 AI safety monitor (SchatzPay)
-- Run AFTER 057 and 058.
--
-- What it does
--  * Scans support messages (text + files), the merchant <-> SchatzPay inbox,
--    merchant profile text and AI notes, merchant and director KYC uploads,
--    payment descriptions, and successful payments (fraud patterns).
--  * Instant word/phrase rules run inside the database. The OpenAI
--    moderation check (free) runs in the `schatzpay` edge function, called
--    by the database through pg_net right after each change.
--  * Anything caught is hidden automatically AND flagged. Only SchatzPay
--    admins (Main or Support) see flags. The merchant is never told: the
--    sender still sees their own hidden message, everyone else does not.
--  * Admin actions: Delete, Restore, Suspend merchant.

create extension if not exists pg_net;

------------------------------------------------------------------------
-- 1. COLUMNS
------------------------------------------------------------------------
alter table public.support_messages add column if not exists hidden_at timestamptz;
alter table public.merchant_admin_messages add column if not exists hidden_at timestamptz;
alter table public.merchants add column if not exists safety_hidden text[] not null default '{}';
alter table public.sp_payments add column if not exists description_hidden boolean not null default false;

------------------------------------------------------------------------
-- 2. FLAGS
------------------------------------------------------------------------
create table if not exists public.safety_flags (
  id          uuid primary key default gen_random_uuid(),
  source      text not null check (source in ('support_message', 'inbox_message', 'merchant_profile',
                                              'merchant_kyc', 'director_kyc', 'payment_description',
                                              'payment_fraud')),
  ref_id      uuid not null,            -- row id in the source table
  field       text not null default '', -- column for profile / KYC / fraud rule code
  merchant_id uuid references public.merchants(id) on delete cascade,
  user_id     uuid references auth.users(id) on delete set null,
  detector    text not null check (detector in ('rules', 'ai')),
  reasons     text[] not null default '{}',
  excerpt     text,
  bucket      text,
  file_path   text,
  status      text not null default 'hidden'
              check (status in ('hidden', 'flagged', 'restored', 'deleted')),
  decided_by  uuid references auth.users(id) on delete set null,
  decided_at  timestamptz,
  created_at  timestamptz not null default now()
);
create unique index if not exists safety_flags_open
  on public.safety_flags (source, ref_id, field) where status in ('hidden', 'flagged');
create index if not exists safety_flags_status on public.safety_flags (status, created_at desc);
alter table public.safety_flags enable row level security;
drop policy if exists safety_flags_read on public.safety_flags;
create policy safety_flags_read on public.safety_flags
  for select to authenticated using (public.sp_admin_has(array['support']));
grant select on public.safety_flags to authenticated;
grant all on public.safety_flags to service_role;

------------------------------------------------------------------------
-- 3. WORD AND PHRASE RULES (Postgres regex, case-insensitive)
------------------------------------------------------------------------
create table if not exists public.safety_rules (
  id       serial primary key,
  pattern  text not null unique,
  category text not null check (category in ('foul', 'fraud', 'sexual'))
);
alter table public.safety_rules enable row level security;
grant all on public.safety_rules to service_role;

insert into public.safety_rules (pattern, category) values
  ('\m(fuck|fucking|fucker|motherfucker|mf)\M', 'foul'),
  ('\m(shit|bullshit)\M', 'foul'),
  ('\m(bitch|bastard|asshole|cunt|dickhead|whore|slut)\M', 'foul'),
  ('\m(nigga|nigger)\M', 'foul'),
  ('\m(mumu|werey|ashawo|oloshi|olodo|ode buruku)\M', 'foul'),
  ('\m(nude|nudes|naked pics?|sex chat|porn|xxx)\M', 'sexual'),
  ('(send|share|give|tell) (me )?(your |ur )?(pin|otp|password|bvn|nin|card number|cvv|code)', 'fraud'),
  ('\m(double your money|guaranteed (returns?|profit)|investment returns? daily)\M', 'fraud'),
  ('\m(gift ?cards?|western union|moneygram)\M.*\m(pay|send|buy)\M', 'fraud'),
  ('\m(pay|send|transfer)\M.*\m(outside|off) (the )?(app|schatz|schatzpay)\M', 'fraud'),
  ('\m(recovery agent|account (will be )?(blocked|suspended) unless)\M', 'fraud')
on conflict (pattern) do nothing;

create or replace function public._sp_safety_rules(p_text text)
returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(distinct r.category), '{}')
    from public.safety_rules r
   where coalesce(p_text, '') ~* r.pattern;
$$;
revoke all on function public._sp_safety_rules(text) from public, anon, authenticated;

------------------------------------------------------------------------
-- 4. HIDE / FLAG HELPERS
------------------------------------------------------------------------
create or replace function public._sp_safety_hide(p_source text, p_ref uuid, p_field text, p_hide boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_source = 'support_message' then
    update public.support_messages set hidden_at = case when p_hide then coalesce(hidden_at, now()) end where id = p_ref;
  elsif p_source = 'inbox_message' then
    update public.merchant_admin_messages set hidden_at = case when p_hide then coalesce(hidden_at, now()) end where id = p_ref;
  elsif p_source = 'merchant_profile' then
    update public.merchants
       set safety_hidden = case when p_hide
                                then (select array_agg(distinct x) from unnest(safety_hidden || array[p_field]) x)
                                else array_remove(safety_hidden, p_field) end
     where id = p_ref;
  elsif p_source = 'payment_description' then
    update public.sp_payments set description_hidden = p_hide where id = p_ref;
  end if;
end $$;
revoke all on function public._sp_safety_hide(text, uuid, text, boolean) from public, anon, authenticated;

create or replace function public._sp_safety_flag(p_source text, p_ref uuid, p_field text, p_merchant uuid,
  p_user uuid, p_detector text, p_reasons text[], p_excerpt text, p_bucket text, p_file text, p_hide boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.safety_flags (source, ref_id, field, merchant_id, user_id, detector, reasons,
                                   excerpt, bucket, file_path, status)
  values (p_source, p_ref, coalesce(p_field, ''), p_merchant, p_user, p_detector, coalesce(p_reasons, '{}'),
          left(p_excerpt, 600), p_bucket, p_file, case when p_hide then 'hidden' else 'flagged' end)
  on conflict (source, ref_id, field) where status in ('hidden', 'flagged')
  do update set reasons = (select array_agg(distinct x) from unnest(safety_flags.reasons || excluded.reasons) x),
                detector = case when safety_flags.detector = excluded.detector then safety_flags.detector else 'ai' end;
end $$;
revoke all on function public._sp_safety_flag(text, uuid, text, uuid, uuid, text, text[], text, text, text, boolean)
  from public, anon, authenticated;

-- Ask the edge function to run the AI check (after the row is saved).
create or replace function public._sp_safety_scan(p_table text, p_id uuid, p_fields text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(
    url := 'https://hkcykdxiinvmepxebdsm.supabase.co/functions/v1/schatzpay/safety/scan',
    body := jsonb_build_object('table', p_table, 'id', p_id, 'fields', to_jsonb(coalesce(p_fields, '{}'::text[]))),
    headers := '{"Content-Type": "application/json"}'::jsonb,
    timeout_milliseconds := 15000);
exception when others then
  null; -- never block the user's action
end $$;
revoke all on function public._sp_safety_scan(text, uuid, text[]) from public, anon, authenticated;

------------------------------------------------------------------------
-- 5. TRIGGERS
------------------------------------------------------------------------
-- Support messages.
create or replace function public._sp_safety_support_msg()
returns trigger language plpgsql security definer set search_path = public as $$
declare hits text[];
begin
  if tg_op = 'INSERT' and new.sender in ('customer', 'agent', 'ai') then
    hits := public._sp_safety_rules(new.body);
    if cardinality(hits) > 0 then
      new.hidden_at := now();
      perform public._sp_safety_flag('support_message', new.id, '', new.merchant_id,
        case when new.sender = 'agent' then new.agent_id else new.customer_id end,
        'rules', hits, new.body, null, null, true);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists sp_safety_support_msg on public.support_messages;
create trigger sp_safety_support_msg before insert on public.support_messages
  for each row execute function public._sp_safety_support_msg();

create or replace function public._sp_safety_support_msg_scan()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.sender in ('customer', 'agent', 'ai') then
    perform public._sp_safety_scan('support_messages', new.id, '{}');
  end if;
  return null;
end $$;
drop trigger if exists sp_safety_support_msg_scan on public.support_messages;
create trigger sp_safety_support_msg_scan after insert on public.support_messages
  for each row execute function public._sp_safety_support_msg_scan();

-- Merchant <-> SchatzPay inbox (merchant side only).
create or replace function public._sp_safety_inbox_msg()
returns trigger language plpgsql security definer set search_path = public as $$
declare hits text[];
begin
  if new.sender = 'merchant' then
    hits := public._sp_safety_rules(new.body);
    if cardinality(hits) > 0 then
      new.hidden_at := now();
      perform public._sp_safety_flag('inbox_message', new.id, '', new.merchant_id, new.sender_id,
        'rules', hits, new.body, null, null, true);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists sp_safety_inbox_msg on public.merchant_admin_messages;
create trigger sp_safety_inbox_msg before insert on public.merchant_admin_messages
  for each row execute function public._sp_safety_inbox_msg();

create or replace function public._sp_safety_inbox_msg_scan()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.sender = 'merchant' then
    perform public._sp_safety_scan('merchant_admin_messages', new.id, '{}');
  end if;
  return null;
end $$;
drop trigger if exists sp_safety_inbox_msg_scan on public.merchant_admin_messages;
create trigger sp_safety_inbox_msg_scan after insert on public.merchant_admin_messages
  for each row execute function public._sp_safety_inbox_msg_scan();

-- Merchant profile text, AI notes and KYC documents.
create or replace function public._sp_safety_merchant()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  f text; v_new text; v_old text; hits text[];
  v_changed text[] := '{}';
  v_text text[] := array['business_name', 'description', 'support_notes', 'website', 'category'];
  v_files text[] := array['logo_url', 'doc_certificate', 'doc_tax_certificate', 'doc_address_proof'];
  j_new jsonb := to_jsonb(new);
  j_old jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
begin
  foreach f in array v_text || v_files loop
    v_new := j_new->>f; v_old := j_old->>f;
    if v_new is distinct from v_old and coalesce(v_new, '') <> '' then
      v_changed := v_changed || f;
    end if;
  end loop;
  if cardinality(v_changed) = 0 then return new; end if;

  foreach f in array v_changed loop
    if f = any (v_text) then
      -- Changed text is checked again from scratch.
      new.safety_hidden := array_remove(new.safety_hidden, f);
      hits := public._sp_safety_rules(j_new->>f);
      if cardinality(hits) > 0 then
        new.safety_hidden := new.safety_hidden || f;
        perform public._sp_safety_flag('merchant_profile', new.id, f, new.id, auth.uid(),
          'rules', hits, j_new->>f, null, null, true);
      end if;
    end if;
  end loop;
  perform public._sp_safety_scan('merchants', new.id, v_changed);
  return new;
end $$;
drop trigger if exists sp_safety_merchant on public.merchants;
create trigger sp_safety_merchant before insert or update on public.merchants
  for each row execute function public._sp_safety_merchant();

create or replace function public._sp_safety_director()
returns trigger language plpgsql security definer set search_path = public as $$
declare f text; v_changed text[] := '{}';
  j_new jsonb := to_jsonb(new);
  j_old jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
begin
  foreach f in array array['id_document', 'selfie', 'signature'] loop
    if (j_new->>f) is distinct from (j_old->>f) and coalesce(j_new->>f, '') <> '' then
      v_changed := v_changed || f;
    end if;
  end loop;
  if cardinality(v_changed) > 0 then
    perform public._sp_safety_scan('merchant_directors', new.id, v_changed);
  end if;
  return null;
end $$;
drop trigger if exists sp_safety_director on public.merchant_directors;
create trigger sp_safety_director after insert or update on public.merchant_directors
  for each row execute function public._sp_safety_director();

-- Payment descriptions (rules + AI) and fraud patterns on paid payments.
create or replace function public._sp_safety_payment()
returns trigger language plpgsql security definer set search_path = public as $$
declare hits text[];
begin
  if new.description is distinct from (case when tg_op = 'UPDATE' then old.description end)
     and coalesce(new.description, '') <> '' then
    new.description_hidden := false;
    hits := public._sp_safety_rules(new.description);
    if cardinality(hits) > 0 then
      new.description_hidden := true;
      perform public._sp_safety_flag('payment_description', new.id, '', new.merchant_id, null,
        'rules', hits, new.description, null, null, true);
    end if;
    perform public._sp_safety_scan('sp_payments', new.id, array['description']);
  end if;
  return new;
end $$;
drop trigger if exists sp_safety_payment on public.sp_payments;
create trigger sp_safety_payment before insert or update of description on public.sp_payments
  for each row execute function public._sp_safety_payment();

create or replace function public._sp_safety_fraud()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  n int; v_total numeric; m record;
begin
  select id, created_at, verified into m from public.merchants where id = new.merchant_id;

  if new.status = 'success' and old.status is distinct from 'success' then
    -- 1. One payer, many payments in 10 minutes.
    if new.payer_user_id is not null then
      select count(*) into n from public.sp_payments
       where payer_user_id = new.payer_user_id and status = 'success'
         and paid_at > now() - interval '10 minutes';
      if n >= 5 then
        perform public._sp_safety_flag('payment_fraud', new.id, 'velocity', new.merchant_id, new.payer_user_id,
          'rules', array['Same customer paid ' || n || ' times in 10 minutes'], new.reference, null, null, false);
      end if;
      -- 2. A team member paying their own business.
      if exists (select 1 from public.merchant_members mm
                  where mm.merchant_id = new.merchant_id and mm.user_id = new.payer_user_id) then
        perform public._sp_safety_flag('payment_fraud', new.id, 'self_payment', new.merchant_id, new.payer_user_id,
          'rules', array['A team member paid their own business'], new.reference, null, null, false);
      end if;
    end if;
    -- 3. Large payment to an unverified business.
    if new.amount_ngn >= 5000000 and not coalesce(m.verified, false) then
      perform public._sp_safety_flag('payment_fraud', new.id, 'large_unverified', new.merchant_id, new.payer_user_id,
        'rules', array['Large payment (₦' || to_char(new.amount_ngn, 'FM999,999,999,990') || ') to an unverified business'],
        new.reference, null, null, false);
    end if;
    -- 4. New business taking a lot of money on day one or two.
    if m.created_at > now() - interval '48 hours' then
      select coalesce(sum(amount_ngn), 0) into v_total from public.sp_payments
       where merchant_id = new.merchant_id and status = 'success' and paid_at > now() - interval '24 hours';
      if v_total >= 2000000 then
        perform public._sp_safety_flag('payment_fraud', new.id, 'new_business_volume', new.merchant_id, null,
          'rules', array['New business took ₦' || to_char(v_total, 'FM999,999,999,990') || ' in 24 hours'],
          new.reference, null, null, false);
      end if;
    end if;
  end if;

  -- 5. Many refunds in one hour.
  if new.status in ('refunded', 'partially_refunded') and old.status is distinct from new.status then
    select count(*) into n from public.sp_payments
     where merchant_id = new.merchant_id and status in ('refunded', 'partially_refunded')
       and created_at > now() - interval '7 days' and paid_at > now() - interval '1 hour';
    if n >= 5 then
      perform public._sp_safety_flag('payment_fraud', new.id, 'refund_burst', new.merchant_id, null,
        'rules', array[n || ' refunds within an hour'], new.reference, null, null, false);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists sp_safety_fraud on public.sp_payments;
create trigger sp_safety_fraud after update of status on public.sp_payments
  for each row execute function public._sp_safety_fraud();

------------------------------------------------------------------------
-- 6. HIDDEN CONTENT IS NOT SHOWN (the sender still sees their own)
------------------------------------------------------------------------
drop policy if exists support_messages_safety on public.support_messages;
create policy support_messages_safety on public.support_messages
  as restrictive for select to authenticated using (
    hidden_at is null
    or (sender = 'customer' and customer_id = auth.uid())
    or (sender = 'agent' and agent_id = auth.uid())
    or public.sp_admin_has(array['support']));

drop policy if exists merchant_admin_messages_safety on public.merchant_admin_messages;
create policy merchant_admin_messages_safety on public.merchant_admin_messages
  as restrictive for select to authenticated using (
    hidden_at is null or sender_id = auth.uid() or public.sp_admin_has(array['support']));

-- Chat list previews skip hidden messages.
do $$
declare r record; src text;
begin
  for r in
    select p.oid, pg_get_functiondef(p.oid) as def
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prokind = 'f'
       and pg_get_functiondef(p.oid) ~ 'from public\.support_messages (x|m)\M'
       and p.proname not like '\_sp\_safety%'
  loop
    src := r.def;
    src := regexp_replace(src, 'from public\.support_messages x\M',
             'from (select * from public.support_messages where hidden_at is null) x', 'g');
    src := regexp_replace(src, 'from public\.support_messages m\M',
             'from (select * from public.support_messages where hidden_at is null) m', 'g');
    execute src;
  end loop;
end $$;

-- In-app payment card: no hidden description, no hidden business name.
drop function if exists public.sp_my_approvals();
create function public.sp_my_approvals()
returns table (id uuid, kind text, code text, expires_at timestamptz, created_at timestamptz,
               payment_id uuid, amount_ngn numeric, fee_ngn numeric, description text,
               merchant_name text, merchant_verified boolean, merchant_logo text,
               amount numeric, currency text)
language sql stable security definer set search_path = public as $$
  select a.id, a.kind, a.code, a.expires_at, a.created_at, p.id, p.amount_ngn, p.fee_ngn,
         case when p.description_hidden then null else p.description end,
         case when 'business_name' = any (m.safety_hidden) then 'Merchant' else m.business_name end,
         m.verified,
         case when 'logo_url' = any (m.safety_hidden) then null else m.logo_url end,
         coalesce(p.amount, p.amount_ngn), p.currency
    from public.sp_approvals a
    join public.sp_payments p on p.id = a.payment_id
    join public.merchants m on m.id = p.merchant_id
   where a.user_id = auth.uid() and a.status = 'pending' and a.expires_at > now()
     and p.status = 'pending'
   order by a.created_at desc
   limit 5;
$$;
revoke all on function public.sp_my_approvals() from public, anon;
grant execute on function public.sp_my_approvals() to authenticated;

------------------------------------------------------------------------
-- 7. AI RESULTS (edge function, service role only)
------------------------------------------------------------------------
create or replace function public.sp_safety_report(p_source text, p_ref uuid, p_field text, p_merchant uuid,
  p_user uuid, p_reasons text[], p_excerpt text, p_bucket text, p_file text)
returns void language plpgsql security definer set search_path = public as $$
declare v_hide boolean := p_source not in ('payment_fraud');
begin
  perform public._sp_safety_flag(p_source, p_ref, p_field, p_merchant, p_user, 'ai', p_reasons,
                                 p_excerpt, p_bucket, p_file, v_hide);
  if v_hide then perform public._sp_safety_hide(p_source, p_ref, p_field, true); end if;
end $$;
revoke all on function public.sp_safety_report(text, uuid, text, uuid, uuid, text[], text, text, text)
  from public, anon, authenticated;
grant execute on function public.sp_safety_report(text, uuid, text, uuid, uuid, text[], text, text, text)
  to service_role;

------------------------------------------------------------------------
-- 8. ADMIN (Main or Support)
------------------------------------------------------------------------
create or replace function public.sp_admin_flags(p_status text default 'open')
returns table (id uuid, source text, ref_id uuid, field text, merchant_id uuid, merchant_name text,
               merchant_status text, user_name text, detector text, reasons text[], excerpt text,
               bucket text, file_path text, status text, created_at timestamptz, decided_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
  return query
  select f.id, f.source, f.ref_id, f.field, f.merchant_id, m.business_name, m.status,
         coalesce(p.full_name, p.username), f.detector, f.reasons, f.excerpt, f.bucket, f.file_path,
         f.status, f.created_at, f.decided_at
    from public.safety_flags f
    left join public.merchants m on m.id = f.merchant_id
    left join public.profiles p on p.id = f.user_id
   where case when p_status = 'open' then f.status in ('hidden', 'flagged')
              else f.status in ('restored', 'deleted') end
   order by f.created_at desc
   limit 300;
end $$;
revoke all on function public.sp_admin_flags(text) from public, anon;
grant execute on function public.sp_admin_flags(text) to authenticated;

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
    if f.source = 'support_message' then
      delete from public.support_messages where id = f.ref_id;
    elsif f.source = 'inbox_message' then
      delete from public.merchant_admin_messages where id = f.ref_id;
    elsif f.source = 'merchant_profile' and f.field in ('description', 'support_notes', 'website', 'category', 'logo_url') then
      execute format('update public.merchants set %I = null, safety_hidden = array_remove(safety_hidden, %L) where id = $1',
                     f.field, f.field) using f.ref_id;
    elsif f.source = 'payment_description' then
      update public.sp_payments set description = null, description_hidden = false where id = f.ref_id;
    end if;
    -- Business names, KYC files and fraud flags stay as they are (close the flag only).
    update public.safety_flags set status = 'deleted', decided_by = auth.uid(), decided_at = now() where id = f.id;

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

-- Admins can open flagged files (signed URLs come from storage policies).
create or replace function public._sp_flag_file_ok(p_bucket text, p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.sp_admin_has(array['support'])
     and exists (select 1 from public.safety_flags f where f.bucket = p_bucket and f.file_path = p_name);
$$;
grant execute on function public._sp_flag_file_ok(text, text) to authenticated;
drop policy if exists safety_flag_files_read on storage.objects;
create policy safety_flag_files_read on storage.objects
  for select to authenticated
  using (bucket_id in ('support-files', 'merchant-kyc') and public._sp_flag_file_ok(bucket_id, name));

------------------------------------------------------------------------
-- 9. LIVE UPDATES
------------------------------------------------------------------------
do $$ begin
  alter publication supabase_realtime add table public.safety_flags;
exception when others then null; end $$;

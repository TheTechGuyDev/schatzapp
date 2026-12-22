-- 076: SchatzPay merchant payment accounts (MP numbers), people linked to
-- an account, the Customer Support on/off switch, and paying an account
-- from SchatzApp. Safe to run more than once.

------------------------------------------------------------------------
-- 1. CUSTOMER SUPPORT ON / OFF
------------------------------------------------------------------------
alter table public.merchants add column if not exists support_enabled boolean not null default true;
alter table public.merchants add column if not exists account_limit int not null default 8;

-- Owner (or Director/Manager) turns support on or off. Turning it off
-- closes open chats and clears them from every customer's chat list.
create or replace function public.sp_set_support_enabled(p_merchant uuid, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can change this';
  end if;
  update public.merchants set support_enabled = coalesce(p_on, true), updated_at = now()
   where id = p_merchant;
  if not coalesce(p_on, true) then
    update public.support_cases set status = 'closed', closed_at = now(), updated_at = now(),
           assigned_to = null
     where merchant_id = p_merchant and status in ('ai', 'waiting', 'answering', 'pending');
    insert into public.support_hidden_threads (customer_id, merchant_id, hidden_at)
    select distinct c.customer_id, p_merchant, now()
      from public.support_cases c where c.merchant_id = p_merchant
    on conflict (customer_id, merchant_id) do update set hidden_at = now();
  end if;
  perform public._sp_audit(p_merchant, case when p_on then 'support_on' else 'support_off' end, '{}'::jsonb);
  return jsonb_build_object('success', true, 'support_enabled', coalesce(p_on, true));
end $$;
revoke all on function public.sp_set_support_enabled(uuid, boolean) from public, anon;
grant execute on function public.sp_set_support_enabled(uuid, boolean) to authenticated;

-- Search and open by username skip businesses with support off.
create or replace function public.sp_support_search(p_q text)
returns table (id uuid, name text, username text, logo_url text, verified boolean, category text)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified, m.category
    from public.merchants m
   where m.status = 'approved' and m.support_enabled
     and char_length(btrim(coalesce(p_q, ''))) >= 2
     and (m.support_username ilike replace(btrim(p_q), '@', '') || '%'
          or m.business_name ilike '%' || btrim(p_q) || '%')
   order by (lower(m.support_username) = lower(replace(btrim(p_q), '@', ''))) desc,
            m.verified desc, m.business_name
   limit 20;
$$;
revoke all on function public.sp_support_search(text) from public, anon;
grant execute on function public.sp_support_search(text) to authenticated;

create or replace function public.sp_support_merchant(p_username text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'id', m.id, 'name', m.business_name, 'username', m.support_username,
           'logo_url', m.logo_url, 'verified', m.verified,
           'description', m.description, 'category', m.category)
    from public.merchants m
   where lower(m.support_username) = lower(btrim(coalesce(p_username, '')))
     and m.status = 'approved' and m.support_enabled;
$$;
revoke all on function public.sp_support_merchant(text) from public;
grant execute on function public.sp_support_merchant(text) to anon, authenticated;

-- No new messages while support is off.
create or replace function public._sp_support_on_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.sender = 'customer' and exists (
       select 1 from public.merchants where id = new.merchant_id and not support_enabled) then
    raise exception 'This business is not taking support chats right now';
  end if;
  return new;
end $$;
drop trigger if exists support_on_guard on public.support_messages;
create trigger support_on_guard before insert on public.support_messages
  for each row execute function public._sp_support_on_guard();

-- Customer chat list: businesses with support off are not listed.
create or replace function public.sp_support_my_threads()
returns table (merchant_id uuid, name text, username text, logo_url text, verified boolean,
               last_body text, last_sender text, last_at timestamptz, open_status text,
               unread bigint)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified,
         lm.body, lm.sender, lm.created_at,
         (select c.status from public.support_cases c
           where c.merchant_id = m.id and c.customer_id = auth.uid()
             and c.status in ('ai', 'waiting', 'answering', 'pending') limit 1),
         (select count(*) from public.support_messages x
           where x.merchant_id = m.id and x.customer_id = auth.uid()
             and x.sender in ('ai', 'agent')
             and x.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
             and (h.hidden_at is null or x.created_at > h.hidden_at))
    from public.merchants m
    join lateral (select x.body, x.sender, x.created_at from public.support_messages x
                   where x.merchant_id = m.id and x.customer_id = auth.uid()
                   order by x.created_at desc limit 1) lm on true
    left join public.support_hidden_threads h
      on h.customer_id = auth.uid() and h.merchant_id = m.id
    left join public.support_customer_reads r
      on r.customer_id = auth.uid() and r.merchant_id = m.id
   where m.support_enabled
     and (h.hidden_at is null or lm.created_at > h.hidden_at)
   order by lm.created_at desc
   limit 50;
$$;
revoke all on function public.sp_support_my_threads() from public, anon;
grant execute on function public.sp_support_my_threads() to authenticated;

------------------------------------------------------------------------
-- 2. MERCHANT PAYMENT ACCOUNTS: MP + 6 counting digits + 4 digits
--    MP0000007391, MP0000017391 ... MP9999997391, MP0000007392 ... MP9999999999
------------------------------------------------------------------------
create sequence if not exists public.sp_account_seq minvalue 0 start 0;

create table if not exists public.sp_merchant_accounts (
  id             uuid primary key default gen_random_uuid(),
  merchant_id    uuid not null references public.merchants(id) on delete cascade,
  account_number text not null unique check (account_number ~ '^MP[0-9]{10}$'),
  alias          text check (alias is null or char_length(alias) <= 80),
  status         text not null default 'active' check (status in ('active', 'suspended')),
  created_by     uuid,
  created_at     timestamptz not null default now()
);
create index if not exists sp_merchant_accounts_merchant_idx
  on public.sp_merchant_accounts (merchant_id, created_at);
alter table public.sp_merchant_accounts enable row level security;
drop policy if exists sp_merchant_accounts_team_read on public.sp_merchant_accounts;
create policy sp_merchant_accounts_team_read on public.sp_merchant_accounts
  for select to authenticated using (public.sp_is_member(merchant_id));

create table if not exists public.sp_account_links (
  account_id uuid not null references public.sp_merchant_accounts(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  added_by   uuid,
  created_at timestamptz not null default now(),
  primary key (account_id, user_id)
);
alter table public.sp_account_links enable row level security;

create table if not exists public.sp_account_limit_requests (
  id          uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  requested   int not null check (requested between 1 and 100),
  reason      text not null check (char_length(reason) between 5 and 1000),
  eligible    boolean not null default false,
  status      text not null default 'pending' check (status in ('pending', 'approved', 'declined')),
  admin_note  text,
  decided_by  uuid,
  decided_at  timestamptz,
  created_at  timestamptz not null default now()
);
alter table public.sp_account_limit_requests enable row level security;

alter table public.sp_payments add column if not exists account_id uuid
  references public.sp_merchant_accounts(id) on delete set null;
create index if not exists sp_payments_account_idx on public.sp_payments (account_id, created_at desc);

-- Next number from the sequence. Never reused: the sequence only goes up.
create or replace function public._sp_next_account_number()
returns text language plpgsql security definer set search_path = public as $$
declare n bigint; tail bigint;
begin
  n := nextval('public.sp_account_seq');
  tail := 7391 + n / 1000000;
  if tail > 9999 then raise exception 'No account numbers left'; end if;
  return 'MP' || lpad((n % 1000000)::text, 6, '0') || tail::text;
end $$;
revoke all on function public._sp_next_account_number() from public, anon, authenticated;

create or replace function public._sp_clean_alias(p text)
returns text language plpgsql immutable as $$
declare a text := nullif(regexp_replace(btrim(coalesce(p, '')), '\s+', ' ', 'g'), '');
begin
  if a is not null and array_length(string_to_array(a, ' '), 1) > 8 then
    raise exception 'Alias can be 8 words at most';
  end if;
  return a;
end $$;

-- Generate one account (verified, approved businesses only).
create or replace function public.sp_generate_account(p_merchant uuid, p_alias text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.merchants; used int; a public.sp_merchant_accounts;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner can generate accounts';
  end if;
  select * into m from public.merchants where id = p_merchant for update;
  if m.status <> 'approved' or not m.verified then
    raise exception 'Only verified businesses can generate accounts';
  end if;
  select count(*) into used from public.sp_merchant_accounts where merchant_id = p_merchant;
  if used >= m.account_limit then
    raise exception 'You have used all % accounts. Ask SchatzPay Admin for more.', m.account_limit;
  end if;
  insert into public.sp_merchant_accounts (merchant_id, account_number, alias, created_by)
  values (p_merchant, public._sp_next_account_number(), public._sp_clean_alias(p_alias), auth.uid())
  returning * into a;
  perform public._sp_audit(p_merchant, 'account_generated',
    jsonb_build_object('account', a.account_number, 'alias', a.alias));
  return jsonb_build_object('success', true, 'id', a.id, 'account_number', a.account_number);
end $$;
revoke all on function public.sp_generate_account(uuid, text) from public, anon;
grant execute on function public.sp_generate_account(uuid, text) to authenticated;

create or replace function public.sp_set_account_alias(p_account uuid, p_alias text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts;
begin
  select * into a from public.sp_merchant_accounts where id = p_account;
  if not found or not public.sp_is_member(a.merchant_id, array['owner']) then
    raise exception 'Account not found';
  end if;
  update public.sp_merchant_accounts set alias = public._sp_clean_alias(p_alias) where id = a.id;
  perform public._sp_audit(a.merchant_id, 'account_alias',
    jsonb_build_object('account', a.account_number, 'alias', public._sp_clean_alias(p_alias)));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_set_account_alias(uuid, text) from public, anon;
grant execute on function public.sp_set_account_alias(uuid, text) to authenticated;

-- Dashboard list with totals (€ received = Schatz paid / 100).
create or replace function public.sp_accounts(p_merchant uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.merchants;
begin
  if not public.sp_is_member(p_merchant) then raise exception 'Not allowed'; end if;
  select * into m from public.merchants where id = p_merchant;
  return jsonb_build_object(
    'limit', m.account_limit,
    'business_name', m.business_name,
    'verified', m.verified and m.status = 'approved',
    'pending_request', exists (select 1 from public.sp_account_limit_requests
                                where merchant_id = p_merchant and status = 'pending'),
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'account_number', a.account_number, 'alias', a.alias,
               'status', a.status, 'created_at', a.created_at,
               'received_eur', coalesce((select round(sum(p.amount_sfz) / 100.0, 2)
                                           from public.sp_payments p
                                          where p.account_id = a.id and p.status in
                                                ('success', 'partially_refunded')), 0),
               'payments', (select count(*) from public.sp_payments p
                             where p.account_id = a.id and p.status in ('success', 'partially_refunded')),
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

-- Link a SchatzApp user (Schatz account number or @username), max 8.
create or replace function public.sp_link_person(p_account uuid, p_who text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts; u uuid; w text := btrim(coalesce(p_who, ''));
begin
  select * into a from public.sp_merchant_accounts where id = p_account;
  if not found or not public.sp_is_member(a.merchant_id, array['owner']) then
    raise exception 'Account not found';
  end if;
  u := public._sp_user_by_account(w);
  if u is null then
    select id into u from public.profiles
     where lower(username) = lower(regexp_replace(w, '^@', '')) limit 1;
  end if;
  if u is null then raise exception 'No SchatzApp user found with that account number or username'; end if;
  if (select count(*) from public.sp_account_links where account_id = a.id) >= 8 then
    raise exception 'An account can have 8 linked people at most';
  end if;
  insert into public.sp_account_links (account_id, user_id, added_by)
  values (a.id, u, auth.uid()) on conflict do nothing;
  perform public._sp_audit(a.merchant_id, 'account_link_added',
    jsonb_build_object('account', a.account_number, 'user_id', u));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_link_person(uuid, text) from public, anon;
grant execute on function public.sp_link_person(uuid, text) to authenticated;

create or replace function public.sp_unlink_person(p_account uuid, p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts;
begin
  select * into a from public.sp_merchant_accounts where id = p_account;
  if not found or not public.sp_is_member(a.merchant_id, array['owner']) then
    raise exception 'Account not found';
  end if;
  delete from public.sp_account_links where account_id = a.id and user_id = p_user;
  perform public._sp_audit(a.merchant_id, 'account_link_removed',
    jsonb_build_object('account', a.account_number, 'user_id', p_user));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_unlink_person(uuid, uuid) from public, anon;
grant execute on function public.sp_unlink_person(uuid, uuid) to authenticated;

-- Ask Admin for more accounts. "eligible" records the €1,000 rule:
-- all current accounts active and each has received at least €1,000.
create or replace function public.sp_request_more_accounts(p_merchant uuid, p_count int, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.merchants; ok boolean;
begin
  if not public.sp_is_member(p_merchant, array['owner']) then raise exception 'Only the owner can ask'; end if;
  select * into m from public.merchants where id = p_merchant;
  if exists (select 1 from public.sp_account_limit_requests
              where merchant_id = p_merchant and status = 'pending') then
    raise exception 'You already have a request waiting for Admin';
  end if;
  select count(*) >= m.account_limit
         and bool_and(a.status = 'active'
                      and coalesce((select sum(p.amount_sfz) / 100.0 from public.sp_payments p
                                     where p.account_id = a.id
                                       and p.status in ('success', 'partially_refunded')), 0) >= 1000)
    into ok
    from public.sp_merchant_accounts a where a.merchant_id = p_merchant;
  insert into public.sp_account_limit_requests (merchant_id, requested, reason, eligible)
  values (p_merchant, greatest(1, least(coalesce(p_count, 1), 100)), btrim(coalesce(p_reason, '')),
          coalesce(ok, false));
  perform public._sp_audit(p_merchant, 'account_limit_requested',
    jsonb_build_object('count', p_count, 'eligible', coalesce(ok, false)));
  return jsonb_build_object('success', true, 'eligible', coalesce(ok, false));
end $$;
revoke all on function public.sp_request_more_accounts(uuid, int, text) from public, anon;
grant execute on function public.sp_request_more_accounts(uuid, int, text) to authenticated;

------------------------------------------------------------------------
-- 3. ADMIN
------------------------------------------------------------------------
create or replace function public.sp_admin_account_requests(p_status text default 'pending')
returns table (id uuid, merchant_id uuid, merchant_name text, account_limit int, accounts bigint,
               requested int, reason text, eligible boolean, status text, admin_note text,
               created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  return query
  select r.id, r.merchant_id, m.business_name, m.account_limit,
         (select count(*) from public.sp_merchant_accounts a where a.merchant_id = m.id),
         r.requested, r.reason, r.eligible, r.status, r.admin_note, r.created_at
    from public.sp_account_limit_requests r join public.merchants m on m.id = r.merchant_id
   where (p_status = 'all' or r.status = p_status)
   order by r.created_at desc limit 200;
end $$;
revoke all on function public.sp_admin_account_requests(text) from public, anon;
grant execute on function public.sp_admin_account_requests(text) to authenticated;

create or replace function public.sp_admin_decide_account_request(p_id uuid, p_approve boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.sp_account_limit_requests;
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  select * into r from public.sp_account_limit_requests where id = p_id for update;
  if not found or r.status <> 'pending' then raise exception 'Request not found'; end if;
  update public.sp_account_limit_requests
     set status = case when p_approve then 'approved' else 'declined' end,
         admin_note = nullif(btrim(coalesce(p_note, '')), ''), decided_by = auth.uid(), decided_at = now()
   where id = r.id;
  if p_approve then
    update public.merchants set account_limit = account_limit + r.requested where id = r.merchant_id;
  end if;
  perform public._sp_audit(r.merchant_id,
    case when p_approve then 'account_limit_approved' else 'account_limit_declined' end,
    jsonb_build_object('count', r.requested, 'note', p_note));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_decide_account_request(uuid, boolean, text) from public, anon;
grant execute on function public.sp_admin_decide_account_request(uuid, boolean, text) to authenticated;

create or replace function public.sp_admin_accounts(p_q text default '')
returns table (id uuid, account_number text, alias text, status text, merchant_id uuid,
               merchant_name text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  return query
  select a.id, a.account_number, a.alias, a.status, m.id, m.business_name, a.created_at
    from public.sp_merchant_accounts a join public.merchants m on m.id = a.merchant_id
   where btrim(coalesce(p_q, '')) = ''
      or a.account_number ilike '%' || btrim(p_q) || '%'
      or m.business_name ilike '%' || btrim(p_q) || '%'
      or coalesce(a.alias, '') ilike '%' || btrim(p_q) || '%'
   order by a.created_at desc limit 300;
end $$;
revoke all on function public.sp_admin_accounts(text) from public, anon;
grant execute on function public.sp_admin_accounts(text) to authenticated;

-- Suspend or reactivate. History is never deleted.
create or replace function public.sp_admin_set_account_status(p_account uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.sp_merchant_accounts;
begin
  if not public.sp_admin_has(array['reviewer']) then raise exception 'Not allowed'; end if;
  if p_status not in ('active', 'suspended') then raise exception 'Bad status'; end if;
  update public.sp_merchant_accounts set status = p_status where id = p_account returning * into a;
  if not found then raise exception 'Account not found'; end if;
  perform public._sp_audit(a.merchant_id, 'account_' || p_status,
    jsonb_build_object('account', a.account_number));
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_admin_set_account_status(uuid, text) from public, anon;
grant execute on function public.sp_admin_set_account_status(uuid, text) to authenticated;

------------------------------------------------------------------------
-- 4. SCHATZAPP: look up an account, linked people's history
------------------------------------------------------------------------
create or replace function public.sp_account_lookup(p_number text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'account_id', a.id, 'account_number', a.account_number, 'alias', a.alias,
           'merchant_id', m.id, 'name', m.business_name, 'verified', m.verified,
           'logo_url', m.logo_url)
    from public.sp_merchant_accounts a join public.merchants m on m.id = a.merchant_id
   where a.account_number = upper(regexp_replace(coalesce(p_number, ''), '\s', '', 'g'))
     and a.status = 'active' and m.status = 'approved';
$$;
revoke all on function public.sp_account_lookup(text) from public, anon;
grant execute on function public.sp_account_lookup(text) to authenticated;

create or replace function public.sp_my_linked_accounts()
returns table (account_id uuid, account_number text, alias text, merchant_name text, status text)
language sql stable security definer set search_path = public as $$
  select a.id, a.account_number, a.alias, m.business_name, a.status
    from public.sp_account_links l
    join public.sp_merchant_accounts a on a.id = l.account_id
    join public.merchants m on m.id = a.merchant_id
   where l.user_id = auth.uid()
   order by m.business_name, a.account_number;
$$;
revoke all on function public.sp_my_linked_accounts() from public, anon;
grant execute on function public.sp_my_linked_accounts() to authenticated;

-- Linked people see the last 2 months only (records are kept).
create or replace function public.sp_linked_account_payments(p_account uuid)
returns table (id uuid, sp_reference text, amount numeric, currency text, amount_sfz numeric,
               status text, payer_name text, paid_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.sp_account_links
                  where account_id = p_account and user_id = auth.uid()) then
    raise exception 'Not allowed';
  end if;
  return query
  select p.id, p.sp_reference, coalesce(p.amount, p.amount_ngn), p.currency, p.amount_sfz,
         p.status, coalesce(split_part(pr.full_name, ' ', 1), pr.username, 'Customer'),
         p.paid_at, p.created_at
    from public.sp_payments p
    left join public.profiles pr on pr.id = p.payer_user_id
   where p.account_id = p_account
     and p.status in ('success', 'refunded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) > now() - interval '2 months'
   order by coalesce(p.paid_at, p.created_at) desc limit 300;
end $$;
revoke all on function public.sp_linked_account_payments(uuid) from public, anon;
grant execute on function public.sp_linked_account_payments(uuid) to authenticated;

-- Approvals now carry the account number and alias for the pay sheet.
drop function if exists public.sp_my_approvals();
create function public.sp_my_approvals()
returns table (id uuid, kind text, code text, expires_at timestamptz, created_at timestamptz,
               payment_id uuid, amount_ngn numeric, fee_ngn numeric, description text,
               merchant_name text, merchant_verified boolean, merchant_logo text,
               amount numeric, currency text, account_number text, account_alias text)
language sql stable security definer set search_path = public as $$
  select a.id, a.kind, a.code, a.expires_at, a.created_at, p.id, p.amount_ngn, p.fee_ngn,
         case when p.description_hidden then null else p.description end,
         case when 'business_name' = any (m.safety_hidden) then 'Merchant' else m.business_name end,
         m.verified,
         case when 'logo_url' = any (m.safety_hidden) then null else m.logo_url end,
         coalesce(p.amount, p.amount_ngn), p.currency, ac.account_number, ac.alias
    from public.sp_approvals a
    join public.sp_payments p on p.id = a.payment_id
    join public.merchants m on m.id = p.merchant_id
    left join public.sp_merchant_accounts ac on ac.id = p.account_id
   where a.user_id = auth.uid() and a.status = 'pending' and a.expires_at > now()
     and p.status = 'pending'
   order by a.created_at desc
   limit 5;
$$;
revoke all on function public.sp_my_approvals() from public, anon;
grant execute on function public.sp_my_approvals() to authenticated;

notify pgrst, 'reload schema';

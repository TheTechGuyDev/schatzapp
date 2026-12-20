-- 069: One wallet per real email address, and merchant logos on wallet transactions.
-- "name+anything@x.com" is the same inbox as "name@x.com", and Gmail also
-- ignores dots ("n.a.m.e@gmail.com"). These aliases count as the same email:
--  * wallet_email_key(e): the address everything is compared by
--  * wallet_email_taken(email, user): used by the wallet-email-otp function
--  * trigger on wallets: stores the email without the +part and refuses an
--    email whose key another wallet already has.

create or replace function public.wallet_email_key(p_email text)
returns text
language sql
immutable
as $$
  select case
    when p_email is null or position('@' in p_email) = 0 then lower(trim(coalesce(p_email, '')))
    else (
      with parts as (
        select lower(split_part(trim(p_email), '@', 1)) as local_part,
               lower(split_part(trim(p_email), '@', 2)) as domain_part
      ), base as (
        select split_part(local_part, '+', 1) as local_part, domain_part from parts
      )
      select case
        when domain_part in ('gmail.com', 'googlemail.com')
          then replace(local_part, '.', '') || '@gmail.com'
        else local_part || '@' || domain_part
      end
      from base
    )
  end
$$;

-- Finds other wallets with the same key fast.
create index if not exists wallets_email_key_idx
  on public.wallets (public.wallet_email_key(email));

create or replace function public.wallet_email_taken(p_email text, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.wallets w
     where w.email is not null
       and public.wallet_email_key(w.email) = public.wallet_email_key(p_email)
       and w.user_id is distinct from p_user
  )
$$;

revoke all on function public.wallet_email_taken(text, uuid) from public, anon, authenticated;
grant execute on function public.wallet_email_taken(text, uuid) to service_role;

create or replace function public._wallet_email_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_local text;
  v_domain text;
begin
  if new.email is null or btrim(new.email) = '' then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.email is not distinct from old.email then
    return new;
  end if;
  -- Save without the +part: "name+1@x.com" is stored as "name@x.com".
  v_local := split_part(lower(split_part(btrim(new.email), '@', 1)), '+', 1);
  v_domain := lower(split_part(btrim(new.email), '@', 2));
  if v_local = '' or v_domain = '' then
    raise exception 'Enter a valid email address' using errcode = '22023';
  end if;
  new.email := v_local || '@' || v_domain;
  if exists (
    select 1 from public.wallets w
     where w.email is not null
       and public.wallet_email_key(w.email) = public.wallet_email_key(new.email)
       and w.user_id is distinct from new.user_id
  ) then
    raise exception 'This email is already used by another wallet. Use a different email.'
      using errcode = '23505';
  end if;
  return new;
end;
$$;

drop trigger if exists wallet_email_guard on public.wallets;
create trigger wallet_email_guard
  before insert or update of email on public.wallets
  for each row execute function public._wallet_email_guard();

-- ---------------------------------------------------------------------------
-- Merchant logo on wallet transactions (SchatzPay payments, refunds, payouts).
-- Logos sit in a public bucket, so only the logo URL is returned.
create or replace function public.merchant_logo_lookup(p_payment uuid, p_name text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select nullif(trim(m.logo_url), '')
       from public.sp_payments p
       join public.merchants m on m.id = p.merchant_id
      where p_payment is not null and p.id = p_payment
      limit 1),
    (select nullif(trim(m.logo_url), '')
       from public.merchants m
      where p_name is not null and m.business_name = p_name
        and coalesce(trim(m.logo_url), '') <> ''
      order by m.verified desc nulls last
      limit 1)
  )
$$;

revoke all on function public.merchant_logo_lookup(uuid, text) from public, anon;
grant execute on function public.merchant_logo_lookup(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Unread badge on business support chats in the SchatzApp chat list.
-- Counts replies from the business's AI or its staff that the customer has
-- not seen. The app marks the chat read when it is opened and when it closes.
create table if not exists public.support_customer_reads (
  customer_id uuid not null references auth.users(id) on delete cascade,
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  read_at     timestamptz not null default now(),
  primary key (customer_id, merchant_id)
);
alter table public.support_customer_reads enable row level security;
-- No policies: only the functions below read or write it.

-- Existing chats start with no badge.
insert into public.support_customer_reads (customer_id, merchant_id, read_at)
select distinct customer_id, merchant_id, now() from public.support_messages
on conflict (customer_id, merchant_id) do nothing;

create or replace function public.sp_support_mark_read(p_merchant uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or p_merchant is null then
    return;
  end if;
  insert into public.support_customer_reads (customer_id, merchant_id, read_at)
  values (auth.uid(), p_merchant, now())
  on conflict (customer_id, merchant_id) do update set read_at = now();
end;
$$;
revoke all on function public.sp_support_mark_read(uuid) from public, anon;
grant execute on function public.sp_support_mark_read(uuid) to authenticated;

-- Same as 056, plus the unread count (new last column).
drop function if exists public.sp_support_my_threads();
create function public.sp_support_my_threads()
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
   where h.hidden_at is null or lm.created_at > h.hidden_at
   order by lm.created_at desc
   limit 50;
$$;
revoke all on function public.sp_support_my_threads() from public, anon;
grant execute on function public.sp_support_my_threads() to authenticated;

-- 052 SchatzPay customer support
-- Customers chat with a merchant's support from SchatzApp. The AI answers
-- first; a human agent (Customer support role, or the owner / a Director)
-- can take over.
--
-- Case statuses:
--   ai         AI is answering
--   waiting    customer asked for a human  -> dashboard "Active Customers"
--   answering  an agent accepted it        -> that agent's "Answering"
--   pending    parked for any agent        -> "Pending"
--   resolved   finished by an agent        -> "Resolved" (24 h on the dashboard)
--   closed     closed by a timer (10 min customer silence / 48 h pending)
--
-- Customers always keep their messages. After 24 hours resolved/closed cases
-- disappear from the dashboard (hidden_at), not from the customer's chat.
-- Every change goes through the functions below; nobody writes the tables
-- directly. Safe to run more than once.

------------------------------------------------------------------------
-- 1. MERCHANT SUPPORT USERNAME AND AI NOTES
------------------------------------------------------------------------
alter table public.merchants add column if not exists support_username text;
alter table public.merchants add column if not exists support_notes text;
create unique index if not exists merchants_support_username_key
  on public.merchants (lower(support_username));
alter table public.merchants drop constraint if exists merchants_support_username_check;
alter table public.merchants add constraint merchants_support_username_check
  check (support_username is null or support_username ~ '^[a-z0-9_]{3,30}$');
alter table public.merchants drop constraint if exists merchants_support_notes_check;
alter table public.merchants add constraint merchants_support_notes_check
  check (support_notes is null or char_length(support_notes) <= 6000);

-- A unique username from the business name: "Vast Agency" -> vastagency
create or replace function public._sp_new_username(p_name text, p_self uuid default null)
returns text language plpgsql security definer set search_path = public as $$
declare base text; cand text; n int := 0;
begin
  base := left(regexp_replace(lower(coalesce(p_name, '')), '[^a-z0-9]', '', 'g'), 24);
  if char_length(base) < 3 then base := 'shop' || base; end if;
  cand := base;
  while exists (select 1 from public.merchants
                 where lower(support_username) = cand and (p_self is null or id <> p_self)) loop
    n := n + 1;
    cand := base || n::text;
  end loop;
  return cand;
end $$;
revoke all on function public._sp_new_username(text, uuid) from public, anon, authenticated;

create or replace function public._sp_merchant_username()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.support_username is null or new.support_username = '' then
    new.support_username := public._sp_new_username(new.business_name, new.id);
  else
    new.support_username := lower(new.support_username);
  end if;
  return new;
end $$;
drop trigger if exists sp_merchant_username on public.merchants;
create trigger sp_merchant_username before insert or update of support_username on public.merchants
  for each row execute function public._sp_merchant_username();

-- Existing merchants get one now.
do $$
declare r record;
begin
  for r in select id, business_name from public.merchants
            where support_username is null order by created_at loop
    update public.merchants
       set support_username = public._sp_new_username(r.business_name, r.id)
     where id = r.id;
  end loop;
end $$;

-- Owner / Director: change the username or the AI notes.
create or replace function public.sp_support_settings(p_merchant uuid, p_username text, p_notes text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u text := lower(btrim(coalesce(p_username, '')));
begin
  if not public.sp_is_member(p_merchant, array['owner']) then
    raise exception 'Only the owner or a Director can change support settings';
  end if;
  if u !~ '^[a-z0-9_]{3,30}$' then
    raise exception 'Username: 3 to 30 letters, numbers or _';
  end if;
  if exists (select 1 from public.merchants where lower(support_username) = u and id <> p_merchant) then
    raise exception 'That username is taken';
  end if;
  update public.merchants
     set support_username = u,
         support_notes = nullif(left(btrim(coalesce(p_notes, '')), 6000), ''),
         updated_at = now()
   where id = p_merchant;
  return jsonb_build_object('success', true, 'username', u);
end $$;
revoke all on function public.sp_support_settings(uuid, text, text) from public, anon;
grant execute on function public.sp_support_settings(uuid, text, text) to authenticated;

------------------------------------------------------------------------
-- 2. TABLES
------------------------------------------------------------------------
create table if not exists public.support_cases (
  id               uuid primary key default gen_random_uuid(),
  case_no          text not null unique,
  merchant_id      uuid not null references public.merchants(id) on delete cascade,
  customer_id      uuid not null references auth.users(id) on delete cascade,
  status           text not null default 'ai'
                   check (status in ('ai', 'waiting', 'answering', 'pending', 'resolved', 'closed')),
  assigned_to      uuid references auth.users(id) on delete set null,
  assigned_at      timestamptz,
  requested_at     timestamptz,
  resolved_by      uuid references auth.users(id) on delete set null,
  resolved_at      timestamptz,
  closed_at        timestamptz,
  close_reason     text,
  last_customer_at timestamptz,
  last_staff_at    timestamptz,
  hidden_at        timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
-- One open case per customer per merchant.
create unique index if not exists support_cases_one_open
  on public.support_cases (merchant_id, customer_id)
  where status in ('ai', 'waiting', 'answering', 'pending');
create index if not exists support_cases_merchant_status
  on public.support_cases (merchant_id, status, requested_at);
alter table public.support_cases enable row level security;

create table if not exists public.support_messages (
  id          uuid primary key default gen_random_uuid(),
  case_id     uuid not null references public.support_cases(id) on delete cascade,
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  sender      text not null check (sender in ('customer', 'ai', 'agent', 'system')),
  agent_id    uuid references auth.users(id) on delete set null,
  agent_name  text,
  body        text not null check (char_length(body) between 1 and 4000),
  created_at  timestamptz not null default now()
);
create index if not exists support_messages_case on public.support_messages (case_id, created_at);
create index if not exists support_messages_thread
  on public.support_messages (merchant_id, customer_id, created_at);
alter table public.support_messages enable row level security;

------------------------------------------------------------------------
-- 3. NAMES
------------------------------------------------------------------------
-- Legal first name from the verified wallet (falls back to the profile).
create or replace function public._sp_first_name(p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce(
    (select nullif(initcap(btrim(k.first_name::text)), '')
       from public.kyc_submissions k
      where k.user_id = p_user
      order by (lower(coalesce(k.status::text, '')) in ('verified', 'approved')) desc,
               coalesce(k.reviewed_at, k.submitted_at, k.created_at) desc nulls last
      limit 1),
    (select nullif(split_part(btrim(coalesce(p.full_name, p.username, '')), ' ', 1), '')
       from public.profiles p where p.id = p_user),
    'Agent');
$$;
revoke all on function public._sp_first_name(uuid) from public, anon, authenticated;

-- Merchant-side label: John, John 1, John 2 ... (customers only see "John").
create or replace function public.sp_agent_label(p_merchant uuid, p_user uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare me text; n int;
begin
  if p_user is null then return null; end if;
  me := public._sp_first_name(p_user);
  select count(*) into n
    from public.merchant_members m
   where m.merchant_id = p_merchant
     and m.user_id <> p_user
     and lower(public._sp_first_name(m.user_id)) = lower(me)
     and (m.created_at, m.user_id::text) <
         (select mm.created_at, mm.user_id::text from public.merchant_members mm
           where mm.merchant_id = p_merchant and mm.user_id = p_user);
  return case when coalesce(n, 0) = 0 then me else me || ' ' || n::text end;
end $$;
revoke all on function public.sp_agent_label(uuid, uuid) from public, anon;
grant execute on function public.sp_agent_label(uuid, uuid) to authenticated;

------------------------------------------------------------------------
-- 4. WHO SEES WHAT
------------------------------------------------------------------------
-- Owner and Directors see everything (not hidden). Customer support agents
-- see the queue, Pending, the Resolved list, and their own Answering cases.
-- Only the owner and Directors can read the messages of finished cases.
create or replace function public._sp_case_visible(c public.support_cases, p_messages boolean)
returns boolean language sql stable security definer set search_path = public as $$
  select c.customer_id = auth.uid()
      or (c.hidden_at is null and (
            public.sp_is_member(c.merchant_id, array['owner'])
         or (public.sp_is_member(c.merchant_id, array['support'])
             and (c.assigned_to = auth.uid()
                  or c.status in ('waiting', 'pending')
                  or (not p_messages and c.status in ('resolved', 'closed'))))));
$$;
revoke all on function public._sp_case_visible(public.support_cases, boolean) from public, anon;
grant execute on function public._sp_case_visible(public.support_cases, boolean) to authenticated;

drop policy if exists support_cases_read on public.support_cases;
create policy support_cases_read on public.support_cases
  for select to authenticated using (public._sp_case_visible(support_cases, false));

drop policy if exists support_messages_read on public.support_messages;
create policy support_messages_read on public.support_messages
  for select to authenticated using (
    customer_id = auth.uid()
    or exists (select 1 from public.support_cases c
                where c.id = case_id and public._sp_case_visible(c, true)));

grant select on public.support_cases, public.support_messages to authenticated;
grant all on public.support_cases, public.support_messages to service_role;

------------------------------------------------------------------------
-- 5. TIMERS
------------------------------------------------------------------------
create or replace function public.sp_support_sweep()
returns void language plpgsql security definer set search_path = public as $$
begin
  -- 10 minutes with no customer reply while the AI or an agent is talking.
  with gone as (
    update public.support_cases
       set status = 'closed', closed_at = now(), assigned_to = null, updated_at = now(),
           close_reason = 'No reply from the customer for 10 minutes'
     where status in ('ai', 'answering')
       and last_staff_at is not null
       and last_staff_at > coalesce(last_customer_at, 'epoch'::timestamptz)
       and last_staff_at < now() - interval '10 minutes'
    returning id, merchant_id, customer_id)
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  select id, merchant_id, customer_id, 'system',
         'This chat was closed because there was no reply for 10 minutes. Send a message any time to start again.'
    from gone;

  -- Pending for 48 hours with no new customer message.
  with gone as (
    update public.support_cases
       set status = 'closed', closed_at = now(), assigned_to = null, updated_at = now(),
           close_reason = 'No reply from the customer for 48 hours'
     where status = 'pending'
       and coalesce(last_customer_at, created_at) < now() - interval '48 hours'
    returning id, merchant_id, customer_id)
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  select id, merchant_id, customer_id, 'system',
         'This case was closed after 48 hours without a reply. Send a message any time to start again.'
    from gone;

  -- Finished cases leave the dashboard after 24 hours (the customer keeps them).
  update public.support_cases
     set hidden_at = now()
   where status in ('resolved', 'closed') and hidden_at is null
     and coalesce(resolved_at, closed_at, updated_at) < now() - interval '24 hours';
end $$;
revoke all on function public.sp_support_sweep() from public, anon;
grant execute on function public.sp_support_sweep() to authenticated, service_role;

-- Run the timers every minute when pg_cron is switched on.
-- (They also run whenever someone opens or uses support.)
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'schatzpay-support-sweep';
    perform cron.schedule('schatzpay-support-sweep', '* * * * *', 'select public.sp_support_sweep()');
  end if;
exception when others then
  raise notice 'pg_cron not scheduled: %', sqlerrm;
end $$;

------------------------------------------------------------------------
-- 6. CUSTOMER SIDE (SchatzApp)
------------------------------------------------------------------------
-- A merchant's public support profile, by username (approved merchants).
create or replace function public.sp_support_merchant(p_username text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'id', m.id, 'name', m.business_name, 'username', m.support_username,
           'logo_url', m.logo_url, 'verified', m.verified,
           'description', m.description, 'category', m.category)
    from public.merchants m
   where lower(m.support_username) = lower(btrim(coalesce(p_username, '')))
     and m.status = 'approved';
$$;
revoke all on function public.sp_support_merchant(text) from public;
grant execute on function public.sp_support_merchant(text) to anon, authenticated;

-- Search approved merchants by username or name.
create or replace function public.sp_support_search(p_q text)
returns table (id uuid, name text, username text, logo_url text, verified boolean, category text)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified, m.category
    from public.merchants m
   where m.status = 'approved'
     and char_length(btrim(coalesce(p_q, ''))) >= 2
     and (m.support_username ilike replace(btrim(p_q), '@', '') || '%'
          or m.business_name ilike '%' || btrim(p_q) || '%')
   order by (lower(m.support_username) = lower(replace(btrim(p_q), '@', ''))) desc,
            m.verified desc, m.business_name
   limit 20;
$$;
revoke all on function public.sp_support_search(text) from public, anon;
grant execute on function public.sp_support_search(text) to authenticated;

create or replace function public._sp_new_case_no()
returns text language plpgsql as $$
declare c text;
begin
  loop
    c := 'CS-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 8));
    exit when not exists (select 1 from public.support_cases where case_no = c);
  end loop;
  return c;
end $$;

-- Customer sends a message. Opens a new case when none is open.
create or replace function public.sp_support_send(p_merchant uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases; b text := btrim(coalesce(p_body, ''));
begin
  if me is null then raise exception 'Please sign in'; end if;
  if b = '' then raise exception 'Type a message'; end if;
  if char_length(b) > 4000 then raise exception 'Message is too long'; end if;
  if not exists (select 1 from public.merchants where id = p_merchant and status = 'approved') then
    raise exception 'This business is not taking support chats right now';
  end if;
  if exists (select 1 from public.merchant_blocked_customers
              where merchant_id = p_merchant and user_id = me) then
    raise exception 'You cannot contact this business';
  end if;
  perform public.sp_support_sweep();

  select * into c from public.support_cases
   where merchant_id = p_merchant and customer_id = me
     and status in ('ai', 'waiting', 'answering', 'pending')
   for update;
  if not found then
    insert into public.support_cases (case_no, merchant_id, customer_id, status)
    values (public._sp_new_case_no(), p_merchant, me, 'ai')
    returning * into c;
  end if;

  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  values (c.id, p_merchant, me, 'customer', b);
  update public.support_cases
     set last_customer_at = now(), updated_at = now()
   where id = c.id;
  return jsonb_build_object('success', true, 'case_id', c.id, 'case_no', c.case_no,
                            'status', c.status, 'ai_should_reply', c.status = 'ai');
end $$;
revoke all on function public.sp_support_send(uuid, text) from public, anon;
grant execute on function public.sp_support_send(uuid, text) to authenticated;

-- Customer asks for a human.
create or replace function public.sp_support_request_human(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.support_cases;
begin
  update public.support_cases
     set status = 'waiting', requested_at = now(), updated_at = now()
   where id = p_case and customer_id = auth.uid() and status = 'ai'
  returning * into c;
  if not found then return jsonb_build_object('success', false); end if;
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  values (c.id, c.merchant_id, c.customer_id, 'system',
          'You''re in the queue. A member of the team will join shortly.');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_request_human(uuid) from public, anon;
grant execute on function public.sp_support_request_human(uuid) to authenticated;

-- The AI's reply (schatzpay edge function only).
create or replace function public.sp_support_ai_reply(p_case uuid, p_body text, p_handoff boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.support_cases;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.status <> 'ai' then
    return jsonb_build_object('success', false, 'status', c.status);
  end if;
  if btrim(coalesce(p_body, '')) <> '' then
    insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
    values (c.id, c.merchant_id, c.customer_id, 'ai', left(btrim(p_body), 4000));
  end if;
  if p_handoff then
    update public.support_cases
       set status = 'waiting', requested_at = now(), last_staff_at = now(), updated_at = now()
     where id = c.id;
    insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
    values (c.id, c.merchant_id, c.customer_id, 'system',
            'You''re in the queue. A member of the team will join shortly.');
  else
    update public.support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
  end if;
  return jsonb_build_object('success', true, 'handoff', p_handoff);
end $$;
revoke all on function public.sp_support_ai_reply(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.sp_support_ai_reply(uuid, text, boolean) to service_role;

------------------------------------------------------------------------
-- 7. AGENT SIDE (merchant dashboard)
------------------------------------------------------------------------
-- Accept from Active Customers or Pending. Only one agent can win.
create or replace function public.sp_support_accept(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases; first text;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found then raise exception 'Case not found'; end if;
  if not public.sp_is_member(c.merchant_id, array['support']) then
    raise exception 'You are not on this support team';
  end if;
  if c.status not in ('waiting', 'pending') or c.hidden_at is not null then
    raise exception 'Another agent has already taken this case';
  end if;
  update public.support_cases
     set status = 'answering', assigned_to = me, assigned_at = now(),
         last_staff_at = null, updated_at = now()
   where id = c.id;
  first := public._sp_first_name(me);
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, agent_id, agent_name, body)
  values (c.id, c.merchant_id, c.customer_id, 'system', me, first,
          first || ' has joined the conversation and will assist you.');
  return jsonb_build_object('success', true, 'case_id', c.id);
end $$;
revoke all on function public.sp_support_accept(uuid) from public, anon;
grant execute on function public.sp_support_accept(uuid) to authenticated;

create or replace function public.sp_support_reply(p_case uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases; b text := btrim(coalesce(p_body, ''));
begin
  if b = '' then raise exception 'Type a message'; end if;
  if char_length(b) > 4000 then raise exception 'Message is too long'; end if;
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.assigned_to is distinct from me or c.status <> 'answering' then
    raise exception 'This case is not assigned to you';
  end if;
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, agent_id, agent_name, body)
  values (c.id, c.merchant_id, c.customer_id, 'agent', me, public._sp_first_name(me), b);
  update public.support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_reply(uuid, text) from public, anon;
grant execute on function public.sp_support_reply(uuid, text) to authenticated;

create or replace function public.sp_support_to_pending(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.status <> 'answering'
     or not (c.assigned_to = me or public.sp_is_member(c.merchant_id, array['owner'])) then
    raise exception 'This case is not assigned to you';
  end if;
  update public.support_cases
     set status = 'pending', assigned_to = null, assigned_at = null, updated_at = now(),
         last_customer_at = coalesce(last_customer_at, now())
   where id = c.id;
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  values (c.id, c.merchant_id, c.customer_id, 'system',
          'Your case is still open. The team will get back to you here.');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_to_pending(uuid) from public, anon;
grant execute on function public.sp_support_to_pending(uuid) to authenticated;

create or replace function public.sp_support_resolve(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.status <> 'answering'
     or not (c.assigned_to = me or public.sp_is_member(c.merchant_id, array['owner'])) then
    raise exception 'This case is not assigned to you';
  end if;
  update public.support_cases
     set status = 'resolved', resolved_by = coalesce(c.assigned_to, me), resolved_at = now(),
         assigned_to = null, updated_at = now()
   where id = c.id;
  insert into public.support_messages (case_id, merchant_id, customer_id, sender, body)
  values (c.id, c.merchant_id, c.customer_id, 'system',
          'This conversation has been resolved. Case ID: ' || c.case_no ||
          '. Send a message any time if you need more help.');
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_resolve(uuid) from public, anon;
grant execute on function public.sp_support_resolve(uuid) to authenticated;

-- Dashboard list for one tab: active | answering | pending | resolved.
create or replace function public.sp_support_cases(p_merchant uuid, p_tab text)
returns table (id uuid, case_no text, status text, customer_name text, agent_label text,
               last_body text, last_sender text, last_at timestamptz, requested_at timestamptz,
               resolved_at timestamptz, created_at timestamptz, mine boolean)
language plpgsql security definer set search_path = public as $$
declare boss boolean; agent boolean;
begin
  boss := public.sp_is_member(p_merchant, array['owner']);
  agent := public.sp_is_member(p_merchant, array['support']);
  if not agent then raise exception 'You are not on this support team'; end if;
  perform public.sp_support_sweep();
  return query
  select c.id, c.case_no, c.status,
         coalesce(split_part(btrim(coalesce(p.full_name, p.username, '')), ' ', 1), 'Customer'),
         public.sp_agent_label(c.merchant_id, coalesce(c.assigned_to, c.resolved_by)),
         lm.body, lm.sender, coalesce(lm.created_at, c.created_at),
         c.requested_at, coalesce(c.resolved_at, c.closed_at), c.created_at,
         c.assigned_to = auth.uid()
    from public.support_cases c
    left join public.profiles p on p.id = c.customer_id
    left join lateral (select m.body, m.sender, m.created_at from public.support_messages m
                        where m.case_id = c.id order by m.created_at desc limit 1) lm on true
   where c.merchant_id = p_merchant and c.hidden_at is null
     and case p_tab
           when 'active' then c.status = 'waiting'
           when 'answering' then c.status = 'answering' and (c.assigned_to = auth.uid() or boss)
           when 'pending' then c.status = 'pending'
           when 'resolved' then c.status in ('resolved', 'closed')
           else false end
   order by case when p_tab in ('active', 'pending') then coalesce(c.requested_at, c.created_at) end asc nulls last,
            coalesce(lm.created_at, c.created_at) desc;
end $$;
revoke all on function public.sp_support_cases(uuid, text) from public, anon;
grant execute on function public.sp_support_cases(uuid, text) to authenticated;

------------------------------------------------------------------------
-- 8. LIVE UPDATES
------------------------------------------------------------------------
do $$
begin
  begin
    alter publication supabase_realtime add table public.support_cases;
  exception when duplicate_object then null; end;
  begin
    alter publication supabase_realtime add table public.support_messages;
  exception when duplicate_object then null; end;
end $$;

notify pgrst, 'reload schema';

select business_name, support_username from public.merchants order by created_at;

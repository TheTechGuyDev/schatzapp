-- 065: SchatzPay inbox (badges, files, 10-minute close), up to 6 businesses
-- per owner, SchatzApp support chat (AI first, then an agent), blocked words
-- in usernames, and wallet email codes. Safe to run more than once.
-- Run this BEFORE SchatzApp Admin migration 020.

------------------------------------------------------------------------
-- 1. SCHATZPAY INBOX: unread badges
------------------------------------------------------------------------
-- Merchant side: unread replies from SchatzPay (assistant or a person).
create or replace function public.sp_inbox_unread(p_merchant uuid)
returns int language sql stable security definer set search_path = public as $$
  select case when public.sp_is_member(p_merchant, array['owner', 'director', 'manager'])
    then (select count(*)::int from public.merchant_admin_messages
           where merchant_id = p_merchant and sender in ('admin', 'ai') and read_at is null)
    else 0 end;
$$;
revoke all on function public.sp_inbox_unread(uuid) from public, anon;
grant execute on function public.sp_inbox_unread(uuid) to authenticated;

-- Admin side: chats with unread merchant messages.
create or replace function public.sp_admin_inbox_unread()
returns int language sql stable security definer set search_path = public as $$
  select case when public.sp_admin_has(array['support'])
    then (select count(distinct merchant_id)::int from public.merchant_admin_messages
           where sender = 'merchant' and read_at is null)
    else 0 end;
$$;
revoke all on function public.sp_admin_inbox_unread() from public, anon;
grant execute on function public.sp_admin_inbox_unread() to authenticated;

------------------------------------------------------------------------
-- 2. SCHATZPAY INBOX: files once a person has joined
------------------------------------------------------------------------
alter table public.merchant_admin_messages add column if not exists file_path text;
alter table public.merchant_admin_messages add column if not exists file_name text;
alter table public.merchant_admin_messages add column if not exists file_mime text;
alter table public.merchant_admin_messages add column if not exists file_size bigint;

insert into storage.buckets (id, name, public, file_size_limit)
values ('merchant-inbox-files', 'merchant-inbox-files', false, 10485760)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

create or replace function public._sp_inbox_file_ok(p_name text, p_write boolean)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare mid uuid; st text;
begin
  begin
    mid := split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  if public.sp_admin_has(array['support']) then return true; end if;
  if not public.sp_is_member(mid, array['owner', 'director', 'manager']) then return false; end if;
  if not p_write then return true; end if;
  select status into st from public.merchant_admin_threads where merchant_id = mid;
  return st = 'answering';
end $$;
grant execute on function public._sp_inbox_file_ok(text, boolean) to authenticated;

drop policy if exists merchant_inbox_files_insert on storage.objects;
create policy merchant_inbox_files_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'merchant-inbox-files' and public._sp_inbox_file_ok(name, true));
drop policy if exists merchant_inbox_files_read on storage.objects;
create policy merchant_inbox_files_read on storage.objects
  for select to authenticated
  using (bucket_id = 'merchant-inbox-files' and public._sp_inbox_file_ok(name, false));

-- Send a file: the merchant (only while a person is answering) or the team.
create or replace function public.sp_inbox_send_file(p_merchant uuid, p_path text, p_name text,
                                                      p_mime text, p_size bigint, p_as_admin boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); t public.merchant_admin_threads; nm text;
begin
  if split_part(coalesce(p_path, ''), '/', 1) <> p_merchant::text then raise exception 'Bad file'; end if;
  if coalesce(p_size, 0) > 10485760 then raise exception 'File is too large (max 10 MB)'; end if;
  nm := left(coalesce(nullif(btrim(p_name), ''), 'File'), 200);
  select * into t from public.merchant_admin_threads where merchant_id = p_merchant;
  if p_as_admin then
    if not public.sp_admin_has(array['support']) then raise exception 'Not allowed'; end if;
    if t.merchant_id is null or t.status <> 'answering' or t.assigned_to is distinct from me then
      perform public.sp_admin_inbox_accept(p_merchant);
    end if;
    insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body,
                                                file_path, file_name, file_mime, file_size)
    values (p_merchant, 'admin', me, public._sp_first_name(me), '📎 ' || nm,
            p_path, nm, left(coalesce(p_mime, ''), 100), p_size);
    update public.merchant_admin_threads set last_admin_at = now(), updated_at = now()
     where merchant_id = p_merchant;
  else
    if not public.sp_is_member(p_merchant, array['owner', 'director', 'manager']) then
      raise exception 'Not allowed';
    end if;
    if t.status is distinct from 'answering' then
      raise exception 'Files can be sent once a member of the SchatzPay team has joined';
    end if;
    insert into public.merchant_admin_messages (merchant_id, sender, sender_id, sender_name, body,
                                                file_path, file_name, file_mime, file_size)
    values (p_merchant, 'merchant', me,
            coalesce((select coalesce(full_name, username) from public.profiles where id = me), 'Merchant'),
            '📎 ' || nm, p_path, nm, left(coalesce(p_mime, ''), 100), p_size);
    update public.merchant_admin_threads set last_merchant_at = now(), updated_at = now()
     where merchant_id = p_merchant;
  end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_inbox_send_file(uuid, text, text, text, bigint, boolean) from public, anon;
grant execute on function public.sp_inbox_send_file(uuid, text, text, text, bigint, boolean) to authenticated;

------------------------------------------------------------------------
-- 3. UP TO 6 BUSINESSES PER OWNER
------------------------------------------------------------------------
alter table public.merchants drop constraint if exists merchants_owner_id_key;
drop index if exists public.merchants_owner_id_key;
create index if not exists merchants_owner_idx on public.merchants (owner_id);

create or replace function public.sp_register_merchant(
  p_business_name text, p_email text, p_phone text, p_website text,
  p_category text, p_address text, p_description text, p_logo_url text
) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); mid uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;
  if not public.sp_owner_has_plan(me) then
    raise exception 'Subscribe to the Merchant plan in SchatzApp first';
  end if;
  perform pg_advisory_xact_lock(hashtext('sp_register_' || me::text));
  if (select count(*) from public.merchants where owner_id = me) >= 6 then
    raise exception 'You can have up to 6 businesses';
  end if;
  insert into public.merchants (owner_id, business_name, business_email, business_phone,
                                website, category, address, description, logo_url)
  values (me, trim(p_business_name), p_email, p_phone, p_website, p_category,
          p_address, p_description, p_logo_url)
  returning id into mid;
  insert into public.merchant_members (merchant_id, user_id, role, added_by)
  values (mid, me, 'owner', me);
  insert into public.merchant_webhooks (merchant_id, signing_secret)
  values (mid, 'whsec_' || encode(extensions.gen_random_bytes(24), 'hex'));
  return mid;
end; $$;
revoke all on function public.sp_register_merchant(text,text,text,text,text,text,text,text) from public, anon;
grant execute on function public.sp_register_merchant(text,text,text,text,text,text,text,text) to authenticated;

------------------------------------------------------------------------
-- 4. SCHATZAPP SUPPORT CHAT (users <-> SchatzApp team)
------------------------------------------------------------------------
-- Statuses: ai (assistant answering), waiting (asked for a person),
-- answering (an agent joined), resolved, closed (10 minutes without a reply).
-- Chats are kept for ever. Only a Super Admin can delete one.
create table if not exists public.app_support_ai (
  id         int primary key default 1 check (id = 1),
  enabled    boolean not null default true,
  notes      text not null default '',
  updated_at timestamptz not null default now()
);
insert into public.app_support_ai (id) values (1) on conflict do nothing;
alter table public.app_support_ai enable row level security;
grant all on public.app_support_ai to service_role;

create table if not exists public.app_support_cases (
  id            uuid primary key default gen_random_uuid(),
  case_no       text not null unique,
  user_id       uuid not null references auth.users(id) on delete cascade,
  topic         text,
  status        text not null default 'ai'
                check (status in ('ai', 'waiting', 'answering', 'resolved', 'closed')),
  assigned_to   uuid references auth.users(id) on delete set null,
  assigned_name text,
  requested_at  timestamptz,
  resolved_by   uuid references auth.users(id) on delete set null,
  resolved_at   timestamptz,
  closed_at     timestamptz,
  close_reason  text,
  last_user_at  timestamptz,
  last_staff_at timestamptz,
  staff_read_at timestamptz,
  user_read_at  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create unique index if not exists app_support_one_open
  on public.app_support_cases (user_id) where status in ('ai', 'waiting', 'answering');
create index if not exists app_support_cases_status on public.app_support_cases (status, updated_at desc);
alter table public.app_support_cases enable row level security;

create table if not exists public.app_support_messages (
  id         uuid primary key default gen_random_uuid(),
  case_id    uuid not null references public.app_support_cases(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  sender     text not null check (sender in ('user', 'ai', 'agent', 'system')),
  agent_id   uuid references auth.users(id) on delete set null,
  agent_name text,
  body       text not null check (char_length(body) between 1 and 4000),
  file_path  text,
  file_name  text,
  file_mime  text,
  file_size  bigint,
  created_at timestamptz not null default now()
);
create index if not exists app_support_messages_case on public.app_support_messages (case_id, created_at);
create index if not exists app_support_messages_user on public.app_support_messages (user_id, created_at);
alter table public.app_support_messages enable row level security;

-- Users read their own chats. Admins read through the functions below.
drop policy if exists app_support_cases_own on public.app_support_cases;
create policy app_support_cases_own on public.app_support_cases
  for select to authenticated using (user_id = auth.uid());
drop policy if exists app_support_messages_own on public.app_support_messages;
create policy app_support_messages_own on public.app_support_messages
  for select to authenticated using (user_id = auth.uid());
grant select on public.app_support_cases, public.app_support_messages to authenticated;
grant all on public.app_support_cases, public.app_support_messages to service_role;

do $$
begin
  begin alter publication supabase_realtime add table public.app_support_cases;
  exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.app_support_messages;
  exception when duplicate_object then null; end;
end $$;

create or replace function public._app_case_no()
returns text language sql volatile set search_path = public as $$
  select 'SUP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
$$;

-- The agent's first name (admin accounts first, then the profile).
create or replace function public._app_agent_name(p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce(
    (select nullif(split_part(btrim(full_name), ' ', 1), '') from public.admin_users where user_id = p_user),
    (select nullif(split_part(btrim(coalesce(full_name, username, '')), ' ', 1), '')
       from public.profiles where id = p_user),
    'Agent');
$$;
revoke all on function public._app_agent_name(uuid) from public, anon, authenticated;

-- User sends a message. Opens a new chat when none is open.
create or replace function public.app_support_send(p_body text, p_topic text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b text := btrim(coalesce(p_body, '')); c public.app_support_cases;
  v_ai boolean := coalesce((select enabled from public.app_support_ai where id = 1), true);
begin
  if me is null then raise exception 'Please sign in'; end if;
  if b = '' then raise exception 'Type a message'; end if;
  select * into c from public.app_support_cases
   where user_id = me and status in ('ai', 'waiting', 'answering') for update;
  if not found then
    insert into public.app_support_cases (case_no, user_id, topic, status, requested_at)
    values (public._app_case_no(), me, left(nullif(btrim(coalesce(p_topic, '')), ''), 60),
            case when v_ai then 'ai' else 'waiting' end,
            case when v_ai then null else now() end)
    returning * into c;
    if not v_ai then
      insert into public.app_support_messages (case_id, user_id, sender, body)
      values (c.id, me, 'system', 'Thanks for reaching out. A member of the SchatzApp team will join shortly.');
    end if;
  end if;
  insert into public.app_support_messages (case_id, user_id, sender, body)
  values (c.id, me, 'user', left(b, 4000));
  update public.app_support_cases set last_user_at = now(), updated_at = now(), user_read_at = now()
   where id = c.id;
  return jsonb_build_object('success', true, 'case_id', c.id, 'status', c.status,
                            'ai_should_reply', c.status = 'ai');
end $$;
revoke all on function public.app_support_send(text, text) from public, anon;
grant execute on function public.app_support_send(text, text) to authenticated;

-- User asks for a person.
create or replace function public.app_support_request_human(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update public.app_support_cases set status = 'waiting', requested_at = now(), updated_at = now()
   where id = p_case and user_id = auth.uid() and status = 'ai';
  if found then
    insert into public.app_support_messages (case_id, user_id, sender, body)
    values (p_case, auth.uid(), 'system',
            'You''re in the queue. A member of the SchatzApp team will join shortly.');
  end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.app_support_request_human(uuid) from public, anon;
grant execute on function public.app_support_request_human(uuid) to authenticated;

-- The assistant's reply (edge function only).
create or replace function public.app_support_ai_reply(p_case uuid, p_body text, p_handoff boolean)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases;
begin
  select * into c from public.app_support_cases where id = p_case for update;
  if not found or c.status <> 'ai' then return; end if;
  insert into public.app_support_messages (case_id, user_id, sender, body)
  values (c.id, c.user_id, 'ai', left(p_body, 4000));
  update public.app_support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
  if p_handoff then
    update public.app_support_cases set status = 'waiting', requested_at = now() where id = c.id;
    insert into public.app_support_messages (case_id, user_id, sender, body)
    values (c.id, c.user_id, 'system',
            'You''re in the queue. A member of the SchatzApp team will join shortly.');
  end if;
end $$;
revoke all on function public.app_support_ai_reply(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.app_support_ai_reply(uuid, text, boolean) to service_role;

create or replace function public.app_support_mark_read()
returns void language sql security definer set search_path = public as $$
  update public.app_support_cases set user_read_at = now() where user_id = auth.uid();
$$;
revoke all on function public.app_support_mark_read() from public, anon;
grant execute on function public.app_support_mark_read() to authenticated;

-- Files (images or documents), once an agent has joined.
insert into storage.buckets (id, name, public, file_size_limit)
values ('app-support-files', 'app-support-files', false, 10485760)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

create or replace function public._app_support_file_ok(p_name text, p_write boolean)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare c public.app_support_cases;
begin
  begin
    select * into c from public.app_support_cases where id = split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  if not found then return false; end if;
  if public.admin_has_perm(case when p_write then 'chats.manage' else 'chats.view' end) then return true; end if;
  return c.user_id = auth.uid() and (not p_write or c.status = 'answering');
end $$;
grant execute on function public._app_support_file_ok(text, boolean) to authenticated;

drop policy if exists app_support_files_insert on storage.objects;
create policy app_support_files_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'app-support-files' and public._app_support_file_ok(name, true));
drop policy if exists app_support_files_read on storage.objects;
create policy app_support_files_read on storage.objects
  for select to authenticated
  using (bucket_id = 'app-support-files' and public._app_support_file_ok(name, false));

create or replace function public.app_support_send_file(p_case uuid, p_path text, p_name text,
                                                        p_mime text, p_size bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases; nm text := left(coalesce(nullif(btrim(p_name), ''), 'File'), 200);
begin
  select * into c from public.app_support_cases where id = p_case for update;
  if not found or c.user_id <> auth.uid() then raise exception 'Chat not found'; end if;
  if c.status <> 'answering' then raise exception 'Files can be sent once an agent has joined'; end if;
  if split_part(coalesce(p_path, ''), '/', 1) <> c.id::text then raise exception 'Bad file'; end if;
  if coalesce(p_size, 0) > 10485760 then raise exception 'File is too large (max 10 MB)'; end if;
  insert into public.app_support_messages (case_id, user_id, sender, body, file_path, file_name, file_mime, file_size)
  values (c.id, c.user_id, 'user', '📎 ' || nm, p_path, nm, left(coalesce(p_mime, ''), 100), p_size);
  update public.app_support_cases set last_user_at = now(), updated_at = now() where id = c.id;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.app_support_send_file(uuid, text, text, text, bigint) from public, anon;
grant execute on function public.app_support_send_file(uuid, text, text, text, bigint) to authenticated;

-- ---------- Team side (SchatzApp Admin: "Support Chats") ----------
create or replace function public._app_case_json(c public.app_support_cases)
returns jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(c) || jsonb_build_object(
    'user_name', coalesce(p.full_name, p.username, 'SchatzApp user'),
    'username', p.username,
    'avatar_url', p.avatar_url,
    'phone', p.phone_number,
    'last_body', lm.body,
    'last_sender', lm.sender,
    'last_at', coalesce(lm.created_at, c.created_at),
    'unread', (select count(*) from public.app_support_messages x
                where x.case_id = c.id and x.sender = 'user'
                  and x.created_at > coalesce(c.staff_read_at, 'epoch'::timestamptz)))
    from public.profiles p
    left join lateral (select body, sender, created_at from public.app_support_messages
                        where case_id = c.id order by created_at desc limit 1) lm on true
   where p.id = c.user_id;
$$;
revoke all on function public._app_case_json(public.app_support_cases) from public, anon, authenticated;

create or replace function public.admin_chats_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.admin_require('chats.view');
  return coalesce((select jsonb_agg(public._app_case_json(c) order by c.updated_at desc)
                     from public.app_support_cases c), '[]'::jsonb);
end $$;
revoke all on function public.admin_chats_list() from public, anon;
grant execute on function public.admin_chats_list() to authenticated;

create or replace function public.admin_chat_messages(p_case uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_require('chats.view');
  update public.app_support_cases set staff_read_at = now() where id = p_case;
  return coalesce((select jsonb_agg(to_jsonb(m) order by m.created_at)
                     from public.app_support_messages m where m.case_id = p_case), '[]'::jsonb);
end $$;
revoke all on function public.admin_chat_messages(uuid) from public, anon;
grant execute on function public.admin_chat_messages(uuid) to authenticated;

create or replace function public.admin_chat_accept(p_case uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases; nm text := public._app_agent_name(auth.uid());
begin
  perform public.admin_require('chats.manage');
  select * into c from public.app_support_cases where id = p_case for update;
  if not found then raise exception 'Chat not found'; end if;
  if c.status in ('resolved', 'closed') then
    if exists (select 1 from public.app_support_cases
                where user_id = c.user_id and status in ('ai', 'waiting', 'answering')) then
      raise exception 'This user already has an open chat';
    end if;
  end if;
  update public.app_support_cases
     set status = 'answering', assigned_to = auth.uid(), assigned_name = nm,
         resolved_at = null, closed_at = null, close_reason = null, updated_at = now()
   where id = p_case;
  insert into public.app_support_messages (case_id, user_id, sender, body)
  values (c.id, c.user_id, 'system', nm || ' from SchatzApp has joined the conversation and will assist you.');
end $$;
revoke all on function public.admin_chat_accept(uuid) from public, anon;
grant execute on function public.admin_chat_accept(uuid) to authenticated;

create or replace function public.admin_chat_reply(p_case uuid, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases; b text := btrim(coalesce(p_body, ''));
begin
  perform public.admin_require('chats.manage');
  if b = '' then raise exception 'Type a message'; end if;
  select * into c from public.app_support_cases where id = p_case;
  if not found then raise exception 'Chat not found'; end if;
  if c.status <> 'answering' or c.assigned_to is distinct from auth.uid() then
    perform public.admin_chat_accept(p_case);
  end if;
  insert into public.app_support_messages (case_id, user_id, sender, agent_id, agent_name, body)
  values (c.id, c.user_id, 'agent', auth.uid(), public._app_agent_name(auth.uid()), left(b, 4000));
  update public.app_support_cases set last_staff_at = now(), staff_read_at = now(), updated_at = now()
   where id = c.id;
end $$;
revoke all on function public.admin_chat_reply(uuid, text) from public, anon;
grant execute on function public.admin_chat_reply(uuid, text) to authenticated;

create or replace function public.admin_chat_send_file(p_case uuid, p_path text, p_name text,
                                                      p_mime text, p_size bigint)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases; nm text := left(coalesce(nullif(btrim(p_name), ''), 'File'), 200);
begin
  perform public.admin_require('chats.manage');
  select * into c from public.app_support_cases where id = p_case;
  if not found then raise exception 'Chat not found'; end if;
  if split_part(coalesce(p_path, ''), '/', 1) <> c.id::text then raise exception 'Bad file'; end if;
  if c.status <> 'answering' or c.assigned_to is distinct from auth.uid() then
    perform public.admin_chat_accept(p_case);
  end if;
  insert into public.app_support_messages (case_id, user_id, sender, agent_id, agent_name, body,
                                           file_path, file_name, file_mime, file_size)
  values (c.id, c.user_id, 'agent', auth.uid(), public._app_agent_name(auth.uid()), '📎 ' || nm,
          p_path, nm, left(coalesce(p_mime, ''), 100), p_size);
  update public.app_support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
end $$;
revoke all on function public.admin_chat_send_file(uuid, text, text, text, bigint) from public, anon;
grant execute on function public.admin_chat_send_file(uuid, text, text, text, bigint) to authenticated;

create or replace function public.admin_chat_resolve(p_case uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases;
begin
  perform public.admin_require('chats.manage');
  select * into c from public.app_support_cases where id = p_case for update;
  if not found then raise exception 'Chat not found'; end if;
  update public.app_support_cases
     set status = 'resolved', resolved_by = auth.uid(), resolved_at = now(), updated_at = now()
   where id = p_case;
  insert into public.app_support_messages (case_id, user_id, sender, body)
  values (c.id, c.user_id, 'system',
          'This conversation has been resolved by ' || public._app_agent_name(auth.uid())
          || '. Send a message any time if you need more help.');
end $$;
revoke all on function public.admin_chat_resolve(uuid) from public, anon;
grant execute on function public.admin_chat_resolve(uuid) to authenticated;

-- Super Admin only: delete a chat (messages and files).
create or replace function public.admin_chat_delete(p_case uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.app_support_cases;
begin
  if not public.admin_is_super() then
    raise exception 'Only a Super Admin can delete support chats.' using errcode = '42501';
  end if;
  perform public.admin_need_reason(p_reason);
  select * into c from public.app_support_cases where id = p_case;
  if not found then raise exception 'Chat not found'; end if;
  delete from storage.objects where bucket_id = 'app-support-files' and name like c.id::text || '/%';
  delete from public.app_support_cases where id = p_case;
  perform public.admin_log('Deleted Support Chat', 'Support Chats',
    'Chat ' || c.case_no || ' deleted', p_reason, null, null, c.user_id, c.case_no);
end $$;
revoke all on function public.admin_chat_delete(uuid, text) from public, anon;
grant execute on function public.admin_chat_delete(uuid, text) to authenticated;

create or replace function public.admin_chat_ai_get()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.admin_require('chats.view');
  return (select to_jsonb(a) from public.app_support_ai a where id = 1);
end $$;
revoke all on function public.admin_chat_ai_get() from public, anon;
grant execute on function public.admin_chat_ai_get() to authenticated;

create or replace function public.admin_chat_ai_save(p_enabled boolean, p_notes text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_require('chats.manage');
  update public.app_support_ai set enabled = coalesce(p_enabled, true),
         notes = left(coalesce(p_notes, ''), 8000), updated_at = now() where id = 1;
  perform public.admin_log('Trained Support Assistant', 'Support Chats',
    'Assistant ' || case when p_enabled then 'on' else 'off' end, null);
end $$;
revoke all on function public.admin_chat_ai_save(boolean, text) from public, anon;
grant execute on function public.admin_chat_ai_save(boolean, text) to authenticated;

------------------------------------------------------------------------
-- 5. TIMERS: 10 minutes without a reply closes a chat (every minute)
------------------------------------------------------------------------
create or replace function public.sp_support_sweep()
returns void language plpgsql security definer set search_path = public as $$
begin
  -- Business support: 10 minutes with no customer reply while the AI or an agent is talking.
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

  -- Business support: Pending for 48 hours with no new customer message.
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

  -- Business support: finished cases leave the business dashboard after 24 hours.
  update public.support_cases
     set hidden_at = now()
   where status in ('resolved', 'closed') and hidden_at is null
     and coalesce(resolved_at, closed_at, updated_at) < now() - interval '24 hours';

  -- SchatzPay inbox: a person took over, wrote last, and the merchant has
  -- not replied for 10 minutes.
  with gone as (
    update public.merchant_admin_threads
       set status = 'resolved', updated_at = now()
     where status = 'answering'
       and last_admin_at is not null
       and last_admin_at > coalesce(last_merchant_at, 'epoch'::timestamptz)
       and last_admin_at < now() - interval '10 minutes'
    returning merchant_id)
  insert into public.merchant_admin_messages (merchant_id, sender, sender_name, body)
  select merchant_id, 'system', 'SchatzPay',
         'This chat was closed because there was no reply for 10 minutes. Send a message any time to start again.'
    from gone;

  -- SchatzApp support chat: same 10-minute rule.
  with gone as (
    update public.app_support_cases
       set status = 'closed', closed_at = now(), updated_at = now(),
           close_reason = 'No reply from the user for 10 minutes'
     where status in ('ai', 'answering')
       and last_staff_at is not null
       and last_staff_at > coalesce(last_user_at, 'epoch'::timestamptz)
       and last_staff_at < now() - interval '10 minutes'
    returning id, user_id)
  insert into public.app_support_messages (case_id, user_id, sender, body)
  select id, user_id, 'system',
         'This chat was closed because there was no reply for 10 minutes. Send a message any time to start again.'
    from gone;
end $$;
revoke all on function public.sp_support_sweep() from public, anon;
grant execute on function public.sp_support_sweep() to authenticated, service_role;

do $$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'schatzpay-support-sweep';
  perform cron.schedule('schatzpay-support-sweep', '* * * * *', 'select public.sp_support_sweep()');
exception when others then
  raise notice 'pg_cron not scheduled: %', sqlerrm;
end $$;

------------------------------------------------------------------------
-- 6. USERNAMES: blocked words
------------------------------------------------------------------------
-- Short words are blocked as whole words only (so "Diego" or "Ngozi" are
-- fine); the rest are blocked anywhere in the name.
create or replace function public.username_blocked(p text)
returns boolean language sql immutable as $$
  select lower(coalesce(p, '')) ~ '(admin|support|company|business|schatz|info|charity|government|police|soldier|money|fuck|sexy|death|knife|robbery)'
      or lower(coalesce(p, '')) ~ '(^|[^a-z])(ngo|gun|sex|kill|die|gay)([^a-z]|$)';
$$;
grant execute on function public.username_blocked(text) to anon, authenticated;

create or replace function public._profiles_username_guard()
returns trigger language plpgsql as $$
begin
  if new.username is null or coalesce(auth.role(), '') = 'service_role' then return new; end if;
  if tg_op = 'UPDATE' then
    if new.username is not distinct from old.username then return new; end if;
  end if;
  if public.username_blocked(new.username) then
    raise exception 'This username is not allowed. Please choose another one.' using errcode = '22023';
  end if;
  return new;
end $$;
drop trigger if exists profiles_username_guard on public.profiles;
create trigger profiles_username_guard before insert or update of username on public.profiles
  for each row execute function public._profiles_username_guard();

------------------------------------------------------------------------
-- 7. WALLET EMAIL CODES (sent by the wallet-email-otp edge function)
------------------------------------------------------------------------
create table if not exists public.wallet_email_codes (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  email      text not null,
  code_hash  text not null,
  expires_at timestamptz not null,
  attempts   int not null default 0,
  sent_at    timestamptz not null default now(),
  sends_hour int not null default 1,
  hour_start timestamptz not null default now(),
  verified_at timestamptz
);
alter table public.wallet_email_codes enable row level security;
revoke all on public.wallet_email_codes from anon, authenticated;
grant all on public.wallet_email_codes to service_role;

notify pgrst, 'reload schema';

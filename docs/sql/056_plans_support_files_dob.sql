-- 056 Plans for verified users, delete support chat, support files, DOB fix
-- 1. Plans show for every verified wallet. Age only blocks when a known age
--    is under 18 (verification already means 18+).
-- 2. A customer can delete a business support chat from their chat list.
--    It comes back (with only new messages) when they write again.
-- 3. Files in support chats once an agent has accepted (private bucket
--    'support-files', 10 MB, path <case id>/<file>).
-- 4. Every saved date of birth is rewritten as YYYY-MM-DD.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. PLANS
------------------------------------------------------------------------
create or replace function public.my_plan_eligibility()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f jsonb;
  ok boolean;
begin
  if auth.uid() is null then
    return jsonb_build_object('verified', false, 'adult', false, 'can_subscribe', false);
  end if;
  f := public.user_wallet_facts(auth.uid());
  ok := (f->>'verified')::boolean
        and (f->>'age' is null or (f->>'age')::int >= 18);
  return jsonb_build_object(
    'verified', (f->>'verified')::boolean,
    'adult', coalesce((f->>'age')::int >= 18, (f->>'verified')::boolean),
    'region', f->>'region',
    'can_subscribe', ok
  );
end $$;
revoke all on function public.my_plan_eligibility() from public, anon;
grant execute on function public.my_plan_eligibility() to authenticated;

------------------------------------------------------------------------
-- 2. DELETE A SUPPORT CHAT (customer side only)
------------------------------------------------------------------------
create table if not exists public.support_hidden_threads (
  customer_id uuid not null references auth.users(id) on delete cascade,
  merchant_id uuid not null references public.merchants(id) on delete cascade,
  hidden_at   timestamptz not null default now(),
  primary key (customer_id, merchant_id)
);
alter table public.support_hidden_threads enable row level security;
drop policy if exists support_hidden_threads_read on public.support_hidden_threads;
create policy support_hidden_threads_read on public.support_hidden_threads
  for select to authenticated using (customer_id = auth.uid());
grant select on public.support_hidden_threads to authenticated;
grant all on public.support_hidden_threads to service_role;

create or replace function public.sp_support_hide_thread(p_merchant uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  insert into public.support_hidden_threads (customer_id, merchant_id, hidden_at)
  values (auth.uid(), p_merchant, now())
  on conflict (customer_id, merchant_id) do update set hidden_at = now();
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_hide_thread(uuid) from public, anon;
grant execute on function public.sp_support_hide_thread(uuid) to authenticated;

-- When the chat was deleted (null = never). The app shows only newer messages.
create or replace function public.sp_support_hidden_at(p_merchant uuid)
returns timestamptz language sql stable security definer set search_path = public as $$
  select hidden_at from public.support_hidden_threads
   where customer_id = auth.uid() and merchant_id = p_merchant;
$$;
revoke all on function public.sp_support_hidden_at(uuid) from public, anon;
grant execute on function public.sp_support_hidden_at(uuid) to authenticated;

-- Chat list rows: skip deleted chats unless there is a newer message.
create or replace function public.sp_support_my_threads()
returns table (merchant_id uuid, name text, username text, logo_url text, verified boolean,
               last_body text, last_sender text, last_at timestamptz, open_status text)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified,
         lm.body, lm.sender, lm.created_at,
         (select c.status from public.support_cases c
           where c.merchant_id = m.id and c.customer_id = auth.uid()
             and c.status in ('ai', 'waiting', 'answering', 'pending') limit 1)
    from public.merchants m
    join lateral (select x.body, x.sender, x.created_at from public.support_messages x
                   where x.merchant_id = m.id and x.customer_id = auth.uid()
                   order by x.created_at desc limit 1) lm on true
    left join public.support_hidden_threads h
      on h.customer_id = auth.uid() and h.merchant_id = m.id
   where h.hidden_at is null or lm.created_at > h.hidden_at
   order by lm.created_at desc
   limit 50;
$$;
revoke all on function public.sp_support_my_threads() from public, anon;
grant execute on function public.sp_support_my_threads() to authenticated;

------------------------------------------------------------------------
-- 3. FILES IN SUPPORT CHATS
------------------------------------------------------------------------
alter table public.support_messages add column if not exists file_path text;
alter table public.support_messages add column if not exists file_name text;
alter table public.support_messages add column if not exists file_mime text;
alter table public.support_messages add column if not exists file_size bigint;

insert into storage.buckets (id, name, public, file_size_limit)
values ('support-files', 'support-files', false, 10485760)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

-- Upload: only the case's customer or its assigned agent, while answering.
create or replace function public._sp_file_can_write(p_name text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare c public.support_cases;
begin
  begin
    select * into c from public.support_cases where id = split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  return found and c.status = 'answering'
     and (c.customer_id = auth.uid() or c.assigned_to = auth.uid());
end $$;

-- Read: anyone who can read the case's messages (customer, team, admins).
create or replace function public._sp_file_can_read(p_name text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare c public.support_cases;
begin
  begin
    select * into c from public.support_cases where id = split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  return found and (public._sp_case_visible(c, true) or public.sp_is_admin());
end $$;
grant execute on function public._sp_file_can_write(text), public._sp_file_can_read(text) to authenticated;

drop policy if exists support_files_insert on storage.objects;
create policy support_files_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'support-files' and public._sp_file_can_write(name));

drop policy if exists support_files_read on storage.objects;
create policy support_files_read on storage.objects
  for select to authenticated
  using (bucket_id = 'support-files' and public._sp_file_can_read(name));

-- Send a file message (customer or the assigned agent).
create or replace function public.sp_support_send_file(p_case uuid, p_path text, p_name text,
                                                        p_mime text, p_size bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.support_cases; who text;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.status <> 'answering' then
    raise exception 'Files can be sent once an agent has joined';
  end if;
  if c.customer_id = me then who := 'customer';
  elsif c.assigned_to = me then who := 'agent';
  else raise exception 'This case is not yours';
  end if;
  if split_part(coalesce(p_path, ''), '/', 1) <> c.id::text then
    raise exception 'Bad file';
  end if;
  if coalesce(p_size, 0) > 10485760 then raise exception 'File is too large (max 10 MB)'; end if;

  insert into public.support_messages
    (case_id, merchant_id, customer_id, sender, agent_id, agent_name, body,
     file_path, file_name, file_mime, file_size)
  values
    (c.id, c.merchant_id, c.customer_id, who,
     case when who = 'agent' then me end,
     case when who = 'agent' then public._sp_first_name(me) end,
     '📎 ' || left(coalesce(nullif(btrim(p_name), ''), 'File'), 200),
     p_path, left(coalesce(p_name, 'File'), 200), left(coalesce(p_mime, ''), 100), p_size);

  if who = 'customer' then
    update public.support_cases set last_customer_at = now(), updated_at = now() where id = c.id;
  else
    update public.support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
  end if;
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_send_file(uuid, text, text, text, bigint) from public, anon;
grant execute on function public.sp_support_send_file(uuid, text, text, text, bigint) to authenticated;

------------------------------------------------------------------------
-- 4. DATE OF BIRTH: one format for everyone (YYYY-MM-DD)
------------------------------------------------------------------------
update public.kyc_submissions
   set date_of_birth = to_char(public._parse_dob(date_of_birth::text), 'YYYY-MM-DD')
 where public._parse_dob(date_of_birth::text) is not null
   and date_of_birth::text is distinct from to_char(public._parse_dob(date_of_birth::text), 'YYYY-MM-DD');

notify pgrst, 'reload schema';

-- Dates that still cannot be read (check these by hand, if any).
select k.user_id, k.first_name, k.date_of_birth as unreadable_date_of_birth
  from public.kyc_submissions k
 where coalesce(btrim(k.date_of_birth::text), '') <> ''
   and public._parse_dob(k.date_of_birth::text) is null;

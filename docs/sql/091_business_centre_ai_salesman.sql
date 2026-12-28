-- 091: Business Centre (Business plan) and the AI Salesman.
--
-- business_profiles     one per Business plan user: cover, name, category,
--                       about, AI training, opening hours, location,
--                       contact, catalogue and payment switches.
-- business_ai_off       customers the owner turned the AI off for.
-- business_ai_queue     customer messages waiting for an AI reply.
--
-- AI Salesman rules
--  * With training: replies straight away (edge function, every minute).
--  * Without training: waits 1 minute. If the owner hasn't written by
--    then, a simple reply goes out:
--      greeting  -> "Good morning, thanks for contacting <Business>.
--                    How can we help you?"
--      otherwise -> "We will get back to you shortly."
--  * The owner's unread count keeps counting the customer's messages until
--    the owner opens the chat, even after the AI replied.
--  * Off for everyone in Business Centre, or for one customer on their
--    profile.

alter table public.messages
  add column if not exists sent_by_ai boolean not null default false;

create or replace function public._has_business_plan(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public, extensions
as $$
  select exists (
    select 1 from public.user_subscriptions
     where user_id = p_user and plan_id = 'business' and expires_at > now());
$$;
revoke all on function public._has_business_plan(uuid) from public, anon;
grant execute on function public._has_business_plan(uuid) to authenticated, service_role;

create table if not exists public.business_profiles (
  user_id           uuid primary key references auth.users(id) on delete cascade,
  business_name     text not null default '' check (char_length(business_name) <= 60),
  category          text not null default '' check (char_length(category) <= 40),
  about             text not null default '' check (char_length(about) <= 600),
  cover_url         text not null default '' check (char_length(cover_url) <= 600),
  ai_training       text not null default '' check (char_length(ai_training) <= 6000),
  ai_enabled        boolean not null default true,
  hours             jsonb not null default '{}'::jsonb,
  address           text not null default '' check (char_length(address) <= 200),
  map_link          text not null default '' check (char_length(map_link) <= 400),
  email             text not null default '' check (char_length(email) <= 120),
  phone             text not null default '' check (char_length(phone) <= 30),
  catalogue_enabled boolean not null default true,
  payment_enabled   boolean not null default false,
  updated_at        timestamptz not null default now()
);

alter table public.business_profiles enable row level security;

drop policy if exists business_profiles_own_read on public.business_profiles;
create policy business_profiles_own_read on public.business_profiles
  for select to authenticated using (user_id = auth.uid());

drop policy if exists business_profiles_own_write on public.business_profiles;
create policy business_profiles_own_write on public.business_profiles
  for insert to authenticated
  with check (user_id = auth.uid() and public._has_business_plan(auth.uid()));

drop policy if exists business_profiles_own_update on public.business_profiles;
create policy business_profiles_own_update on public.business_profiles
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public._has_business_plan(auth.uid()));

grant select, insert, update on public.business_profiles to authenticated;
grant all on public.business_profiles to service_role;

-- What customers see (no AI training text).
create or replace function public.business_public(p_owner uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  b public.business_profiles;
  v_acct text;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select * into b from public.business_profiles where user_id = p_owner;
  if not found or not public._has_business_plan(p_owner) then
    return null;
  end if;
  if b.payment_enabled then
    select schatz_account_number into v_acct
      from public.wallets where user_id = p_owner;
  end if;
  return jsonb_build_object(
    'user_id', b.user_id,
    'business_name', b.business_name,
    'category', b.category,
    'about', b.about,
    'cover_url', b.cover_url,
    'hours', b.hours,
    'address', b.address,
    'map_link', b.map_link,
    'email', b.email,
    'phone', b.phone,
    'catalogue_enabled', b.catalogue_enabled,
    'payment_enabled', b.payment_enabled,
    'account_number', case when b.payment_enabled then v_acct end);
end;
$$;
revoke all on function public.business_public(uuid) from public, anon;
grant execute on function public.business_public(uuid) to authenticated, service_role;

create table if not exists public.business_ai_off (
  owner_id    uuid not null references auth.users(id) on delete cascade,
  customer_id uuid not null,
  created_at  timestamptz not null default now(),
  primary key (owner_id, customer_id)
);
alter table public.business_ai_off enable row level security;
drop policy if exists business_ai_off_own on public.business_ai_off;
create policy business_ai_off_own on public.business_ai_off
  for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid());
grant select, insert, delete on public.business_ai_off to authenticated;
grant all on public.business_ai_off to service_role;

create table if not exists public.business_ai_queue (
  message_id      uuid primary key,
  owner_id        uuid not null,
  customer_id     uuid not null,
  conversation_id uuid not null,
  content         text not null default '',
  trained         boolean not null default false,
  due_at          timestamptz not null,
  status          text not null default 'pending',  -- pending | processing | done | cancelled
  created_at      timestamptz not null default now()
);
create index if not exists business_ai_queue_due
  on public.business_ai_queue (status, due_at);
alter table public.business_ai_queue enable row level security;
-- No policies: only server functions use it.
grant all on public.business_ai_queue to service_role;

-- New message in a 1:1 chat: queue it for the AI, or cancel waiting items
-- when the owner writes.
create or replace function public._business_ai_on_message()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  c record;
  v_owner uuid;
  b public.business_profiles;
begin
  if new.sent_by_ai then return new; end if;

  select type, user_a_id, user_b_id into c
    from public.conversations where id = new.conversation_id;
  if c.type = 'group' or c.user_a_id is null or c.user_b_id is null then
    return new;
  end if;

  -- The owner wrote: nothing more for the AI to answer here.
  update public.business_ai_queue
     set status = 'cancelled'
   where conversation_id = new.conversation_id
     and owner_id = new.sender_id
     and status = 'pending';

  if coalesce(new.message_type::text, 'text') not in ('text', 'image', 'image_group', 'voice_note', 'video', 'document', 'sticker') then
    return new;
  end if;

  v_owner := case when new.sender_id = c.user_a_id then c.user_b_id else c.user_a_id end;
  select * into b from public.business_profiles where user_id = v_owner;
  if not found or not b.ai_enabled or not public._has_business_plan(v_owner) then
    return new;
  end if;
  if exists (select 1 from public.business_ai_off
              where owner_id = v_owner and customer_id = new.sender_id) then
    return new;
  end if;

  insert into public.business_ai_queue
    (message_id, owner_id, customer_id, conversation_id, content, trained, due_at)
  values (new.id, v_owner, new.sender_id, new.conversation_id,
          left(coalesce(new.content, ''), 2000),
          length(trim(b.ai_training)) > 0,
          case when length(trim(b.ai_training)) > 0 then now()
               else now() + interval '1 minute' end)
  on conflict (message_id) do nothing;
  return new;
end;
$$;
revoke all on function public._business_ai_on_message() from public, anon, authenticated;

drop trigger if exists trg_business_ai_on_message on public.messages;
create trigger trg_business_ai_on_message
  after insert on public.messages
  for each row execute function public._business_ai_on_message();

-- Sends an AI reply as the owner. The owner's read position is kept, so
-- the customer's messages still count as unread for the owner.
create or replace function public.business_ai_post_reply(
  p_conversation_id uuid,
  p_owner uuid,
  p_text text
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_read timestamptz;
begin
  if coalesce(trim(p_text), '') = '' then return; end if;
  select last_read_at into v_read
    from public.conversation_participants
   where conversation_id = p_conversation_id and user_id = p_owner;

  insert into public.messages (conversation_id, sender_id, message_type, content, sent_by_ai)
  values (p_conversation_id, p_owner, 'text', left(p_text, 4000), true);

  update public.conversation_participants
     set last_read_at = v_read
   where conversation_id = p_conversation_id and user_id = p_owner
     and last_read_at is distinct from v_read;

  update public.business_ai_queue
     set status = 'done'
   where conversation_id = p_conversation_id and owner_id = p_owner
     and status in ('pending', 'processing');
end;
$$;
revoke all on function public.business_ai_post_reply(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.business_ai_post_reply(uuid, uuid, text) to service_role;

-- Simple replies (no training), every minute.
create or replace function public.business_ai_sweep()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  q record;
  v_name text;
  v_greet text;
  v_text text;
  v_last record;
  v_sent integer := 0;
begin
  for q in
    select distinct on (conversation_id) *
      from public.business_ai_queue
     where status = 'pending' and not trained and due_at <= now()
     order by conversation_id, created_at desc
  loop
    select nullif(trim(business_name), '') into v_name
      from public.business_profiles where user_id = q.owner_id;
    if v_name is null then
      select coalesce(nullif(trim(full_name), ''), 'us') into v_name
        from public.profiles where id = q.owner_id;
    end if;

    v_greet := case
      when q.content ~* '\mgood\s*morning' then 'Good morning'
      when q.content ~* '\mgood\s*afternoon' then 'Good afternoon'
      when q.content ~* '\mgood\s*evening' then 'Good evening'
      when q.content ~* '^\s*(hi|hello|hey|hiya|howdy|good day)\M' then 'Hello'
      else null end;

    v_text := case when v_greet is not null
      then v_greet || ', thanks for contacting ' || coalesce(v_name, 'us') || '. How can we help you?'
      else 'We will get back to you shortly.' end;

    -- Don't repeat the same reply while the owner hasn't answered.
    select content, sent_by_ai into v_last
      from public.messages
     where conversation_id = q.conversation_id and sender_id = q.owner_id
     order by created_at desc limit 1;
    if v_last.sent_by_ai and v_last.content = v_text then
      update public.business_ai_queue set status = 'done'
       where conversation_id = q.conversation_id and status = 'pending' and not trained;
      continue;
    end if;

    perform public.business_ai_post_reply(q.conversation_id, q.owner_id, v_text);
    v_sent := v_sent + 1;
  end loop;

  -- Old items that never got handled.
  update public.business_ai_queue set status = 'cancelled'
   where status in ('pending', 'processing') and created_at < now() - interval '1 day';
  return v_sent;
end;
$$;
revoke all on function public.business_ai_sweep() from public, anon, authenticated;
grant execute on function public.business_ai_sweep() to service_role;

-- Trained replies: the edge function takes due items (oldest first, one
-- per chat) and gets the owner's training with recent chat lines.
create or replace function public.business_ai_take(p_limit int)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_out jsonb := '[]'::jsonb;
  q record;
  b public.business_profiles;
  v_hist jsonb;
begin
  for q in
    select distinct on (conversation_id) *
      from public.business_ai_queue
     where status = 'pending' and trained and due_at <= now()
     order by conversation_id, created_at desc
     limit greatest(1, least(coalesce(p_limit, 20), 50))
  loop
    update public.business_ai_queue set status = 'processing'
     where conversation_id = q.conversation_id and status = 'pending' and trained;
    select * into b from public.business_profiles where user_id = q.owner_id;
    select coalesce(jsonb_agg(x order by x.created_at), '[]'::jsonb) into v_hist
      from (select m.sender_id = q.owner_id as from_owner, m.content, m.created_at
              from public.messages m
             where m.conversation_id = q.conversation_id
               and m.message_type = 'text'
               and coalesce(m.is_deleted, false) = false
             order by m.created_at desc limit 12) x;
    v_out := v_out || jsonb_build_object(
      'conversation_id', q.conversation_id,
      'owner_id', q.owner_id,
      'customer_id', q.customer_id,
      'business_name', b.business_name,
      'category', b.category,
      'about', b.about,
      'training', b.ai_training,
      'history', v_hist);
  end loop;
  return v_out;
end;
$$;
revoke all on function public.business_ai_take(int) from public, anon, authenticated;
grant execute on function public.business_ai_take(int) to service_role;

-- Trained items the edge function couldn't answer go to the simple reply.
create or replace function public.business_ai_fallback(p_conversation_id uuid)
returns void
language sql
security definer
set search_path = public, extensions
as $$
  update public.business_ai_queue
     set status = 'pending', trained = false
   where conversation_id = p_conversation_id and status = 'processing';
$$;
revoke all on function public.business_ai_fallback(uuid) from public, anon, authenticated;
grant execute on function public.business_ai_fallback(uuid) to service_role;

-- Cover photos: public to read, each user writes only in their own folder.
insert into storage.buckets (id, name, public)
values ('business-media', 'business-media', true)
on conflict (id) do nothing;

drop policy if exists business_media_own_insert on storage.objects;
create policy business_media_own_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'business-media'
              and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists business_media_own_update on storage.objects;
create policy business_media_own_update on storage.objects
  for update to authenticated
  using (bucket_id = 'business-media'
         and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists business_media_own_delete on storage.objects;
create policy business_media_own_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'business-media'
         and (storage.foldername(name))[1] = auth.uid()::text);

-- Every minute: simple replies in SQL, trained replies in the edge function.
do $$
begin
  begin perform cron.unschedule('business-ai-sweep'); exception when others then null; end;
  begin perform cron.unschedule('business-ai-trained'); exception when others then null; end;
end $$;

select cron.schedule('business-ai-sweep', '* * * * *', $cron$ select public.business_ai_sweep(); $cron$);

select cron.schedule('business-ai-trained', '* * * * *', $cron$
  select net.http_post(
    url := 'https://hkcykdxiinvmepxebdsm.supabase.co/functions/v1/ai-companion',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'project_anon_key'),
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ai_checkin_secret')),
    body := '{"action":"salesman"}'::jsonb)
  where exists (select 1 from public.business_ai_queue
                 where status = 'pending' and trained and due_at <= now());
$cron$);

-- 017: story menu (notifications, repost, hide), video story edits,
-- and a fix for the "Who can message me" check from 014.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. Fix: compare conversation / notification types as text.
--    (014 compared the enum with '' which failed for direct chats.)
------------------------------------------------------------------------
create or replace function public.messages_check_policy()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  c record;
  recipient uuid;
  policy text;
begin
  select type::text as type, user_a_id, user_b_id into c
    from public.conversations where id = new.conversation_id;
  if not found or coalesce(c.type, '') = 'group'
     or c.user_a_id is null or c.user_b_id is null then
    return new;
  end if;
  recipient := case when c.user_a_id = new.sender_id
                    then c.user_b_id else c.user_a_id end;
  if recipient is null or recipient = new.sender_id then return new; end if;

  select coalesce(message_policy::text, 'everyone') into policy
    from public.profiles where id = recipient;
  if coalesce(policy, 'everyone') <> 'contacts' then return new; end if;

  if exists (select 1 from public.contacts
              where owner_id = recipient and contact_user_id = new.sender_id)
     or exists (select 1 from public.messages
                 where conversation_id = new.conversation_id
                   and sender_id = recipient)
     or exists (select 1 from public.notifications
                 where user_id = recipient and from_user_id = new.sender_id
                   and type::text = 'message_request'
                   and status::text in ('accepted', 'approved')) then
    return new;
  end if;

  raise exception 'This person only accepts messages from their contacts. Send a message request instead.'
    using errcode = 'P0001';
end; $$;

------------------------------------------------------------------------
-- 2. Stories: repost source and video edits (mute, trim, rotate, text)
------------------------------------------------------------------------
alter table public.statuses
  add column if not exists reposted_from uuid,
  add column if not exists media_edits jsonb;

------------------------------------------------------------------------
-- 3. Hide someone's stories (only for me)
------------------------------------------------------------------------
create table if not exists public.story_hidden_users (
  user_id        uuid not null references auth.users(id) on delete cascade,
  hidden_user_id uuid not null references auth.users(id) on delete cascade,
  created_at     timestamptz not null default now(),
  primary key (user_id, hidden_user_id)
);
alter table public.story_hidden_users enable row level security;
drop policy if exists story_hidden_users_own on public.story_hidden_users;
create policy story_hidden_users_own on public.story_hidden_users
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

------------------------------------------------------------------------
-- 4. "Get notifications" when someone posts a story
------------------------------------------------------------------------
create table if not exists public.story_subscriptions (
  user_id    uuid not null references auth.users(id) on delete cascade,
  owner_id   uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, owner_id)
);
alter table public.story_subscriptions enable row level security;
drop policy if exists story_subscriptions_own on public.story_subscriptions;
create policy story_subscriptions_own on public.story_subscriptions
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- If notifications.type is an enum, add the new value to it.
do $$
declare t regtype;
begin
  select atttypid::regtype into t from pg_attribute
   where attrelid = 'public.notifications'::regclass and attname = 'type';
  if t is not null and exists (select 1 from pg_type where oid = t and typtype = 'e') then
    execute format('alter type %s add value if not exists %L', t, 'new_story');
  end if;
end $$;

create or replace function public.statuses_notify_subscribers()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  poster text;
begin
  select coalesce(nullif(full_name, ''), 'Someone') into poster
    from public.profiles where id = new.user_id;
  begin
    insert into public.notifications (user_id, from_user_id, type, title, body)
    select s.user_id, new.user_id, 'new_story', coalesce(poster, 'Someone'),
           'posted a new story'
      from public.story_subscriptions s
     where s.owner_id = new.user_id
       and s.user_id <> new.user_id
       -- one alert per poster per hour is enough
       and not exists (
         select 1 from public.notifications n
          where n.user_id = s.user_id and n.from_user_id = new.user_id
            and n.type::text = 'new_story'
            and n.created_at > now() - interval '1 hour');
  exception when others then
    null; -- a notification problem must never block posting a story
  end;
  return new;
end; $$;

drop trigger if exists statuses_notify_subscribers on public.statuses;
create trigger statuses_notify_subscribers
  after insert on public.statuses
  for each row execute function public.statuses_notify_subscribers();

------------------------------------------------------------------------
-- 5. Delete group calls from MY call history: one group call can be saved
--    as several rows, so hide its sibling rows too (same group, started
--    within 2 minutes). Only my own history changes.
------------------------------------------------------------------------
create or replace function public.hide_calls(p_call_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  insert into public.call_hidden (user_id, call_id)
  select auth.uid(), unnest(p_call_ids)
  on conflict do nothing;

  insert into public.call_hidden (user_id, call_id)
  select distinct auth.uid(), c2.id
    from public.calls c1
    join public.calls c2
      on c2.conversation_id = c1.conversation_id
     and c2.is_group = true
     and abs(extract(epoch from (c2.started_at - c1.started_at))) < 120
   where c1.id = any(p_call_ids)
     and c1.is_group = true
     and c1.conversation_id is not null
  on conflict do nothing;
end; $$;

-- 028: Story share count, story menu fixes, Who Can View on the server,
-- group "Restrict images", pinning any message, wallet notifications and
-- reaction alerts (notification + badge + chat list chip).
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. Story share count
------------------------------------------------------------------------
alter table public.statuses
  add column if not exists share_count integer not null default 0;

create or replace function public.record_status_share(p_status_id uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  update public.statuses
     set share_count = coalesce(share_count, 0) + 1
   where id = p_status_id
  returning share_count into n;
  return coalesce(n, 0);
end; $$;
revoke all on function public.record_status_share(uuid) from public, anon;
grant execute on function public.record_status_share(uuid) to authenticated;

------------------------------------------------------------------------
-- 2. Story menu: "Get notifications" and "Hide" save from the app.
--    (Row security still limits each person to their own rows.)
------------------------------------------------------------------------
grant select, insert, update, delete on table public.story_hidden_users to authenticated;
grant select, insert, update, delete on table public.story_subscriptions to authenticated;

------------------------------------------------------------------------
-- 3. Who Can View Your Stories, enforced by the database.
--    A restrictive policy: it only ever removes rows, it never shows
--    stories that other policies hide.
------------------------------------------------------------------------
create or replace function public.can_view_stories_of(p_owner uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case
    when auth.uid() is null then false
    when p_owner = auth.uid() then true
    when exists (select 1 from public.status_hidden_from h
                  where h.owner_id = p_owner and h.hidden_user_id = auth.uid())
      then false
    else case coalesce((select s.view_visibility from public.story_settings s
                         where s.user_id = p_owner limit 1), 'everyone')
      when 'phone_number' then exists (
        select 1 from public.contacts c
         where c.owner_id = p_owner and c.contact_user_id = auth.uid())
      when 'custom' then exists (
        select 1 from public.story_custom_viewers v
         where v.owner_id = p_owner and v.viewer_id = auth.uid())
      else true
    end
  end;
$$;
revoke all on function public.can_view_stories_of(uuid) from public, anon;
grant execute on function public.can_view_stories_of(uuid) to authenticated;

drop policy if exists statuses_who_can_view on public.statuses;
create policy statuses_who_can_view on public.statuses
  as restrictive for select to authenticated
  using (public.can_view_stories_of(user_id));

------------------------------------------------------------------------
-- 4. Group "Restrict images" (admins only)
------------------------------------------------------------------------
alter table public.conversations
  add column if not exists restrict_media boolean not null default false;

create or replace function public.set_group_restrict_media(
  p_conversation_id uuid, p_on boolean)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public._is_group_admin(p_conversation_id, auth.uid()) then
    raise exception 'Only group admins can change this';
  end if;
  update public.conversations
     set restrict_media = coalesce(p_on, false)
   where id = p_conversation_id and type = 'group';
  return coalesce(p_on, false);
end; $$;
revoke all on function public.set_group_restrict_media(uuid, boolean) from public, anon;
grant execute on function public.set_group_restrict_media(uuid, boolean) to authenticated;

------------------------------------------------------------------------
-- 5. Pin any message in a chat I am in (mine or the other person's)
------------------------------------------------------------------------
drop function if exists public.set_messages_pinned(uuid[], boolean);
drop function if exists public.set_messages_pinned(text[], boolean);
create function public.set_messages_pinned(p_ids uuid[], p_pin boolean)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  update public.messages m
     set is_pinned = coalesce(p_pin, false)
   where m.id = any(p_ids)
     and exists (select 1 from public.conversation_participants cp
                  where cp.conversation_id = m.conversation_id
                    and cp.user_id = auth.uid()
                    and cp.left_at is null);
  get diagnostics n = row_count;
  return n;
end; $$;
revoke all on function public.set_messages_pinned(uuid[], boolean) from public, anon;
grant execute on function public.set_messages_pinned(uuid[], boolean) to authenticated;

------------------------------------------------------------------------
-- 6. Wallet notifications (admin news, new features, personal messages,
--    Support reminders). user_id null = for everyone.
------------------------------------------------------------------------
create table if not exists public.wallet_notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid references auth.users(id) on delete cascade,
  kind       text not null default 'general'
             check (kind in ('general', 'feature', 'personal', 'support')),
  title      text not null,
  body       text,
  created_by uuid,
  created_at timestamptz not null default now()
);
create index if not exists wallet_notifications_user_idx
  on public.wallet_notifications (user_id, created_at desc);
alter table public.wallet_notifications enable row level security;
drop policy if exists wallet_notifications_read on public.wallet_notifications;
create policy wallet_notifications_read on public.wallet_notifications
  for select to authenticated
  using (user_id is null or user_id = auth.uid());
grant select on table public.wallet_notifications to authenticated;

create table if not exists public.wallet_notification_reads (
  user_id         uuid not null references auth.users(id) on delete cascade,
  notification_id uuid not null references public.wallet_notifications(id) on delete cascade,
  read_at         timestamptz not null default now(),
  primary key (user_id, notification_id)
);
alter table public.wallet_notification_reads enable row level security;
drop policy if exists wallet_notification_reads_own on public.wallet_notification_reads;
create policy wallet_notification_reads_own on public.wallet_notification_reads
  for select to authenticated using (user_id = auth.uid());
grant select on table public.wallet_notification_reads to authenticated;

create or replace function public.wallet_notifications_unread()
returns integer language sql stable security definer set search_path = public as $$
  select count(*)::int
    from public.wallet_notifications n
   where (n.user_id is null or n.user_id = auth.uid())
     and not exists (select 1 from public.wallet_notification_reads r
                      where r.user_id = auth.uid() and r.notification_id = n.id);
$$;
revoke all on function public.wallet_notifications_unread() from public, anon;
grant execute on function public.wallet_notifications_unread() to authenticated;

create or replace function public.wallet_notifications_mark_read()
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  insert into public.wallet_notification_reads (user_id, notification_id)
  select auth.uid(), n.id
    from public.wallet_notifications n
   where (n.user_id is null or n.user_id = auth.uid())
  on conflict do nothing;
end; $$;
revoke all on function public.wallet_notifications_mark_read() from public, anon;
grant execute on function public.wallet_notifications_mark_read() to authenticated;

-- Sending: for the admin dashboard's server side only (never the app).
-- p_user_id null = everyone.
create or replace function public.admin_send_wallet_notification(
  p_user_id uuid, p_kind text, p_title text, p_body text, p_created_by uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if coalesce(btrim(p_title), '') = '' then raise exception 'Title is required'; end if;
  insert into public.wallet_notifications (user_id, kind, title, body, created_by)
  values (p_user_id, coalesce(nullif(p_kind, ''), 'general'), btrim(p_title),
          nullif(btrim(coalesce(p_body, '')), ''), p_created_by)
  returning id into v_id;
  return v_id;
end; $$;
revoke all on function public.admin_send_wallet_notification(uuid, text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.admin_send_wallet_notification(uuid, text, text, text, uuid)
  to service_role;

------------------------------------------------------------------------
-- 7. Reactions: alert the person whose message got a reaction
------------------------------------------------------------------------
create table if not exists public.reaction_alerts (
  id              uuid primary key default gen_random_uuid(),
  recipient_id    uuid not null references auth.users(id) on delete cascade,
  reactor_id      uuid not null references auth.users(id) on delete cascade,
  conversation_id uuid not null,
  message_id      uuid not null,
  emoji           text not null,
  created_at      timestamptz not null default now(),
  seen_at         timestamptz,
  unique (message_id, reactor_id)
);
create index if not exists reaction_alerts_recipient_idx
  on public.reaction_alerts (recipient_id, seen_at, created_at desc);
alter table public.reaction_alerts enable row level security;
drop policy if exists reaction_alerts_own on public.reaction_alerts;
create policy reaction_alerts_own on public.reaction_alerts
  for select to authenticated using (recipient_id = auth.uid());
grant select on table public.reaction_alerts to authenticated;

-- If notifications.type is an enum, add the new value to it.
do $$
declare t regtype;
begin
  select atttypid::regtype into t from pg_attribute
   where attrelid = 'public.notifications'::regclass and attname = 'type';
  if t is not null and exists (select 1 from pg_type where oid = t and typtype = 'e') then
    execute format('alter type %s add value if not exists %L', t, 'reaction');
  end if;
end $$;

create or replace function public.message_reactions_alert()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  m record;
  who text;
begin
  if tg_op = 'DELETE' then
    delete from public.reaction_alerts
     where message_id = old.message_id and reactor_id = old.user_id;
    return old;
  end if;
  select id, sender_id, conversation_id into m
    from public.messages where id = new.message_id;
  if m.id is null or m.sender_id is null or m.sender_id = new.user_id then
    return new;
  end if;
  insert into public.reaction_alerts
    (recipient_id, reactor_id, conversation_id, message_id, emoji)
  values (m.sender_id, new.user_id, m.conversation_id, m.id, new.emoji)
  on conflict (message_id, reactor_id) do update
    set emoji = excluded.emoji, created_at = now(), seen_at = null;
  begin
    select coalesce(nullif(full_name, ''), 'Someone') into who
      from public.profiles where id = new.user_id;
    insert into public.notifications (user_id, from_user_id, type, title, body)
    values (m.sender_id, new.user_id, 'reaction', coalesce(who, 'Someone'),
            'reacted ' || new.emoji || ' to your message');
  exception when others then
    null; -- a notification problem must never block a reaction
  end;
  return new;
end; $$;

drop trigger if exists message_reactions_alert on public.message_reactions;
create trigger message_reactions_alert
  after insert or update of emoji or delete on public.message_reactions
  for each row execute function public.message_reactions_alert();

create or replace function public.get_reaction_alerts()
returns table (
  conversation_id    uuid,
  message_id         uuid,
  emoji              text,
  reactor_name       text,
  unseen_count       integer,
  message_snippet    text,
  message_type       text,
  deleted_for_me     boolean,
  newer_count        integer,
  message_created_at timestamptz,
  reacted_at         timestamptz
) language sql stable security definer set search_path = public as $$
  with a as (
    select * from public.reaction_alerts
     where recipient_id = auth.uid() and seen_at is null
  ), latest as (
    select distinct on (a.conversation_id) a.*
      from a order by a.conversation_id, a.created_at desc
  ), cnt as (
    select a.conversation_id, count(*)::int as c from a group by a.conversation_id
  )
  select l.conversation_id, l.message_id, l.emoji,
         coalesce(
           (select nullif(btrim(ct.saved_name), '') from public.contacts ct
             where ct.owner_id = auth.uid() and ct.contact_user_id = l.reactor_id
             limit 1),
           nullif(p.full_name, ''), p.username, 'Someone'),
         cnt.c,
         left(coalesce(msg.content, ''), 60),
         msg.message_type::text,
         (msg.id is null
           or coalesce(msg.is_deleted, false)
           or auth.uid()::text = any(coalesce(msg.deleted_for_user_ids::text[], '{}'::text[]))),
         coalesce((select count(*)::int from (
             select 1 from public.messages x
              where x.conversation_id = l.conversation_id
                and x.created_at > msg.created_at
              limit 26) z), 0),
         msg.created_at,
         l.created_at
    from latest l
    join cnt on cnt.conversation_id = l.conversation_id
    left join public.messages msg on msg.id = l.message_id
    left join public.profiles p on p.id = l.reactor_id
   order by l.created_at desc;
$$;
revoke all on function public.get_reaction_alerts() from public, anon;
grant execute on function public.get_reaction_alerts() to authenticated;

create or replace function public.mark_reaction_alerts_seen(p_conversation_id uuid)
returns void language sql security definer set search_path = public as $$
  update public.reaction_alerts
     set seen_at = now()
   where recipient_id = auth.uid()
     and conversation_id = p_conversation_id
     and seen_at is null;
$$;
revoke all on function public.mark_reaction_alerts_seen(uuid) from public, anon;
grant execute on function public.mark_reaction_alerts_seen(uuid) to authenticated;

-- Live updates for the chat list chip and the wallet bell.
do $$
declare t text;
begin
  foreach t in array array['reaction_alerts', 'wallet_notifications'] loop
    if not exists (
      select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

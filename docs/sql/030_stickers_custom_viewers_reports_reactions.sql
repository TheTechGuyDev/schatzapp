-- 030: stickers, Story Settings "Custom", contact reports, the 48-hour
-- reaction lock, story notification text, and My Space (chat with yourself).
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. Stickers: "sticker" message type and "My stickers" (max 30 each)
------------------------------------------------------------------------
do $$
declare
  t text;
  c record;
  def text;
begin
  -- messages.message_type as an enum: add the new value.
  select format('%I.%I', n.nspname, ty.typname) into t
    from pg_attribute a
    join pg_class cl on cl.oid = a.attrelid
    join pg_namespace cn on cn.oid = cl.relnamespace
    join pg_type ty on ty.oid = a.atttypid
    join pg_namespace n on n.oid = ty.typnamespace
   where cn.nspname = 'public' and cl.relname = 'messages'
     and a.attname = 'message_type' and ty.typtype = 'e';
  if t is not null then
    execute format('alter type %s add value if not exists %L', t, 'sticker');
  end if;

  -- messages.message_type as text with a check list: add 'sticker' to it.
  for c in
    select con.conname, pg_get_constraintdef(con.oid) as d
      from pg_constraint con
      join pg_class cl on cl.oid = con.conrelid
      join pg_namespace cn on cn.oid = cl.relnamespace
     where cn.nspname = 'public' and cl.relname = 'messages'
       and con.contype = 'c'
       and pg_get_constraintdef(con.oid) ilike '%message_type%'
       and pg_get_constraintdef(con.oid) not ilike '%sticker%'
  loop
    def := c.d;
    if def ilike '%ARRAY[%' then
      def := regexp_replace(def, 'ARRAY\[', 'ARRAY[''sticker''::text, ', 'i');
      execute format('alter table public.messages drop constraint %I', c.conname);
      execute format('alter table public.messages add constraint %I %s', c.conname, def);
    end if;
  end loop;
end $$;

create table if not exists public.user_stickers (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  url        text not null,
  created_at timestamptz not null default now()
);
create index if not exists user_stickers_user_idx
  on public.user_stickers (user_id, created_at desc);

alter table public.user_stickers enable row level security;
drop policy if exists user_stickers_select_own on public.user_stickers;
create policy user_stickers_select_own on public.user_stickers
  for select to authenticated using (user_id = auth.uid());
drop policy if exists user_stickers_insert_own on public.user_stickers;
create policy user_stickers_insert_own on public.user_stickers
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists user_stickers_delete_own on public.user_stickers;
create policy user_stickers_delete_own on public.user_stickers
  for delete to authenticated using (user_id = auth.uid());
grant select, insert, delete on public.user_stickers to authenticated;

create or replace function public.user_stickers_limit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.user_stickers where user_id = new.user_id) >= 30 then
    raise exception 'You can save up to 30 stickers. Remove one to add another.';
  end if;
  return new;
end; $$;
drop trigger if exists user_stickers_limit on public.user_stickers;
create trigger user_stickers_limit
  before insert on public.user_stickers
  for each row execute function public.user_stickers_limit();

------------------------------------------------------------------------
-- 2. Story Settings "Custom": the people who can see my stories
------------------------------------------------------------------------
create table if not exists public.story_custom_viewers (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references auth.users(id) on delete cascade,
  viewer_id  uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
-- Remove repeats, then make (owner, viewer) unique for the app's upsert.
delete from public.story_custom_viewers a
 using public.story_custom_viewers b
 where a.owner_id = b.owner_id and a.viewer_id = b.viewer_id
   and a.ctid < b.ctid;
create unique index if not exists story_custom_viewers_owner_viewer_key
  on public.story_custom_viewers (owner_id, viewer_id);

alter table public.story_custom_viewers enable row level security;
drop policy if exists story_custom_viewers_select on public.story_custom_viewers;
create policy story_custom_viewers_select on public.story_custom_viewers
  for select to authenticated
  using (owner_id = auth.uid() or viewer_id = auth.uid());
drop policy if exists story_custom_viewers_insert_own on public.story_custom_viewers;
create policy story_custom_viewers_insert_own on public.story_custom_viewers
  for insert to authenticated with check (owner_id = auth.uid());
drop policy if exists story_custom_viewers_update_own on public.story_custom_viewers;
create policy story_custom_viewers_update_own on public.story_custom_viewers
  for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists story_custom_viewers_delete_own on public.story_custom_viewers;
create policy story_custom_viewers_delete_own on public.story_custom_viewers
  for delete to authenticated using (owner_id = auth.uid());
grant select, insert, update, delete on public.story_custom_viewers to authenticated;

------------------------------------------------------------------------
-- 3. Report a contact (from the contact "..." menu)
------------------------------------------------------------------------
create table if not exists public.user_reports (
  id               uuid primary key default gen_random_uuid(),
  reporter_id      uuid not null references auth.users(id) on delete cascade,
  reported_user_id uuid not null references auth.users(id) on delete cascade,
  reason           text not null,
  status           text not null default 'pending',
  created_at       timestamptz not null default now()
);
alter table public.user_reports enable row level security;
drop policy if exists user_reports_insert_own on public.user_reports;
create policy user_reports_insert_own on public.user_reports
  for insert to authenticated
  with check (reporter_id = auth.uid() and reported_user_id <> auth.uid());
drop policy if exists user_reports_select_own on public.user_reports;
create policy user_reports_select_own on public.user_reports
  for select to authenticated using (reporter_id = auth.uid());
grant select, insert on public.user_reports to authenticated;

------------------------------------------------------------------------
-- 4. Reactions can't be removed or changed after 48 hours
------------------------------------------------------------------------
create or replace function public.message_reactions_48h_lock()
returns trigger language plpgsql set search_path = public as $$
begin
  -- Only the reacting user's own change is blocked; removing a deleted
  -- message (cascade) still clears its reactions.
  if old.created_at is not null
     and old.created_at < now() - interval '48 hours'
     and old.user_id = auth.uid()
     and exists (select 1 from public.messages m where m.id = old.message_id) then
    raise exception 'Reactions can''t be removed after 48 hours';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end; $$;
drop trigger if exists message_reactions_48h_lock on public.message_reactions;
create trigger message_reactions_48h_lock
  before update or delete on public.message_reactions
  for each row execute function public.message_reactions_48h_lock();

------------------------------------------------------------------------
-- 5. Story notification: "<saved name> added a new story. Tap to view."
------------------------------------------------------------------------
create or replace function public.statuses_notify_subscribers()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  poster text;
begin
  select coalesce(nullif(full_name, ''), 'Someone') into poster
    from public.profiles where id = new.user_id;
  begin
    insert into public.notifications (user_id, from_user_id, type, title, body)
    select s.user_id, new.user_id, 'new_story',
           coalesce(nullif(trim(c.saved_name), ''), poster, 'Someone'),
           'added a new story. Tap to view.'
      from public.story_subscriptions s
      left join lateral (
        select saved_name from public.contacts
         where owner_id = s.user_id and contact_user_id = new.user_id
         limit 1) c on true
     where s.owner_id = new.user_id
       and s.user_id <> new.user_id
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

------------------------------------------------------------------------
-- 6. My Space: a direct chat with yourself must be allowed
--    (drops only a check that forbids user_a_id = user_b_id).
------------------------------------------------------------------------
do $$
declare c record;
begin
  for c in
    select con.conname
      from pg_constraint con
      join pg_class cl on cl.oid = con.conrelid
      join pg_namespace cn on cn.oid = cl.relnamespace
     where cn.nspname = 'public' and cl.relname = 'conversations'
       and con.contype = 'c'
       and pg_get_constraintdef(con.oid) ~* 'user_a_id\s*<>\s*user_b_id'
  loop
    execute format('alter table public.conversations drop constraint %I', c.conname);
  end loop;
end $$;

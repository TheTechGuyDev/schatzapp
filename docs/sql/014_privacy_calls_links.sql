-- 014: Privacy (Bio, Ghost Mode, Full Ghost Mode), "Who can message me"
-- enforcement, per-user call history delete, deleting own profile links.
-- Run once in the Supabase SQL Editor.

------------------------------------------------------------------------
-- 1. Privacy columns
------------------------------------------------------------------------
alter table public.privacy_settings
  add column if not exists ghost_mode boolean not null default false,
  add column if not exists full_ghost_mode boolean not null default false,
  add column if not exists before_full_ghost jsonb;

-- Bio text kept here while the bio is hidden, so nobody (any account,
-- any API call) can read it from profiles.
create table if not exists public.profile_hidden_bio (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  about_text text,
  updated_at timestamptz not null default now()
);
alter table public.profile_hidden_bio enable row level security;
drop policy if exists profile_hidden_bio_own on public.profile_hidden_bio;
create policy profile_hidden_bio_own on public.profile_hidden_bio
  for select to authenticated using (user_id = auth.uid());

create or replace function public._ensure_privacy_row(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.privacy_settings
    (user_id, last_seen_visibility, profile_photo_visibility,
     about_visibility, status_visibility, read_receipts_enabled)
  values (p_user, 'everyone', 'everyone', 'everyone', 'everyone', true)
  on conflict (user_id) do nothing;
end; $$;

-- While the bio is hidden, any new bio text goes to the hidden table.
create or replace function public.profiles_keep_bio_hidden()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.about_text, '') <> '' and exists (
       select 1 from public.privacy_settings
        where user_id = new.id and about_visibility = 'nobody') then
    insert into public.profile_hidden_bio (user_id, about_text, updated_at)
    values (new.id, new.about_text, now())
    on conflict (user_id) do update
      set about_text = excluded.about_text, updated_at = now();
    new.about_text := null;
  end if;
  return new;
end; $$;

drop trigger if exists profiles_keep_bio_hidden on public.profiles;
create trigger profiles_keep_bio_hidden
  before insert or update of about_text on public.profiles
  for each row execute function public.profiles_keep_bio_hidden();

create or replace function public._apply_bio_visibility(p_user uuid, p_visible boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._ensure_privacy_row(p_user);
  if p_visible then
    update public.privacy_settings
       set about_visibility = 'everyone', updated_at = now()
     where user_id = p_user;
    update public.profiles p
       set about_text = coalesce(nullif(p.about_text, ''),
             (select h.about_text from public.profile_hidden_bio h
               where h.user_id = p_user))
     where p.id = p_user;
    delete from public.profile_hidden_bio where user_id = p_user;
  else
    insert into public.profile_hidden_bio (user_id, about_text, updated_at)
    select id, about_text, now() from public.profiles
     where id = p_user and coalesce(about_text, '') <> ''
    on conflict (user_id) do update
      set about_text = excluded.about_text, updated_at = now();
    update public.privacy_settings
       set about_visibility = 'nobody', updated_at = now()
     where user_id = p_user;
    update public.profiles set about_text = null where id = p_user;
  end if;
end; $$;

create or replace function public._apply_ghost(p_user uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._ensure_privacy_row(p_user);
  update public.privacy_settings
     set ghost_mode = p_on,
         last_seen_visibility = case when p_on then 'nobody' else 'everyone' end,
         read_receipts_enabled = not p_on,
         updated_at = now()
   where user_id = p_user;
  if p_on then
    update public.profiles set is_online = false where id = p_user;
  end if;
end; $$;

create or replace function public.get_privacy_state()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.privacy_settings;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  perform public._ensure_privacy_row(auth.uid());
  select * into r from public.privacy_settings where user_id = auth.uid();
  return jsonb_build_object(
    'bio_visible', coalesce(r.about_visibility, 'everyone') <> 'nobody',
    'ghost_mode', coalesce(r.ghost_mode, false),
    'full_ghost_mode', coalesce(r.full_ghost_mode, false));
end; $$;

create or replace function public.get_my_bio()
returns text language sql security definer set search_path = public as $$
  select coalesce(
    nullif((select about_text from public.profiles where id = auth.uid()), ''),
    (select about_text from public.profile_hidden_bio where user_id = auth.uid()));
$$;

create or replace function public.set_bio_visible(p_visible boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if exists (select 1 from public.privacy_settings
              where user_id = auth.uid() and full_ghost_mode) then
    raise exception 'Turn off Full Ghost Mode to change this setting';
  end if;
  perform public._apply_bio_visibility(auth.uid(), p_visible);
  return public.get_privacy_state();
end; $$;

create or replace function public.set_ghost_mode(p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if exists (select 1 from public.privacy_settings
              where user_id = auth.uid() and full_ghost_mode) then
    raise exception 'Turn off Full Ghost Mode to change this setting';
  end if;
  perform public._apply_ghost(auth.uid(), p_on);
  return public.get_privacy_state();
end; $$;

-- Full Ghost Mode: saves the current settings, makes everything private;
-- turning it off restores exactly what the user had before.
create or replace function public.set_full_ghost_mode(p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  r public.privacy_settings;
  pr record;
  snap jsonb;
begin
  if me is null then raise exception 'Not signed in'; end if;
  perform public._ensure_privacy_row(me);
  select * into r from public.privacy_settings where user_id = me;
  select number_visibility, message_policy into pr from public.profiles where id = me;

  if p_on then
    if r.full_ghost_mode then return public.get_privacy_state(); end if;
    snap := jsonb_build_object(
      'about_visibility', coalesce(r.about_visibility, 'everyone'),
      'ghost_mode', coalesce(r.ghost_mode, false),
      'last_seen_visibility', coalesce(r.last_seen_visibility, 'everyone'),
      'read_receipts_enabled', coalesce(r.read_receipts_enabled, true),
      'number_visibility', coalesce(pr.number_visibility, 'default'),
      'message_policy', coalesce(pr.message_policy, 'everyone'));
    perform public._apply_bio_visibility(me, false);
    perform public._apply_ghost(me, true);
    update public.profiles
       set number_visibility = 'default', message_policy = 'contacts'
     where id = me;
    update public.privacy_settings
       set full_ghost_mode = true, before_full_ghost = snap, updated_at = now()
     where user_id = me;
  else
    if not coalesce(r.full_ghost_mode, false) then
      return public.get_privacy_state();
    end if;
    snap := coalesce(r.before_full_ghost, '{}'::jsonb);
    update public.privacy_settings
       set full_ghost_mode = false, updated_at = now()
     where user_id = me;
    perform public._apply_ghost(me, coalesce((snap->>'ghost_mode')::boolean, false));
    update public.privacy_settings
       set last_seen_visibility = coalesce(snap->>'last_seen_visibility', last_seen_visibility),
           read_receipts_enabled = coalesce((snap->>'read_receipts_enabled')::boolean, read_receipts_enabled),
           before_full_ghost = null,
           updated_at = now()
     where user_id = me;
    perform public._apply_bio_visibility(
      me, coalesce(snap->>'about_visibility', 'everyone') <> 'nobody');
    update public.profiles
       set number_visibility = coalesce(snap->>'number_visibility', number_visibility),
           message_policy = coalesce(snap->>'message_policy', message_policy)
     where id = me;
  end if;
  return public.get_privacy_state();
end; $$;

revoke all on function public._ensure_privacy_row(uuid) from public, anon, authenticated;
revoke all on function public._apply_bio_visibility(uuid, boolean) from public, anon, authenticated;
revoke all on function public._apply_ghost(uuid, boolean) from public, anon, authenticated;
grant execute on function public.get_privacy_state() to authenticated;
grant execute on function public.get_my_bio() to authenticated;
grant execute on function public.set_bio_visible(boolean) to authenticated;
grant execute on function public.set_ghost_mode(boolean) to authenticated;
grant execute on function public.set_full_ghost_mode(boolean) to authenticated;

------------------------------------------------------------------------
-- 2. Ghost Mode: story views by a ghost user are hidden from the owner
------------------------------------------------------------------------
alter table public.status_views
  add column if not exists hidden boolean not null default false;

create or replace function public.status_views_ghost()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.hidden := exists (select 1 from public.privacy_settings
                         where user_id = new.viewer_id and ghost_mode);
  return new;
end; $$;

drop trigger if exists status_views_ghost on public.status_views;
create trigger status_views_ghost
  before insert on public.status_views
  for each row execute function public.status_views_ghost();

-- Extra rule on top of the existing ones: hidden views are visible only
-- to the viewer themself.
drop policy if exists status_views_hide_ghost on public.status_views;
create policy status_views_hide_ghost on public.status_views
  as restrictive for select to authenticated
  using (viewer_id = auth.uid() or hidden = false);

------------------------------------------------------------------------
-- 3. "Who can message me" enforced on the server
------------------------------------------------------------------------
create or replace function public.messages_check_policy()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  c record;
  recipient uuid;
  policy text;
begin
  select type, user_a_id, user_b_id into c
    from public.conversations where id = new.conversation_id;
  if not found or coalesce(c.type, '') = 'group'
     or c.user_a_id is null or c.user_b_id is null then
    return new;
  end if;
  recipient := case when c.user_a_id = new.sender_id
                    then c.user_b_id else c.user_a_id end;
  if recipient is null or recipient = new.sender_id then return new; end if;

  select coalesce(message_policy, 'everyone') into policy
    from public.profiles where id = recipient;
  if coalesce(policy, 'everyone') <> 'contacts' then return new; end if;

  if exists (select 1 from public.contacts
              where owner_id = recipient and contact_user_id = new.sender_id)
     or exists (select 1 from public.messages
                 where conversation_id = new.conversation_id
                   and sender_id = recipient)
     or exists (select 1 from public.notifications
                 where user_id = recipient and from_user_id = new.sender_id
                   and type = 'message_request'
                   and status in ('accepted', 'approved')) then
    return new;
  end if;

  raise exception 'This person only accepts messages from their contacts. Send a message request instead.'
    using errcode = 'P0001';
end; $$;

drop trigger if exists messages_check_policy on public.messages;
create trigger messages_check_policy
  before insert on public.messages
  for each row execute function public.messages_check_policy();

------------------------------------------------------------------------
-- 4. Delete calls from MY history only (group calls included)
------------------------------------------------------------------------
create table if not exists public.call_hidden (
  user_id   uuid not null references auth.users(id) on delete cascade,
  call_id   uuid not null,
  hidden_at timestamptz not null default now(),
  primary key (user_id, call_id)
);
alter table public.call_hidden enable row level security;
drop policy if exists call_hidden_own on public.call_hidden;
create policy call_hidden_own on public.call_hidden
  for select to authenticated using (user_id = auth.uid());

create or replace function public.hide_calls(p_call_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  insert into public.call_hidden (user_id, call_id)
  select auth.uid(), unnest(p_call_ids)
  on conflict do nothing;
end; $$;
revoke all on function public.hide_calls(uuid[]) from public, anon;
grant execute on function public.hide_calls(uuid[]) to authenticated;

------------------------------------------------------------------------
-- 5. Users can delete their own profile links
------------------------------------------------------------------------
drop policy if exists links_delete_own on public.links;
create policy links_delete_own on public.links
  for delete to authenticated using (user_id = auth.uid());

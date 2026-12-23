-- 081: clears the 7 "Security Definer View" errors in the Security Advisor
-- and closes two real data leaks found while checking them.
--
-- How: each public view keeps its name and columns (the app does not
-- change), but becomes a plain view (security_invoker) that reads from a
-- copy in the app_private schema. That schema is not reachable through the
-- API, so the copies can only be used through these public views.
--
-- Leaks fixed:
--  * contacts_directory showed EVERY user's saved contacts (names and phone
--    numbers) to anyone signed in. Now it only shows your own contacts.
--  * conversation_participants_directory showed the members of EVERY chat
--    and group. Now only chats you are in.
--  * story_ring_view now also follows the story privacy rule from 075
--    (rings only for people whose stories you are allowed to see).
-- mutual_contacts_count is rewritten to read the contacts table directly,
-- since it needs the other person's contacts (number only is returned).
-- Safe to run more than once.

create schema if not exists app_private;
revoke all on schema app_private from public;
grant usage on schema app_private to anon, authenticated;

-- 1. chat_list_view (only your own chats; unchanged)
create or replace view app_private.chat_list_view as
 SELECT c.id AS conversation_id,
    c.type,
    cp.user_id AS viewer_id,
        CASE
            WHEN (c.type = 'group'::conversation_type) THEN c.name
            ELSE other_p.full_name
        END AS display_name,
        CASE
            WHEN (c.type = 'group'::conversation_type) THEN c.avatar_url
            ELSE other_p.avatar_url
        END AS display_avatar,
        CASE
            WHEN (c.type = 'group'::conversation_type) THEN NULL::boolean
            ELSE other_p.is_online
        END AS is_online,
    lm.content AS last_message_content,
    lm.message_type AS last_message_type,
    lm.sender_id AS last_message_sender_id,
    c.last_message_at,
    cp.is_muted,
    cp.is_archived,
    cp.is_pinned,
    COALESCE(unread.unread_count, (0)::bigint) AS unread_count,
    other_p.id AS other_user_id,
    cp.left_at,
    COALESCE(cp.private_lock, false) AS is_locked
   FROM ((((public.conversations c
     JOIN public.conversation_participants cp ON (((cp.conversation_id = c.id) AND (cp.user_id = auth.uid()))))
     LEFT JOIN LATERAL ( SELECT p.id,
            p.full_name,
            p.avatar_url,
            p.is_online
           FROM (public.conversation_participants other_cp
             JOIN public.profiles p ON ((p.id = other_cp.user_id)))
          WHERE ((other_cp.conversation_id = c.id) AND (other_cp.user_id <> auth.uid()) AND (c.type = 'direct'::conversation_type))
         LIMIT 1) other_p ON (true))
     LEFT JOIN LATERAL ( SELECT m.content,
            m.message_type,
            m.sender_id
           FROM public.messages m
          WHERE ((m.conversation_id = c.id) AND (m.is_deleted = false))
          ORDER BY m.created_at DESC
         LIMIT 1) lm ON (true))
     LEFT JOIN LATERAL ( SELECT count(*) AS unread_count
           FROM public.messages m2
          WHERE ((m2.conversation_id = c.id) AND (m2.sender_id <> auth.uid()) AND (m2.created_at > COALESCE(cp.last_read_at, '1970-01-01 00:00:00+00'::timestamp with time zone)) AND (m2.is_deleted = false))) unread ON (true))
  WHERE (cp.left_at IS NULL);

-- 2. contacts_directory (FIXED: your own contacts only)
create or replace view app_private.contacts_directory as
 SELECT c.id AS contact_id,
    c.owner_id,
    c.contact_user_id,
    c.saved_name,
    c.phone_number,
    p.avatar_url,
    p.is_online,
    p.full_name,
    c.is_favorite
   FROM (public.contacts c
     LEFT JOIN public.profiles p ON ((p.id = c.contact_user_id)))
  WHERE c.owner_id = auth.uid()
    AND ((c.contact_user_id IS NULL)
         OR (NOT (c.contact_user_id IN ( SELECT public.pcl_locked_peers() AS pcl_locked_peers))));

-- 3. conversation_participants_directory (FIXED: chats you are in only)
create or replace view app_private.conversation_participants_directory as
 SELECT DISTINCT ON (cp.conversation_id, cp.user_id) cp.id AS participant_id,
    cp.conversation_id,
    cp.user_id,
    cp.role,
    p.full_name,
    p.avatar_url
   FROM (public.conversation_participants cp
     JOIN public.profiles p ON ((p.id = cp.user_id)))
  WHERE cp.conversation_id IN (select me.conversation_id from public.conversation_participants me
                                where me.user_id = auth.uid())
  ORDER BY cp.conversation_id, cp.user_id, cp.id;

-- 4. incoming_calls_for_user (unchanged)
create or replace view app_private.incoming_calls_for_user as
 SELECT c.id AS call_id,
    c.conversation_id,
    c.caller_id,
    c.call_type,
    c.status,
    c.started_at,
    p.full_name AS caller_name,
    p.avatar_url AS caller_avatar
   FROM ((public.calls c
     JOIN public.conversation_participants cp ON ((cp.conversation_id = c.conversation_id)))
     JOIN public.profiles p ON ((p.id = c.caller_id)))
  WHERE ((cp.user_id = auth.uid()) AND (c.caller_id <> auth.uid()) AND (c.status = 'ringing'::call_status) AND (c.started_at > (now() - '00:00:45'::interval)))
  ORDER BY c.started_at DESC
 LIMIT 1;

-- 5. private_story_ring_view (unchanged)
create or replace view app_private.private_story_ring_view as
 SELECT DISTINCT ON (s.user_id) s.user_id,
    p.full_name,
    p.avatar_url,
    (EXISTS ( SELECT 1
           FROM public.statuses s2
          WHERE ((s2.user_id = s.user_id) AND (s2.expires_at > now()) AND (NOT (EXISTS ( SELECT 1
                   FROM public.status_views sv
                  WHERE ((sv.status_id = s2.id) AND (sv.viewer_id = auth.uid())))))))) AS has_unviewed,
    p.is_online
   FROM (public.statuses s
     JOIN public.profiles p ON ((p.id = s.user_id)))
  WHERE ((s.expires_at > now()) AND (s.user_id IN ( SELECT public.pcl_locked_peers() AS pcl_locked_peers)))
  ORDER BY s.user_id, s.created_at DESC;

-- 6. profiles_public (unchanged: public directory, phone only when allowed)
create or replace view app_private.profiles_public as
 SELECT id,
    full_name,
    username,
    avatar_url,
        CASE
            WHEN (id = auth.uid()) THEN phone_number
            WHEN (number_visibility = 'everyone'::text) THEN phone_number
            WHEN (EXISTS ( SELECT 1
               FROM public.contacts c
              WHERE ((c.owner_id = auth.uid()) AND (c.contact_user_id = p.id) AND (c.phone_number IS NOT NULL)))) THEN phone_number
            ELSE NULL::text
        END AS phone_number
   FROM public.profiles p;

-- 7. story_ring_view (FIXED: follows the story privacy rule)
create or replace view app_private.story_ring_view as
 SELECT DISTINCT ON (s.user_id) s.user_id,
    p.full_name,
    p.avatar_url,
    (EXISTS ( SELECT 1
           FROM public.statuses s2
          WHERE ((s2.user_id = s.user_id) AND (s2.expires_at > now()) AND (NOT (EXISTS ( SELECT 1
                   FROM public.status_views sv
                  WHERE ((sv.status_id = s2.id) AND (sv.viewer_id = auth.uid())))))))) AS has_unviewed,
    p.is_online
   FROM ((public.statuses s
     JOIN public.profiles p ON ((p.id = s.user_id)))
     JOIN public.contacts c ON (((c.owner_id = auth.uid()) AND (c.contact_user_id = s.user_id))))
  WHERE ((s.expires_at > now())
         AND public.can_view_stories_of(s.user_id)
         AND ((NOT (s.user_id IN ( SELECT public.pcl_locked_peers() AS pcl_locked_peers))) OR COALESCE(( SELECT profiles.show_locked_stories_in_normal
           FROM public.profiles
          WHERE (profiles.id = auth.uid())), false)))
  ORDER BY s.user_id, s.created_at DESC;

-- Only these views in app_private may be read, and only by app users.
do $$
declare v text;
begin
  foreach v in array array['chat_list_view', 'contacts_directory', 'conversation_participants_directory',
                           'incoming_calls_for_user', 'private_story_ring_view', 'profiles_public',
                           'story_ring_view'] loop
    execute format('revoke all on app_private.%I from public', v);
    execute format('grant select on app_private.%I to anon, authenticated, service_role', v);
    -- The public view: same name and columns, now a plain (invoker) view.
    execute format('create or replace view public.%I with (security_invoker = on) as select * from app_private.%I', v, v);
  end loop;
end $$;

-- Mutual contacts number: reads the contacts table directly (it needs the
-- other person's list; only a count is returned).
create or replace function public.mutual_contacts_count(p_other uuid)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select count(distinct mine.contact_user_id)::int
    from public.contacts mine
    join public.contacts theirs
      on theirs.contact_user_id = mine.contact_user_id
     and theirs.owner_id = p_other
   where auth.uid() is not null
     and mine.owner_id = auth.uid()
     and mine.contact_user_id is not null
     and mine.contact_user_id <> auth.uid()
     and mine.contact_user_id <> p_other;
$$;
revoke all on function public.mutual_contacts_count(uuid) from public, anon;
grant execute on function public.mutual_contacts_count(uuid) to authenticated;

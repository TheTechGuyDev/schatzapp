-- 029: "Restrict Media" per member (others can't save or screenshot my
-- media in a group), plus story video uploads (.mov) in chat-media.
-- Safe to run more than once.

------------------------------------------------------------------------
-- 1. Per-member media restriction
------------------------------------------------------------------------
alter table public.conversation_participants
  add column if not exists restrict_my_media boolean not null default false;

create or replace function public.set_my_media_restricted(
  p_conversation_id uuid, p_on boolean)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  update public.conversation_participants
     set restrict_my_media = coalesce(p_on, false)
   where conversation_id = p_conversation_id
     and user_id = auth.uid();
  if not found then raise exception 'You are not in this chat'; end if;
  return coalesce(p_on, false);
end; $$;
revoke all on function public.set_my_media_restricted(uuid, boolean) from public, anon;
grant execute on function public.set_my_media_restricted(uuid, boolean) to authenticated;

-- Group-wide switch (admins) and the members who restricted their own media.
create or replace function public.get_media_restrictions(p_conversation_id uuid)
returns table (group_restricted boolean, restricted_senders uuid[])
language sql stable security definer set search_path = public as $$
  select coalesce(c.restrict_media, false),
         coalesce(array(
           select cp.user_id from public.conversation_participants cp
            where cp.conversation_id = c.id and cp.restrict_my_media = true
         ), '{}'::uuid[])
    from public.conversations c
   where c.id = p_conversation_id
     and exists (select 1 from public.conversation_participants me
                  where me.conversation_id = c.id and me.user_id = auth.uid());
$$;
revoke all on function public.get_media_restrictions(uuid) from public, anon;
grant execute on function public.get_media_restrictions(uuid) to authenticated;

------------------------------------------------------------------------
-- 2. Story videos: make sure the chat-media bucket accepts iPhone videos
--    (.mov) and files up to 50 MB. Only loosens limits that are set lower.
------------------------------------------------------------------------
update storage.buckets
   set file_size_limit = 52428800
 where id = 'chat-media'
   and file_size_limit is not null
   and file_size_limit < 52428800;

update storage.buckets
   set allowed_mime_types = (
         select array(select distinct unnest(
           allowed_mime_types || array['video/quicktime', 'video/mp4', 'image/jpeg']::text[])))
       )
 where id = 'chat-media'
   and allowed_mime_types is not null
   and not (allowed_mime_types @> array['video/quicktime', 'video/mp4']::text[]);

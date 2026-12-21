-- 073: Exact unread counts for the chat list.
-- The chat list badge showed 1 however many messages were waiting. This
-- counts every message from other people since I last read the chat.
create or replace function public.my_unread_counts()
returns table (conversation_id uuid, unread bigint)
language sql
stable
security definer
set search_path = public
as $$
  select cp.conversation_id,
         count(m.id) as unread
    from public.conversation_participants cp
    join public.messages m
      on m.conversation_id = cp.conversation_id
     and m.sender_id <> cp.user_id
     and m.created_at > coalesce(cp.last_read_at, cp.joined_at, '-infinity'::timestamptz)
     and coalesce(m.is_deleted, false) = false
     and not (cp.user_id::text = any (coalesce(m.deleted_for_user_ids::text[], '{}')))
   where cp.user_id = auth.uid()
     and cp.left_at is null
   group by cp.conversation_id
$$;
revoke all on function public.my_unread_counts() from public, anon;
grant execute on function public.my_unread_counts() to authenticated;

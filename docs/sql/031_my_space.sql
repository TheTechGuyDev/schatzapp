-- 031: My Space (a private chat with yourself). Finds or creates it.
-- Safe to run more than once.

create or replace function public.my_space_conversation()
returns uuid language plpgsql security definer set search_path = public as $$
declare
  me  uuid := auth.uid();
  cid uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;

  select c.id into cid
    from public.conversations c
   where c.user_a_id = me and c.user_b_id = me
     and c.deleted_at is null
   order by c.created_at
   limit 1;

  if cid is null then
    insert into public.conversations (type, user_a_id, user_b_id, created_by)
    values ('direct', me, me, me)
    returning id into cid;
  end if;

  -- Make sure I am in it (needed to send and read messages).
  if not exists (select 1 from public.conversation_participants
                  where conversation_id = cid and user_id = me) then
    insert into public.conversation_participants (conversation_id, user_id)
    values (cid, me)
    on conflict do nothing;
  end if;

  return cid;
end; $$;

revoke all on function public.my_space_conversation() from public, anon;
grant execute on function public.my_space_conversation() to authenticated;

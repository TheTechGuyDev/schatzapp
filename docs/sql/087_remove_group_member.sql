-- 087: group admins can remove a member from the member ... menu.
-- The creator can't be removed. Removed members can be added again.

create or replace function public.remove_group_member(
  p_conversation_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
  v_creator uuid;
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;
  if p_user_id = v_me then
    raise exception 'Use Exit group to leave';
  end if;

  if not exists (
    select 1 from public.conversation_participants
    where conversation_id = p_conversation_id
      and user_id = v_me
      and role = 'admin'
      and left_at is null
  ) then
    raise exception 'Only group admins can remove members';
  end if;

  select created_by into v_creator
  from public.conversations
  where id = p_conversation_id;

  if v_creator is not null and v_creator = p_user_id then
    raise exception 'The group creator cannot be removed';
  end if;

  delete from public.conversation_participants
  where conversation_id = p_conversation_id
    and user_id = p_user_id;
end;
$$;

revoke all on function public.remove_group_member(uuid, uuid) from public, anon;
grant execute on function public.remove_group_member(uuid, uuid) to authenticated, service_role;

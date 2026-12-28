-- 086: "Delete for me" works on other people's messages.
-- The app used to update the other person's row directly, which RLS blocks
-- (only the sender may update a message). This function adds the caller to
-- deleted_for_user_ids for messages in chats they belong to.

create or replace function public.hide_messages_for_me(p_ids text[])
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
  v_type text;
  v_count integer := 0;
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;

  select c.udt_name into v_type
  from information_schema.columns c
  where c.table_schema = 'public'
    and c.table_name = 'messages'
    and c.column_name = 'deleted_for_user_ids';

  if v_type = '_uuid' then
    update public.messages m
       set deleted_for_user_ids =
             array_append(coalesce(m.deleted_for_user_ids, '{}'), v_me)
     where m.id::text = any (p_ids)
       and not (v_me = any (coalesce(m.deleted_for_user_ids, '{}')))
       and exists (
         select 1 from public.conversation_participants cp
         where cp.conversation_id = m.conversation_id
           and cp.user_id::text = v_me::text);
  else
    update public.messages m
       set deleted_for_user_ids =
             array_append(coalesce(m.deleted_for_user_ids, '{}'), v_me::text)
     where m.id::text = any (p_ids)
       and not (v_me::text = any (coalesce(m.deleted_for_user_ids, '{}')))
       and exists (
         select 1 from public.conversation_participants cp
         where cp.conversation_id = m.conversation_id
           and cp.user_id::text = v_me::text);
  end if;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.hide_messages_for_me(text[]) from public, anon;
grant execute on function public.hide_messages_for_me(text[]) to authenticated, service_role;

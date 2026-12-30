-- 101: details for the incoming call banner.
-- People added to a call could not read the call, so their banner showed a
-- normal "Incoming Call". This function gives them only what the banner
-- needs, and only for a call they are in or being called to.

create or replace function public.incoming_call_info(p_call_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  c record;
  v_gname text;
  v_gavatar text;
  v_joined uuid[];
begin
  if v_me is null then
    return null;
  end if;

  select * into c from public.calls where id = p_call_id;
  if not found then
    return null;
  end if;

  -- Only someone in this call, or being called to it.
  if not (
       c.caller_id = v_me
    or c.callee_id = v_me
    or v_me = any(coalesce(c.invited_user_ids, '{}'::uuid[]))
    or exists (select 1 from public.call_participants
                where call_id = p_call_id and user_id = v_me)
    or exists (select 1 from public.active_incoming_calls
                where call_id = p_call_id and user_id = v_me)
  ) then
    return null;
  end if;

  if c.conversation_id is not null then
    select name, avatar_url into v_gname, v_gavatar
      from public.conversations
     where id = c.conversation_id and type::text = 'group';
  end if;

  select coalesce(array_agg(user_id order by joined_at), '{}') into v_joined
    from public.call_participants
   where call_id = p_call_id
     and joined_at is not null
     and left_at is null;

  return jsonb_build_object(
    'is_group', coalesce(c.is_group, false),
    'caller_id', c.caller_id,
    'conversation_id', c.conversation_id,
    'group_name', v_gname,
    'group_avatar', v_gavatar,
    'joined', to_jsonb(v_joined),
    'invited', to_jsonb(coalesce(c.invited_user_ids, '{}'::uuid[]))
  );
end;
$$;

revoke all on function public.incoming_call_info(uuid) from public, anon;
grant execute on function public.incoming_call_info(uuid) to authenticated;

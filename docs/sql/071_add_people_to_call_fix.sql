-- 071: Fix "column invited_user_ids is of type uuid[] but expression is of
-- type text[]" when adding people to an ongoing call (027 built the list as
-- text). Same function, the list is now built as uuid[].

create or replace function public.add_people_to_call(
  p_call_id uuid,
  p_user_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_call record;
  v_name text;
  v_avatar text;
  v_n integer := 0;
  u uuid;
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;
  if p_user_ids is null or cardinality(p_user_ids) = 0 then
    return 0;
  end if;
  if cardinality(p_user_ids) > 32 then
    raise exception 'Too many people at once.';
  end if;

  select * into v_call from public.calls where id = p_call_id;
  if not found
     or coalesce(v_call.status::text, '') in ('ended', 'missed', 'declined') then
    raise exception 'This call has ended.';
  end if;
  if not exists (
    select 1 from public.call_participants
     where call_id = p_call_id and user_id = v_me and left_at is null) then
    raise exception 'You are not in this call.';
  end if;
  if coalesce(v_call.is_group, false) and v_call.caller_id <> v_me then
    raise exception 'Only the person who started the call can add people.';
  end if;

  select full_name, avatar_url into v_name, v_avatar
    from public.profiles where id = v_me;

  update public.calls
     set is_group = true,
         invited_user_ids = (
           -- invited_user_ids is uuid[]: build it from uuids.
           select array_agg(distinct x::uuid)
             from unnest(coalesce(v_call.invited_user_ids::text[], '{}')
                         || p_user_ids::text[]) as x)
   where id = p_call_id;

  foreach u in array p_user_ids loop
    continue when u = v_me;
    delete from public.active_incoming_calls
     where user_id = u and call_id = p_call_id;
    begin
      insert into public.active_incoming_calls
        (user_id, call_id, conversation_id, caller_id, caller_name,
         caller_avatar, call_type, status, agora_channel_name, updated_at)
      values
        (u, p_call_id, null, v_me, v_name, v_avatar, v_call.call_type,
         'ringing', v_call.agora_channel_name, now());
    exception when unique_violation then
      -- They had an older ring waiting: replace it with this call.
      update public.active_incoming_calls
         set call_id = p_call_id, conversation_id = null, caller_id = v_me,
             caller_name = v_name, caller_avatar = v_avatar,
             call_type = v_call.call_type, status = 'ringing',
             agora_channel_name = v_call.agora_channel_name, updated_at = now()
       where user_id = u;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function public.add_people_to_call(uuid, uuid[]) from public, anon;
grant execute on function public.add_people_to_call(uuid, uuid[]) to authenticated;

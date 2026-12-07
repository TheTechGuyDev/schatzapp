-- 027: Adding people to a call, done by the server in one step.
-- Fixes "Could not add people": the app no longer needs permission to
-- change the call or ring people itself. Either person in a one-to-one
-- call can add someone (it becomes a group call); in a group call only
-- the person who started it can add. Safe to run more than once.

create or replace function public.make_call_group(p_call_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if not exists (
    select 1 from public.call_participants
     where call_id = p_call_id and user_id = auth.uid() and left_at is null) then
    raise exception 'You are not in this call';
  end if;
  update public.calls
     set is_group = true
   where id = p_call_id
     and coalesce(status::text, '') not in ('ended', 'missed', 'declined');
  return found;
end;
$$;
revoke all on function public.make_call_group(uuid) from public, anon;
grant execute on function public.make_call_group(uuid) to authenticated;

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
           select array_agg(distinct x)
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

-- Edit group name and bio (group admins only).
create or replace function public.update_group_info(
  p_conversation_id uuid, p_name text, p_description text)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text := btrim(coalesce(p_name, ''));
begin
  if not public._is_group_admin(p_conversation_id, auth.uid()) then
    raise exception 'Only group admins can edit the group';
  end if;
  if v_name = '' then raise exception 'Group name cannot be empty'; end if;
  if length(v_name) > 80 then raise exception 'Group name is too long'; end if;
  if length(coalesce(p_description, '')) > 500 then
    raise exception 'Group bio is too long';
  end if;
  update public.conversations
     set name = v_name,
         description = nullif(btrim(coalesce(p_description, '')), ''),
         updated_at = now()
   where id = p_conversation_id and type = 'group';
end; $$;
revoke all on function public.update_group_info(uuid, text, text) from public, anon;
grant execute on function public.update_group_info(uuid, text, text) to authenticated;

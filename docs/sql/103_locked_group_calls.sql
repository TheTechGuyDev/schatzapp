-- 103: calls in locked groups, and joining a group call later.
-- * Groups where only admins can send messages: only admins can start calls.
-- * group_ongoing_call(conv): the call going on in a group, for the
--   "Join Call" bubble.
-- * my_ongoing_group_calls() and rejoin_group_call(call) now also cover
--   people who missed the incoming call (not only people who left).

-- Who may join a group call: someone who was in it (not removed), someone
-- called to it, or a member of the call's group chat.
create or replace function public._can_join_group_call(p_call_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.calls c
     where c.id = p_call_id
       and coalesce(c.is_group, false)
       and not exists (select 1 from public.call_participants r
                        where r.call_id = c.id and r.user_id = p_user
                          and coalesce(r.status::text, '') = 'removed')
       and (
            exists (select 1 from public.call_participants p
                     where p.call_id = c.id and p.user_id = p_user)
         or p_user = any(coalesce(c.invited_user_ids, '{}'::uuid[]))
         or exists (select 1 from public.conversation_participants cp
                     where cp.conversation_id = c.conversation_id
                       and cp.user_id = p_user and cp.left_at is null)
       )
  );
$$;

-- People still connected to a call (the app checks in every 20 seconds).
create or replace function public._group_call_people(p_call_id uuid, p_except uuid)
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(p.user_id order by p.joined_at), '{}')
    from public.call_participants p
   where p.call_id = p_call_id
     and p.user_id <> coalesce(p_except, '00000000-0000-0000-0000-000000000000'::uuid)
     and p.joined_at is not null
     and p.left_at is null
     and coalesce(p.last_seen_at, p.joined_at) > now() - interval '2 minutes';
$$;

drop function if exists public.my_ongoing_group_calls();
create or replace function public.my_ongoing_group_calls()
returns table (
  call_id uuid,
  call_type text,
  agora_channel_name text,
  conversation_id uuid,
  group_name text,
  group_avatar text,
  caller_id uuid,
  in_call int,
  people uuid[]
)
language sql
stable
security definer
set search_path = public
as $$
  select c.id,
         c.call_type::text,
         c.agora_channel_name,
         c.conversation_id,
         case when cv.type::text = 'group' then cv.name end,
         case when cv.type::text = 'group' then cv.avatar_url end,
         c.caller_id,
         cardinality(a.ids),
         a.ids
    from public.calls c
    left join public.conversations cv on cv.id = c.conversation_id
    cross join lateral (select public._group_call_people(c.id, auth.uid()) as ids) a
   where coalesce(c.is_group, false)
     and c.ended_at is null
     and c.status::text not in ('ended', 'missed', 'declined', 'cancelled')
     and coalesce(c.started_at, c.ringing_at) > now() - interval '12 hours'
     and cardinality(a.ids) >= 1
     -- not in it right now
     and not exists (select 1 from public.call_participants m
                      where m.call_id = c.id and m.user_id = auth.uid()
                        and m.joined_at is not null and m.left_at is null)
     and public._can_join_group_call(c.id, auth.uid())
   order by coalesce(c.started_at, c.ringing_at) desc nulls last;
$$;

create or replace function public.group_ongoing_call(p_conversation_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
           'call_id', c.id,
           'call_type', c.call_type::text,
           'group_name', cv.name,
           'group_avatar', cv.avatar_url,
           'in_call', cardinality(public._group_call_people(c.id, auth.uid())))
    from public.calls c
    join public.conversations cv on cv.id = c.conversation_id
   where c.conversation_id = p_conversation_id
     and coalesce(c.is_group, false)
     and c.ended_at is null
     and c.status::text not in ('ended', 'missed', 'declined', 'cancelled')
     and coalesce(c.started_at, c.ringing_at) > now() - interval '12 hours'
     and cardinality(public._group_call_people(c.id, auth.uid())) >= 1
     and not exists (select 1 from public.call_participants m
                      where m.call_id = c.id and m.user_id = auth.uid()
                        and m.joined_at is not null and m.left_at is null)
     and public._can_join_group_call(c.id, auth.uid())
   order by coalesce(c.started_at, c.ringing_at) desc nulls last
   limit 1;
$$;

create or replace function public.rejoin_group_call(p_call_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  c record;
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;

  select * into c from public.calls where id = p_call_id;
  if not found or not coalesce(c.is_group, false) then
    raise exception 'This call is not available';
  end if;
  if c.ended_at is not null
     or c.status::text in ('ended', 'missed', 'declined', 'cancelled') then
    raise exception 'This call has ended';
  end if;
  if not public._can_join_group_call(p_call_id, v_me) then
    raise exception 'You cannot join this call';
  end if;
  if cardinality(public._group_call_people(p_call_id, v_me)) < 1 then
    raise exception 'This call has ended';
  end if;

  update public.call_participants
     set left_at = null,
         joined_at = now(),
         last_seen_at = now(),
         status = 'joined'
   where call_id = p_call_id and user_id = v_me;
  if not found then
    insert into public.call_participants (call_id, user_id, joined_at, last_seen_at, status)
    values (p_call_id, v_me, now(), now(), 'joined');
  end if;

  -- The incoming banner is no longer needed.
  delete from public.active_incoming_calls
   where call_id = p_call_id and user_id = v_me;

  return jsonb_build_object(
    'call_id', c.id,
    'call_type', c.call_type::text,
    'agora_channel_name', c.agora_channel_name,
    'conversation_id', c.conversation_id);
end;
$$;

-- Locked group: only admins can start a call.
create or replace function public._guard_locked_group_call()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.conversation_id is not null
     and exists (select 1 from public.conversations
                  where id = new.conversation_id
                    and type::text = 'group'
                    and coalesce(only_admins_send, false))
     and not exists (select 1 from public.conversation_participants
                      where conversation_id = new.conversation_id
                        and user_id = new.caller_id
                        and left_at is null
                        and role::text = 'admin') then
    raise exception 'Only admins can start calls in this group';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_locked_group_call on public.calls;
create trigger trg_guard_locked_group_call
  before insert on public.calls
  for each row execute function public._guard_locked_group_call();

revoke all on function public._can_join_group_call(uuid, uuid) from public, anon, authenticated;
revoke all on function public._group_call_people(uuid, uuid) from public, anon, authenticated;
revoke all on function public.my_ongoing_group_calls() from public, anon;
revoke all on function public.group_ongoing_call(uuid) from public, anon;
revoke all on function public.rejoin_group_call(uuid) from public, anon;
grant execute on function public.my_ongoing_group_calls() to authenticated;
grant execute on function public.group_ongoing_call(uuid) to authenticated;
grant execute on function public.rejoin_group_call(uuid) to authenticated;

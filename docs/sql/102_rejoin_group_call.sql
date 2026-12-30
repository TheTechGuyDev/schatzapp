-- 102: rejoin a group call you left while others are still in it.
-- my_ongoing_group_calls(): group calls I was in and left, that still have
--   at least one person in them (for the Calls tab notice).
-- rejoin_group_call(call): puts me back in such a call.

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
         a.n::int,
         a.ids
    from public.calls c
    join public.call_participants me
      on me.call_id = c.id
     and me.user_id = auth.uid()
     and me.left_at is not null
     and coalesce(me.status::text, '') <> 'removed'
    left join public.conversations cv on cv.id = c.conversation_id
    cross join lateral (
      select count(*) as n, array_agg(p.user_id order by p.joined_at) as ids
        from public.call_participants p
       where p.call_id = c.id
         and p.joined_at is not null
         and p.left_at is null
         and p.user_id <> auth.uid()
         -- still connected (the app checks in every 20 seconds)
         and coalesce(p.last_seen_at, p.joined_at) > now() - interval '2 minutes'
    ) a
   where coalesce(c.is_group, false)
     and c.ended_at is null
     and c.status::text not in ('ended', 'missed', 'declined', 'cancelled')
     and coalesce(c.started_at, c.ringing_at) > now() - interval '12 hours'
     and a.n >= 1
   order by coalesce(c.started_at, c.ringing_at) desc nulls last;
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

  -- Only people who were in this call can come back (not someone removed).
  if not exists (select 1 from public.call_participants
                  where call_id = p_call_id and user_id = v_me
                    and coalesce(status::text, '') <> 'removed') then
    raise exception 'You were not in this call';
  end if;

  -- Someone must still be in it.
  if not exists (select 1 from public.call_participants
                  where call_id = p_call_id and user_id <> v_me
                    and joined_at is not null and left_at is null
                    and coalesce(last_seen_at, joined_at) > now() - interval '2 minutes') then
    raise exception 'This call has ended';
  end if;

  update public.call_participants
     set left_at = null,
         joined_at = now(),
         last_seen_at = now(),
         status = 'joined'
   where call_id = p_call_id and user_id = v_me;

  return jsonb_build_object(
    'call_id', c.id,
    'call_type', c.call_type::text,
    'agora_channel_name', c.agora_channel_name,
    'conversation_id', c.conversation_id);
end;
$$;

revoke all on function public.my_ongoing_group_calls() from public, anon;
revoke all on function public.rejoin_group_call(uuid) from public, anon;
grant execute on function public.my_ongoing_group_calls() to authenticated;
grant execute on function public.rejoin_group_call(uuid) to authenticated;

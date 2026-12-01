-- 015: Scheduled calls that work for every chat member, with live updates.
-- Run once in the Supabase SQL Editor.

-- Members of a chat can see its scheduled calls (adds to existing rules).
alter table public.scheduled_calls enable row level security;

drop policy if exists scheduled_calls_select_members on public.scheduled_calls;
create policy scheduled_calls_select_members on public.scheduled_calls
  for select to authenticated
  using (exists (
    select 1 from public.conversation_participants cp
     where cp.conversation_id = scheduled_calls.conversation_id
       and cp.user_id = auth.uid()
       and cp.left_at is null));

-- Live updates in the app (only if not added yet).
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public' and tablename = 'scheduled_calls') then
    alter publication supabase_realtime add table public.scheduled_calls;
  end if;
exception when undefined_object then
  null; -- no realtime publication on this project
end $$;

-- Schedule a call in a chat I am a member of; posts a note in the chat.
drop function if exists public.schedule_call(uuid, text, text, timestamptz);
create or replace function public.schedule_call(
  p_conversation_id uuid,
  p_title text,
  p_call_type text,
  p_scheduled_at timestamptz,
  p_label text default null  -- the time as the user sees it, for the chat note
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  new_id uuid;
  kind text := case when p_call_type = 'video' then 'video' else 'voice' end;
  t text := nullif(trim(coalesce(p_title, '')), '');
begin
  if me is null then raise exception 'Not signed in'; end if;
  if not exists (select 1 from public.conversation_participants
                  where conversation_id = p_conversation_id
                    and user_id = me and left_at is null) then
    raise exception 'You are not a member of this chat';
  end if;
  if p_scheduled_at < now() - interval '1 minute' then
    raise exception 'Pick a time in the future';
  end if;
  if p_scheduled_at > now() + interval '366 days' then
    raise exception 'Pick a time within the next year';
  end if;
  if t is not null and length(t) > 80 then t := left(t, 80); end if;

  insert into public.scheduled_calls
    (conversation_id, creator_id, title, call_type, scheduled_at, status)
  values (p_conversation_id, me, t, kind, p_scheduled_at, 'scheduled')
  returning id into new_id;

  begin
    insert into public.messages (conversation_id, sender_id, message_type, content)
    values (p_conversation_id, me, 'text',
            'Scheduled ' || kind || ' call' ||
            coalesce(' (' || t || ')', '') || ': ' ||
            coalesce(nullif(trim(p_label), ''),
                     to_char(p_scheduled_at at time zone 'UTC', 'Dy DD Mon, HH24:MI') || ' UTC'));
  exception when others then
    null; -- the call is still scheduled even if the chat note fails
  end;
  return new_id;
end; $$;

-- The creator can cancel; it disappears for everyone.
create or replace function public.cancel_scheduled_call(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  update public.scheduled_calls
     set status = 'cancelled'
   where id = p_id and creator_id = auth.uid() and status = 'scheduled';
  if not found then
    raise exception 'Only the person who scheduled this call can cancel it';
  end if;
end; $$;

-- Mark as started when someone starts it from the list.
create or replace function public.start_scheduled_call(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.scheduled_calls s
     set status = 'started'
   where s.id = p_id and s.status = 'scheduled'
     and exists (select 1 from public.conversation_participants cp
                  where cp.conversation_id = s.conversation_id
                    and cp.user_id = auth.uid() and cp.left_at is null);
end; $$;

-- Upcoming calls in all my chats (scheduled by me or by others).
create or replace function public.list_scheduled_calls()
returns table (
  id uuid, conversation_id uuid, creator_id uuid, creator_name text,
  title text, call_type text, scheduled_at timestamptz, status text
)
language sql security definer set search_path = public as $$
  select s.id, s.conversation_id, s.creator_id,
         coalesce(nullif(p.full_name, ''), p.username, 'Someone') as creator_name,
         s.title, s.call_type, s.scheduled_at, s.status
    from public.scheduled_calls s
    join public.conversation_participants cp
      on cp.conversation_id = s.conversation_id
     and cp.user_id = auth.uid() and cp.left_at is null
    left join public.profiles p on p.id = s.creator_id
   where s.status = 'scheduled'
     and s.scheduled_at > now() - interval '2 hours'
   order by s.scheduled_at asc
   limit 100;
$$;

revoke all on function public.schedule_call(uuid, text, text, timestamptz, text) from public, anon;
revoke all on function public.cancel_scheduled_call(uuid) from public, anon;
revoke all on function public.start_scheduled_call(uuid) from public, anon;
revoke all on function public.list_scheduled_calls() from public, anon;
grant execute on function public.schedule_call(uuid, text, text, timestamptz, text) to authenticated;
grant execute on function public.cancel_scheduled_call(uuid) to authenticated;
grant execute on function public.start_scheduled_call(uuid) to authenticated;
grant execute on function public.list_scheduled_calls() to authenticated;

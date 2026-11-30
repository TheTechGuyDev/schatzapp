-- 010: Do Not Disturb hours + Disappearing messages
-- Safe to run more than once.

-- 1) Do Not Disturb quiet hours (do_not_disturb_enabled already exists)
alter table public.profiles
  add column if not exists do_not_disturb_start time,
  add column if not exists do_not_disturb_end   time;

-- 2) Disappearing messages: per chat setting + expiry on each new message
alter table public.conversations
  add column if not exists disappearing_seconds integer not null default 0;

alter table public.messages
  add column if not exists expires_at timestamptz;

create index if not exists messages_expires_at_idx
  on public.messages (expires_at)
  where expires_at is not null;

-- Stamp expires_at on new messages when the chat has it turned on
create or replace function public.messages_set_expires_at()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_secs integer;
begin
  select disappearing_seconds into v_secs
  from public.conversations
  where id = new.conversation_id;

  if coalesce(v_secs, 0) > 0 and new.expires_at is null then
    new.expires_at := coalesce(new.created_at, now()) + make_interval(secs => v_secs);
  end if;
  return new;
end;
$$;

drop trigger if exists trg_messages_set_expires_at on public.messages;
create trigger trg_messages_set_expires_at
  before insert on public.messages
  for each row execute function public.messages_set_expires_at();

-- Any active member of the chat can change the setting
create or replace function public.set_disappearing_messages(
  p_conversation_id uuid,
  p_seconds integer
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if p_seconds not in (0, 86400, 604800, 7776000) then
    raise exception 'Choose Off, 24 hours, 7 days or 90 days';
  end if;
  if not exists (
    select 1 from public.conversation_participants
    where conversation_id = p_conversation_id
      and user_id = auth.uid()
      and left_at is null
  ) then
    raise exception 'You are not in this chat';
  end if;

  update public.conversations
     set disappearing_seconds = p_seconds
   where id = p_conversation_id;

  return p_seconds;
end;
$$;

revoke all on function public.set_disappearing_messages(uuid, integer) from public;
grant execute on function public.set_disappearing_messages(uuid, integer) to authenticated;

-- Remove expired messages (the app already hides them; this frees storage)
create or replace function public.purge_expired_messages()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  perform set_config('app.pcl_rpc', '1', true); -- allow guarded deletes
  delete from public.messages
   where expires_at is not null and expires_at < now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.purge_expired_messages() from public;

-- Run the purge every 15 minutes when pg_cron is available
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'purge_expired_messages';
    perform cron.schedule('purge_expired_messages', '*/15 * * * *',
                          'select public.purge_expired_messages();');
  end if;
end;
$$;

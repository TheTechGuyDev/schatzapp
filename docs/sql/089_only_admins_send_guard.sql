-- 089: "Only admins can send messages" is enforced on the server too.
-- The app hides the input bar; this stops a non-admin from sending through
-- the API. Call logs and system messages are not affected.

create or replace function public._guard_only_admins_send()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if auth.uid() is null then
    return new; -- server jobs
  end if;
  if coalesce(new.message_type::text, 'text') not in
     ('text', 'image', 'image_group', 'video', 'document', 'sticker',
      'voice_note', 'audio', 'gif', 'location', 'contact') then
    return new;
  end if;
  if exists (
    select 1 from public.conversations c
    where c.id = new.conversation_id
      and c.type = 'group'
      and coalesce(c.only_admins_send, false)
  ) and not exists (
    select 1 from public.conversation_participants cp
    where cp.conversation_id = new.conversation_id
      and cp.user_id = auth.uid()
      and cp.role = 'admin'
  ) then
    raise exception 'Only admins can send messages in this group';
  end if;
  return new;
end;
$$;

revoke all on function public._guard_only_admins_send() from public, anon, authenticated;

drop trigger if exists trg_guard_only_admins_send on public.messages;
create trigger trg_guard_only_admins_send
  before insert on public.messages
  for each row execute function public._guard_only_admins_send();

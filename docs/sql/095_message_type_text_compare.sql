-- 095: URGENT fix. messages.message_type is an enum, and the checks added
-- in 089 and 091 compared it with words that are not in the enum (such as
-- 'gif'), so every new message failed with
-- "invalid input value for enum message_type". Both now compare as text.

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

create or replace function public._business_ai_on_message()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  c record;
  v_owner uuid;
  b public.business_profiles;
begin
  if new.sent_by_ai then return new; end if;

  select type, user_a_id, user_b_id into c
    from public.conversations where id = new.conversation_id;
  if c.type = 'group' or c.user_a_id is null or c.user_b_id is null then
    return new;
  end if;

  -- The owner wrote: nothing more for the AI to answer here.
  update public.business_ai_queue
     set status = 'cancelled'
   where conversation_id = new.conversation_id
     and owner_id = new.sender_id
     and status = 'pending';

  if coalesce(new.message_type::text, 'text') not in ('text', 'image', 'image_group', 'voice_note', 'video', 'document', 'sticker') then
    return new;
  end if;

  v_owner := case when new.sender_id = c.user_a_id then c.user_b_id else c.user_a_id end;
  select * into b from public.business_profiles where user_id = v_owner;
  if not found or not b.ai_enabled or not public._has_business_plan(v_owner) then
    return new;
  end if;
  if exists (select 1 from public.business_ai_off
              where owner_id = v_owner and customer_id = new.sender_id) then
    return new;
  end if;

  insert into public.business_ai_queue
    (message_id, owner_id, customer_id, conversation_id, content, trained, due_at)
  values (new.id, v_owner, new.sender_id, new.conversation_id,
          left(coalesce(new.content, ''), 2000),
          length(trim(b.ai_training)) > 0,
          case when length(trim(b.ai_training)) > 0 then now()
               else now() + interval '1 minute' end)
  on conflict (message_id) do nothing;
  return new;
end;
$$;

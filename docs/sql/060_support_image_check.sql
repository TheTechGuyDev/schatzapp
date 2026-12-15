-- 060 Photos in support chats are checked BEFORE delivery
-- Run AFTER 059.
--
--  * Photos now go through the `schatzpay` edge function
--    (POST /support/send-file). It checks the photo with OpenAI moderation
--    first. A clean photo is delivered as usual.
--  * A photo with nudity is deleted from storage before anyone sees it.
--    Both the customer and the agent get a bubble saying
--    "Image contains nudity and can't be opened", and admins get a flag.
--  * Nobody can open a support file unless a delivered message points to it.

alter table public.support_messages add column if not exists file_blocked text;

------------------------------------------------------------------------
-- 1. ONE PLACE THAT SAVES FILE MESSAGES
------------------------------------------------------------------------
create or replace function public._sp_support_file_msg(p_user uuid, p_case uuid, p_path text, p_name text,
                                                       p_mime text, p_size bigint, p_blocked text)
returns uuid language plpgsql security definer set search_path = public as $$
declare c public.support_cases; who text; v_id uuid;
begin
  select * into c from public.support_cases where id = p_case for update;
  if not found or c.status <> 'answering' then
    raise exception 'Files can be sent once an agent has joined';
  end if;
  if c.customer_id = p_user then who := 'customer';
  elsif c.assigned_to = p_user then who := 'agent';
  else raise exception 'This case is not yours';
  end if;
  if p_blocked is null and split_part(coalesce(p_path, ''), '/', 1) <> c.id::text then
    raise exception 'Bad file';
  end if;
  if coalesce(p_size, 0) > 10485760 then raise exception 'File is too large (max 10 MB)'; end if;

  insert into public.support_messages
    (case_id, merchant_id, customer_id, sender, agent_id, agent_name, body,
     file_path, file_name, file_mime, file_size, file_blocked)
  values
    (c.id, c.merchant_id, c.customer_id, who,
     case when who = 'agent' then p_user end,
     case when who = 'agent' then public._sp_first_name(p_user) end,
     case when p_blocked is null then '📎 ' || left(coalesce(nullif(btrim(p_name), ''), 'File'), 200)
          else p_blocked end,
     case when p_blocked is null then p_path end,
     left(coalesce(p_name, 'File'), 200), left(coalesce(p_mime, ''), 100), p_size, p_blocked)
  returning id into v_id;

  if who = 'customer' then
    update public.support_cases set last_customer_at = now(), updated_at = now() where id = c.id;
  else
    update public.support_cases set last_staff_at = now(), updated_at = now() where id = c.id;
  end if;

  if p_blocked is not null then
    perform public._sp_safety_flag('support_message', v_id, '', c.merchant_id, p_user, 'ai',
      array[p_blocked], '[photo deleted before delivery] ' || coalesce(p_name, ''),
      null, null, false);
  end if;
  return v_id;
end $$;
revoke all on function public._sp_support_file_msg(uuid, uuid, text, text, text, bigint, text)
  from public, anon, authenticated;

-- Old path (apps and the web): documents only. Photos must be checked first.
create or replace function public.sp_support_send_file(p_case uuid, p_path text, p_name text,
                                                        p_mime text, p_size bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if lower(coalesce(p_mime, '')) like 'image/%'
     or coalesce(p_name, '') ~* '\.(jpe?g|png|webp|gif|heic|heif|bmp|tiff?)$' then
    raise exception 'Please update the app to send photos';
  end if;
  perform public._sp_support_file_msg(auth.uid(), p_case, p_path, p_name, p_mime, p_size, null);
  return jsonb_build_object('success', true);
end $$;
revoke all on function public.sp_support_send_file(uuid, text, text, text, bigint) from public, anon;
grant execute on function public.sp_support_send_file(uuid, text, text, text, bigint) to authenticated;

-- New path (edge function, after the photo check).
create or replace function public.sp_support_send_file_checked(p_user uuid, p_case uuid, p_path text,
  p_name text, p_mime text, p_size bigint, p_blocked text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  v_id := public._sp_support_file_msg(p_user, p_case, p_path, p_name, p_mime, p_size, p_blocked);
  return jsonb_build_object('success', true, 'id', v_id, 'blocked', p_blocked is not null);
end $$;
revoke all on function public.sp_support_send_file_checked(uuid, uuid, text, text, text, bigint, text)
  from public, anon, authenticated;
grant execute on function public.sp_support_send_file_checked(uuid, uuid, text, text, text, bigint, text)
  to service_role;

------------------------------------------------------------------------
-- 2. FILES OPEN ONLY ONCE DELIVERED
------------------------------------------------------------------------
create or replace function public._sp_file_can_read(p_name text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare c public.support_cases;
begin
  begin
    select * into c from public.support_cases where id = split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  if not found then return false; end if;
  if public.sp_is_admin() then return true; end if;
  return public._sp_case_visible(c, true)
     and exists (select 1 from public.support_messages m
                  where m.file_path = p_name and m.file_blocked is null and m.hidden_at is null);
end $$;
grant execute on function public._sp_file_can_read(text) to authenticated;

create index if not exists support_messages_file_path on public.support_messages (file_path)
  where file_path is not null;

notify pgrst, 'reload schema';

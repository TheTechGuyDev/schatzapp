-- 106: AI Salesman replies instantly and knows the whole business.
-- * Trained AI: the reply starts the moment the customer's message arrives
--   (no more waiting for the once-a-minute job). Untrained AI keeps the
--   1 minute wait and the simple reply.
-- * Order and receipt cards are answered too (thank-you, summary, next steps).
-- * The AI gets the business name, category, about, hours, address, email,
--   phone and the catalogue (names, prices) with every reply.
-- * One reply per message, even if two jobs run at the same time.

-- Text the AI reads for a message (order and receipt cards as plain words).
create or replace function public._ai_message_text(p_type text, p_content text)
returns text
language plpgsql
immutable
as $$
declare
  j jsonb;
  lines text;
begin
  if p_type in ('catalogue_order', 'catalogue_receipt') then
    begin
      j := p_content::jsonb;
    exception when others then
      return null;
    end;
    select string_agg(coalesce(it->>'qty', '1') || ' x ' || coalesce(it->>'name', 'item'), ', ')
      into lines
      from jsonb_array_elements(coalesce(j->'items', '[]'::jsonb)) it;
    if p_type = 'catalogue_order' then
      return '[Customer placed an order' ||
             coalesce(': ' || lines, '') ||
             ' | total ' || coalesce(j->>'total', '?') || ' ' || coalesce(j->>'currency', '') ||
             ' | order ref ' || coalesce(j->>'reference', '') || ']';
    end if;
    return '[Customer paid for order ' || coalesce(j->>'reference', '') ||
           ' | total ' || coalesce(j->>'total', '?') || ' ' || coalesce(j->>'currency', '') ||
           ' | paid with Schatz]';
  end if;
  return p_content;
end;
$$;

-- Starts the AI Salesman right away (same call the minute job makes).
create or replace function public._business_ai_kick()
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  perform net.http_post(
    url := 'https://hkcykdxiinvmepxebdsm.supabase.co/functions/v1/ai-companion',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'project_anon_key'),
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ai_checkin_secret')),
    body := '{"action":"salesman"}'::jsonb);
exception when others then
  -- The minute job still picks it up.
  null;
end;
$$;
revoke all on function public._business_ai_kick() from public, anon, authenticated;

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
  v_trained boolean;
  v_text text;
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

  if coalesce(new.message_type::text, 'text') not in
     ('text', 'image', 'image_group', 'voice_note', 'video', 'document', 'sticker',
      'catalogue_order', 'catalogue_receipt') then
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

  v_trained := length(trim(coalesce(b.ai_training, ''))) > 0;
  v_text := public._ai_message_text(new.message_type::text, coalesce(new.content, ''));

  insert into public.business_ai_queue
    (message_id, owner_id, customer_id, conversation_id, content, trained, due_at)
  values (new.id, v_owner, new.sender_id, new.conversation_id,
          left(coalesce(v_text, ''), 2000),
          v_trained,
          case when v_trained then now() else now() + interval '1 minute' end)
  on conflict (message_id) do nothing;

  -- Trained AI answers now (sent after this message is saved).
  if v_trained then
    perform public._business_ai_kick();
  end if;
  return new;
end;
$$;

-- Hands queued conversations to the AI. Each conversation is taken by one
-- job only (a second job at the same moment skips it).
create or replace function public.business_ai_take(p_limit int)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_out jsonb := '[]'::jsonb;
  q record;
  t record;
  b public.business_profiles;
  v_hist jsonb;
  v_products jsonb;
  n int;
begin
  for q in
    select conversation_id
      from public.business_ai_queue
     where status = 'pending' and trained and due_at <= now()
     group by conversation_id
     order by min(created_at)
     limit greatest(1, least(coalesce(p_limit, 20), 50))
  loop
    update public.business_ai_queue set status = 'processing'
     where conversation_id = q.conversation_id and status = 'pending' and trained;
    get diagnostics n = row_count;
    if n = 0 then
      continue; -- another job took it
    end if;

    select owner_id, customer_id into t
      from public.business_ai_queue
     where conversation_id = q.conversation_id and status = 'processing'
     order by created_at desc limit 1;

    select * into b from public.business_profiles where user_id = t.owner_id;

    select coalesce(jsonb_agg(x order by x.created_at), '[]'::jsonb) into v_hist
      from (select m.sender_id = t.owner_id as from_owner,
                   public._ai_message_text(m.message_type::text, m.content) as content,
                   m.created_at
              from public.messages m
             where m.conversation_id = q.conversation_id
               and m.message_type::text in ('text', 'catalogue_order', 'catalogue_receipt')
               and coalesce(m.is_deleted, false) = false
             order by m.created_at desc limit 14) x
     where x.content is not null;

    select coalesce(jsonb_agg(jsonb_build_object(
             'name', p.name, 'price', p.price, 'currency', p.currency,
             'category', p.category, 'description', left(coalesce(p.description, ''), 200))
             order by p.created_at desc), '[]'::jsonb)
      into v_products
      from (select * from public.catalogue_products
             where owner_id = t.owner_id and active
             order by created_at desc limit 60) p;

    v_out := v_out || jsonb_build_object(
      'conversation_id', q.conversation_id,
      'owner_id', t.owner_id,
      'customer_id', t.customer_id,
      'business_name', b.business_name,
      'category', b.category,
      'about', b.about,
      'hours', b.hours,
      'address', b.address,
      'map_link', b.map_link,
      'email', b.email,
      'phone', b.phone,
      'products', v_products,
      'training', b.ai_training,
      'history', v_hist);
  end loop;
  return v_out;
end;
$$;
revoke all on function public.business_ai_take(int) from public, anon, authenticated;
grant execute on function public.business_ai_take(int) to service_role;

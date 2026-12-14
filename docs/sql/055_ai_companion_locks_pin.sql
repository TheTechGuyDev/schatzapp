-- 055 AI Companion: locked personality, one name change, pin and archive
-- * After a companion is created, its type, age, region, personality and
--   options cannot change (the user deletes it and creates a new one).
-- * The name can be changed once.
-- * Pin and Archive for the chat list (work even when the plan has ended).
-- * Business support chats listed in the chat list.
-- Safe to run more than once.

alter table public.ai_companions add column if not exists name_changes int not null default 0;
alter table public.ai_companions add column if not exists pinned_at timestamptz;
alter table public.ai_companions add column if not exists archived boolean not null default false;

drop trigger if exists ai_companion_lock on public.ai_companions;

-- Clean-up first (before the lock): best friends lose Lovely / Romantic.
update public.ai_companions
   set traits = coalesce(nullif(array(select t from unnest(traits) t
                                       where t not in ('lovely', 'romantic')), '{}'),
                         array['supportive'])
 where kind in ('male_friend', 'female_friend')
   and traits && array['lovely', 'romantic'];

create or replace function public._ai_companion_lock()
returns trigger language plpgsql as $$
begin
  if new.kind is distinct from old.kind
     or new.age_range is distinct from old.age_range
     or new.region is distinct from old.region
     or new.traits is distinct from old.traits
     or new.voice_tone is distinct from old.voice_tone
     or new.supportive_tough is distinct from old.supportive_tough
     or new.daily_motivation is distinct from old.daily_motivation
     or new.remember_chats is distinct from old.remember_chats then
    raise exception 'Your companion''s personality cannot be changed';
  end if;
  if new.name is distinct from old.name then
    if old.name_changes >= 1 then
      raise exception 'You can only change your companion''s name once';
    end if;
    new.name_changes := old.name_changes + 1;
  else
    new.name_changes := old.name_changes;
  end if;
  return new;
end $$;
drop trigger if exists ai_companion_lock on public.ai_companions;
create trigger ai_companion_lock before update on public.ai_companions
  for each row execute function public._ai_companion_lock();

-- Best friends never get Lovely or Romantic.
create or replace function public._ai_companion_friend_traits()
returns trigger language plpgsql as $$
begin
  if new.kind in ('male_friend', 'female_friend') and new.traits && array['lovely', 'romantic'] then
    raise exception 'Lovely and Romantic are not available for a best friend';
  end if;
  return new;
end $$;
drop trigger if exists ai_companion_friend_traits on public.ai_companions;
create trigger ai_companion_friend_traits before insert on public.ai_companions
  for each row execute function public._ai_companion_friend_traits();

-- Pin / archive (no plan needed).
create or replace function public.ai_companion_set_flags(p_pinned boolean default null, p_archived boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update public.ai_companions
     set pinned_at = case when p_pinned is null then pinned_at
                          when p_pinned then now() else null end,
         archived = coalesce(p_archived, archived)
   where user_id = auth.uid();
  return jsonb_build_object('success', found);
end $$;
revoke all on function public.ai_companion_set_flags(boolean, boolean) from public, anon;
grant execute on function public.ai_companion_set_flags(boolean, boolean) to authenticated;

-- Business support chats for the chat list: one row per business,
-- with the newest message.
create or replace function public.sp_support_my_threads()
returns table (merchant_id uuid, name text, username text, logo_url text, verified boolean,
               last_body text, last_sender text, last_at timestamptz, open_status text)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified,
         lm.body, lm.sender, lm.created_at,
         (select c.status from public.support_cases c
           where c.merchant_id = m.id and c.customer_id = auth.uid()
             and c.status in ('ai', 'waiting', 'answering', 'pending') limit 1)
    from public.merchants m
    join lateral (select x.body, x.sender, x.created_at from public.support_messages x
                   where x.merchant_id = m.id and x.customer_id = auth.uid()
                   order by x.created_at desc limit 1) lm on true
   order by lm.created_at desc
   limit 50;
$$;
revoke all on function public.sp_support_my_threads() from public, anon;
grant execute on function public.sp_support_my_threads() to authenticated;

notify pgrst, 'reload schema';

select name, kind, traits, name_changes, pinned_at, archived from public.ai_companions limit 5;

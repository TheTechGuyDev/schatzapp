-- 088: adding members, the "Add a member" permission, and Block Group.
--  * add_group_members: members are added on the server, so RLS can't
--    silently stop it. Admins can always add; others only while
--    "Only admins can add members" is off. Blocked users are skipped.
--  * set_group_only_admins_add: the admin switch in Permissions.
--  * group_blocks + block_group: a member who blocks a group leaves it and
--    can't be added again.

alter table public.conversations
  add column if not exists only_admins_add boolean not null default false;

create table if not exists public.group_blocks (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);

alter table public.group_blocks enable row level security;

drop policy if exists group_blocks_read_own on public.group_blocks;
create policy group_blocks_read_own on public.group_blocks
  for select to authenticated
  using (user_id = auth.uid());

grant select on public.group_blocks to authenticated;
grant all on public.group_blocks to service_role;

create or replace function public.add_group_members(
  p_conversation_id uuid,
  p_user_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
  v_role text;
  v_only_admins boolean;
  v_count integer := 0;
  v_added integer := 0;
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;

  select role into v_role
  from public.conversation_participants
  where conversation_id = p_conversation_id and user_id = v_me
    and left_at is null;

  if v_role is null then
    raise exception 'You are not in this group';
  end if;

  select coalesce(only_admins_add, false) into v_only_admins
  from public.conversations
  where id = p_conversation_id and type = 'group';

  if v_only_admins is null then
    raise exception 'Group not found';
  end if;
  if v_only_admins and v_role <> 'admin' then
    raise exception 'Only admins can add members to this group';
  end if;

  -- People who exited (left_at set) come back into the group.
  update public.conversation_participants cp
     set left_at = null, role = 'member', joined_at = now()
   where cp.conversation_id = p_conversation_id
     and cp.user_id = any (p_user_ids)
     and cp.left_at is not null
     and not exists (
       select 1 from public.group_blocks b
       where b.conversation_id = p_conversation_id and b.user_id = cp.user_id);
  get diagnostics v_count = row_count;

  insert into public.conversation_participants (conversation_id, user_id, role)
  select p_conversation_id, u.id, 'member'
  from (select distinct unnest(p_user_ids) as id) u
  where u.id is not null
    and not exists (
      select 1 from public.conversation_participants cp
      where cp.conversation_id = p_conversation_id and cp.user_id = u.id)
    and not exists (
      select 1 from public.group_blocks b
      where b.conversation_id = p_conversation_id and b.user_id = u.id);

  get diagnostics v_added = row_count;
  return v_count + v_added;
end;
$$;

create or replace function public.set_group_only_admins_add(
  p_conversation_id uuid,
  p_on boolean
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if not exists (
    select 1 from public.conversation_participants
    where conversation_id = p_conversation_id
      and user_id = auth.uid()
      and role = 'admin'
  ) then
    raise exception 'Only group admins can change this';
  end if;

  update public.conversations
     set only_admins_add = coalesce(p_on, false)
   where id = p_conversation_id;
end;
$$;

create or replace function public.block_group(p_conversation_id uuid)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_me uuid := auth.uid();
begin
  if v_me is null then
    raise exception 'Not signed in';
  end if;

  insert into public.group_blocks (conversation_id, user_id)
  values (p_conversation_id, v_me)
  on conflict do nothing;
end;
$$;

revoke all on function public.add_group_members(uuid, uuid[]) from public, anon;
revoke all on function public.set_group_only_admins_add(uuid, boolean) from public, anon;
revoke all on function public.block_group(uuid) from public, anon;
grant execute on function public.add_group_members(uuid, uuid[]) to authenticated, service_role;
grant execute on function public.set_group_only_admins_add(uuid, boolean) to authenticated, service_role;
grant execute on function public.block_group(uuid) to authenticated, service_role;

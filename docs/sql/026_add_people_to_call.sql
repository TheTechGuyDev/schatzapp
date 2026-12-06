-- 026: Add someone to a one-to-one call: the call becomes a group call.
-- Only someone who is in the call (and it is still going) can do this.
-- Safe to run more than once.

create or replace function public.make_call_group(p_call_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if not exists (
    select 1 from public.call_participants
     where call_id = p_call_id
       and user_id = auth.uid()
       and left_at is null) then
    raise exception 'You are not in this call';
  end if;
  update public.calls
     set is_group = true
   where id = p_call_id
     and coalesce(status, '') not in ('ended', 'missed', 'declined');
  return found;
end;
$$;
revoke all on function public.make_call_group(uuid) from public, anon;
grant execute on function public.make_call_group(uuid) to authenticated;

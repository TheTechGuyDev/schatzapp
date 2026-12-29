-- 096: verified badge and business names.
-- Users with an active Business plan get a verified badge next to their
-- name, and people who haven't saved them see the business name.

create or replace function public.business_badges(p_ids uuid[])
returns table (user_id uuid, business_name text)
language sql
stable
security definer
set search_path = public, extensions
as $$
  select us.user_id, coalesce(nullif(trim(bp.business_name), ''), '') as business_name
    from public.user_subscriptions us
    left join public.business_profiles bp on bp.user_id = us.user_id
   where us.plan_id = 'business'
     and us.expires_at > now()
     and us.user_id = any (p_ids[1:500])
     and auth.uid() is not null;
$$;

revoke all on function public.business_badges(uuid[]) from public, anon;
grant execute on function public.business_badges(uuid[]) to authenticated, service_role;

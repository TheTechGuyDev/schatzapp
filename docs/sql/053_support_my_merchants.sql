-- 053 Customer support: the businesses I have chatted with (newest first).
-- Used by "Your support chats" in SchatzApp. Safe to run more than once.

create or replace function public.sp_support_my_merchants()
returns table (id uuid, name text, username text, logo_url text, verified boolean, category text,
               last_at timestamptz)
language sql stable security definer set search_path = public as $$
  select m.id, m.business_name, m.support_username, m.logo_url, m.verified, m.category,
         max(c.updated_at) as last_at
    from public.support_cases c
    join public.merchants m on m.id = c.merchant_id
   where c.customer_id = auth.uid()
   group by m.id
   order by max(c.updated_at) desc
   limit 30;
$$;
revoke all on function public.sp_support_my_merchants() from public, anon;
grant execute on function public.sp_support_my_merchants() to authenticated;

notify pgrst, 'reload schema';

select 'sp_support_my_merchants ready' as result;

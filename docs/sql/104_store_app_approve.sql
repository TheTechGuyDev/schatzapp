-- 104: web store "Continue on SchatzApp": the pay card opens in the buyer's
-- app (approve with wallet PIN), like the merchant checkout.

alter table public.catalogue_web_approvals
  add column if not exists kind text not null default 'code';
alter table public.catalogue_web_approvals
  alter column code drop not null;

alter table public.catalogue_web_approvals
  drop constraint if exists catalogue_web_approvals_status_check;
alter table public.catalogue_web_approvals
  add constraint catalogue_web_approvals_status_check
  check (status in ('pending', 'approved', 'expired', 'declined'));

alter table public.catalogue_web_approvals
  drop constraint if exists catalogue_web_approvals_kind_check;
alter table public.catalogue_web_approvals
  add constraint catalogue_web_approvals_kind_check
  check (kind in ('code', 'app'));

-- What the app shows: a code (web checkout) or a pay card (SchatzApp).
create or replace function public.catalogue_my_codes()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id,
           'kind', case when a.kind = 'app' then 'store_app' else 'code' end,
           'code', a.code,
           'expires_at', a.expires_at,
           'merchant_name', coalesce(nullif(trim(bp.business_name), ''), 'Business'),
           'merchant_verified', true,
           'merchant_logo', pr.avatar_url,
           'description', (select string_agg(
                              coalesce(cp.name, 'Item') || ' x ' || coalesce(it->>'qty', '1'), ', ')
                             from jsonb_array_elements(coalesce(o.items, '[]'::jsonb)) it
                             left join public.catalogue_products cp
                               on cp.id::text = it->>'product_id'),
           'amount', o.total,
           'currency', o.currency)
           order by a.created_at desc), '[]'::jsonb)
    from public.catalogue_web_approvals a
    join public.catalogue_web_orders o on o.id = a.web_order_id
    left join public.business_profiles bp on bp.user_id = o.owner_id
    left join public.profiles pr on pr.id = o.owner_id
   where a.user_id = auth.uid()
     and a.status = 'pending'
     and a.expires_at > now();
$$;
revoke all on function public.catalogue_my_codes() from public, anon;
grant execute on function public.catalogue_my_codes() to authenticated, service_role;

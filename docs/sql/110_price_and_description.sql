-- 110: product price up to 900,000,000 (any old price rule removed, whatever
-- its name), and descriptions up to 250 characters.

do $$
declare
  r record;
begin
  for r in
    select conname
      from pg_constraint
     where conrelid = 'public.catalogue_products'::regclass
       and contype = 'c'
       and pg_get_constraintdef(oid) ilike '%price%'
  loop
    execute format('alter table public.catalogue_products drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.catalogue_products
  add constraint catalogue_products_price_check
  check (price > 0 and price <= 900000000);

create or replace function public._guard_catalogue_product()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from public.catalogue_products where owner_id = new.owner_id) >= 100 then
      raise exception 'You can have up to 100 products. Delete one to add another.';
    end if;
  end if;
  if new.price > 900000000 then
    raise exception 'The highest price is 900,000,000';
  end if;
  if (tg_op = 'INSERT' or new.name is distinct from old.name)
     and char_length(coalesce(new.name, '')) > 13 then
    raise exception 'Product name can be up to 13 characters';
  end if;
  if (tg_op = 'INSERT' or new.category is distinct from old.category)
     and char_length(coalesce(new.category, '')) > 23 then
    raise exception 'Category can be up to 23 characters';
  end if;
  if (tg_op = 'INSERT' or new.description is distinct from old.description)
     and char_length(coalesce(new.description, '')) > 250 then
    raise exception 'Description can be up to 250 characters';
  end if;
  return new;
end;
$$;

-- Shows the price rule now in place.
select conname, pg_get_constraintdef(oid) as rule
  from pg_constraint
 where conrelid = 'public.catalogue_products'::regclass
   and contype = 'c'
   and pg_get_constraintdef(oid) ilike '%price%';

-- 115: Up to 10 categories per business (catalogue).
-- Same guard as 110, plus the category limit. Safe to run again.

create or replace function public._guard_catalogue_product()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cat text := lower(btrim(coalesce(new.category, '')));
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
  -- A new category name is only allowed while the business has fewer than 10.
  if v_cat <> '' and (tg_op = 'INSERT' or new.category is distinct from old.category)
     and not exists (
       select 1 from public.catalogue_products
        where owner_id = new.owner_id
          and lower(btrim(coalesce(category, ''))) = v_cat
          and (tg_op = 'INSERT' or id <> new.id))
     and (select count(distinct lower(btrim(category)))
            from public.catalogue_products
           where owner_id = new.owner_id
             and btrim(coalesce(category, '')) <> ''
             and (tg_op = 'INSERT' or id <> new.id)) >= 10 then
    raise exception 'You can have up to 10 categories. Pick one you already use.';
  end if;
  if (tg_op = 'INSERT' or new.description is distinct from old.description)
     and char_length(coalesce(new.description, '')) > 250 then
    raise exception 'Description can be up to 250 characters';
  end if;
  return new;
end;
$$;

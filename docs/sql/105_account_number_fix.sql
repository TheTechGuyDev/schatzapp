-- 105: fixes "permission denied for table account_number_sequences" when a
-- new wallet is created. SQL 080 locked that table away from the app, but
-- the database functions that make new account numbers ran with the app
-- user's rights. Those functions now run with the owner's rights, so they
-- can still use the table while the app itself still cannot read it.
-- Shows the functions it fixed.

do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as fn
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prokind = 'f'
       and p.prosrc ilike '%account_number_sequences%'
       and not p.prosecdef
  loop
    execute format('alter function %s security definer', r.fn);
    execute format('alter function %s set search_path = public, extensions', r.fn);
  end loop;
end $$;

select p.oid::regprocedure as fixed_function
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.prosrc ilike '%account_number_sequences%';

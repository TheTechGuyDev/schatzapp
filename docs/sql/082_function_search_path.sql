-- 082: clears the "Function Search Path Mutable" warnings.
-- Every function in public that has no fixed search_path gets one
-- (public, then extensions, the same places it looks today), so nobody can
-- trick a function into using a look-alike table or function from another
-- schema. Functions that belong to installed extensions are left alone.
-- Safe to run more than once.

do $$
declare
  f record;
  n int := 0;
begin
  for f in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.prokind in ('f', 'p')
       and not exists (select 1 from pg_depend d
                        where d.objid = p.oid and d.deptype = 'e')
       and not exists (select 1 from unnest(coalesce(p.proconfig, '{}'::text[])) c
                        where c like 'search_path=%')
  loop
    execute format('alter routine %s set search_path = public, extensions', f.sig);
    n := n + 1;
  end loop;
  raise notice 'search_path fixed on % functions', n;
end $$;

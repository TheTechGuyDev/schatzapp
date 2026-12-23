-- 083: Security Advisor warnings, round 2.
--
-- A) "Public Can Execute SECURITY DEFINER Function": visitors who are not
--    signed in (anon) could call our server functions. None of the apps
--    call them before signing in (sign-in uses Firebase / edge functions),
--    so anon loses access to all of them. Signed-in users keep exactly the
--    access they have today. Trigger functions are not meant to be called
--    by anyone directly, so nobody can call them (triggers still run).
--
-- B) "Public Bucket Allows Listing": chat-media, chat-themes, group-avatars
--    and voice-notes let anyone LIST every file (everyone's photos, voice
--    notes...). Files still open by their link as before; listing is now
--    limited to your own uploads (needed for re-uploads).
-- Safe to run more than once.

-- A) functions
do $$
declare
  f record;
  keep_auth boolean;
  keep_service boolean;
begin
  for f in
    select p.oid, p.oid::regprocedure as sig, p.prorettype = 'trigger'::regtype as is_trigger
      from pg_proc p
      join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.prosecdef
       and p.prokind = 'f'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    if f.is_trigger then
      execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    else
      keep_auth := has_function_privilege('authenticated', f.oid, 'execute');
      keep_service := has_function_privilege('service_role', f.oid, 'execute');
      execute format('revoke all on function %s from public, anon', f.sig);
      if keep_auth then
        execute format('grant execute on function %s to authenticated', f.sig);
      end if;
      if keep_service then
        execute format('grant execute on function %s to service_role', f.sig);
      end if;
    end if;
  end loop;
end $$;

-- New functions made later should not be callable by visitors either.
alter default privileges in schema public revoke execute on functions from public, anon;

-- B) buckets: replace "anyone can list" with "you can list your own files".
do $$
declare pol record;
begin
  for pol in
    select policyname from pg_policies
     where schemaname = 'storage' and tablename = 'objects' and cmd = 'SELECT'
       and coalesce(qual, '') ~ '(chat-media|chat-themes|group-avatars|voice-notes)'
       and coalesce(qual, '') !~ 'auth\.'
  loop
    execute format('drop policy %I on storage.objects', pol.policyname);
  end loop;
end $$;

drop policy if exists media_buckets_read_own on storage.objects;
create policy media_buckets_read_own on storage.objects for select to authenticated
  using (bucket_id in ('chat-media', 'chat-themes', 'group-avatars', 'voice-notes')
         and owner_id = auth.uid()::text);

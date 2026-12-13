-- 042: Live sync between the phone and linked web devices.
-- Supabase only sends live changes for tables in the "supabase_realtime"
-- publication. This adds every table the phone writes to that the web
-- needs to follow. Tables that don't exist, or are already added, are
-- skipped. Row security still applies: each user only receives their own
-- allowed rows. Safe to run more than once.

do $$
declare
  t text;
begin
  foreach t in array array[
    'messages', 'conversation_participants', 'conversations', 'profiles',
    'contacts', 'blocked_users', 'message_reactions', 'message_stars',
    'reaction_alerts', 'statuses', 'status_views', 'status_reactions',
    'story_settings', 'story_custom_viewers', 'status_hidden_from',
    'calls', 'call_participants', 'active_incoming_calls',
    'wallets', 'wallet_transactions', 'wallet_notifications', 'notifications',
    'user_stickers', 'privacy_settings', 'active_devices',
    'ai_companions', 'ai_companion_messages', 'user_subscriptions'
  ] loop
    if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where n.nspname = 'public' and c.relname = t and c.relkind = 'r')
       and not exists (select 1 from pg_publication_tables
                        where pubname = 'supabase_realtime'
                          and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- Deleted AI Companion messages and companion edits carry all their
-- columns, so the web can match them to the right chat.
alter table public.ai_companion_messages replica identity full;
alter table public.ai_companions replica identity full;

-- Shows which tables now sync live.
select tablename from pg_publication_tables
 where pubname = 'supabase_realtime' and schemaname = 'public'
 order by tablename;

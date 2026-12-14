-- 050 AI Companion look: chat theme, own picture, default pictures
-- * ai_companions.chat_theme   : theme1..theme5 (same themes as normal chats)
-- * ai_companions.avatar_path  : the user's own picture in the private
--                                'ai-companion' bucket (<user id>/avatar_...).
--                                Empty = use the default picture.
-- * Public bucket 'ai-companion-avatars' holds the default pictures:
--     single/<male|female>_<africa|europe|asia>_<18-25|26-35|36-45|46plus>.jpg
--     pair/<male|female>_<region>_<region>_<age>.jpg   (regions in a-z order)
--   Only admins upload there (from the Supabase dashboard); everyone can view.
-- Safe to run more than once.

alter table public.ai_companions add column if not exists chat_theme text;
alter table public.ai_companions add column if not exists avatar_path text;

alter table public.ai_companions drop constraint if exists ai_companions_chat_theme_check;
alter table public.ai_companions add constraint ai_companions_chat_theme_check
  check (chat_theme is null or chat_theme in ('theme1','theme2','theme3','theme4','theme5'));

-- The user's own picture must sit in their own folder.
alter table public.ai_companions drop constraint if exists ai_companions_avatar_path_check;
alter table public.ai_companions add constraint ai_companions_avatar_path_check
  check (avatar_path is null or avatar_path like (user_id::text || '/%'));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ai-companion-avatars', 'ai-companion-avatars', true, 2097152,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = true,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- No insert/update/delete policies for this bucket: app users cannot change
-- the default pictures. Admins upload through the dashboard.

grant select, insert, update, delete on public.ai_companions to authenticated;
grant all on public.ai_companions to service_role;

notify pgrst, 'reload schema';

select column_name from information_schema.columns
 where table_schema = 'public' and table_name = 'ai_companions'
   and column_name in ('chat_theme', 'avatar_path');

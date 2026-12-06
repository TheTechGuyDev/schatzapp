-- 025: Story Settings > Show Location. A story can carry the poster's
-- town and country, only when they turn "Show Location" on.
-- Safe to run more than once.

-- 1. Where the place name is kept on each story.
alter table public.statuses
  add column if not exists location_name text;

-- 2. Location is off unless the person turns it on. It never worked
--    before, so everyone starts with it off.
alter table public.story_settings
  alter column show_location set default false;
update public.story_settings
   set show_location = false
 where show_location is distinct from false;

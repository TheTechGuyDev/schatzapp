-- 117: Contact phone numbers with the right country code, and remove
-- "contacts" that were only auto-saved under a username (old Add by
-- username flow). Safe to run again.

-- 1. Saved by number and on SchatzApp: use the number from their account.
update public.contacts c
   set phone_number = '+' || regexp_replace(p.phone_number, '\D', '', 'g')
  from public.profiles p
 where p.id = c.contact_user_id
   and c.phone_number is not null
   and coalesce(p.phone_number, '') <> ''
   and length(regexp_replace(p.phone_number, '\D', '', 'g')) >= 8
   and right(regexp_replace(c.phone_number, '\D', '', 'g'), 9)
       = right(regexp_replace(p.phone_number, '\D', '', 'g'), 9)
   and c.phone_number is distinct from '+' || regexp_replace(p.phone_number, '\D', '', 'g');

-- The owner's own country code (longest match of their number).
drop table if exists _owner_dial;
create temporary table _owner_dial as
select o.id as owner_id,
       (select regexp_replace(sc.dial_code, '\D', '', 'g')
          from public.supported_countries sc
         where regexp_replace(o.phone_number, '\D', '', 'g')
               like regexp_replace(sc.dial_code, '\D', '', 'g') || '%'
           and regexp_replace(sc.dial_code, '\D', '', 'g') <> ''
         order by length(regexp_replace(sc.dial_code, '\D', '', 'g')) desc
         limit 1) as dial
  from public.profiles o
 where coalesce(o.phone_number, '') <> '';

-- 2. Local numbers saved without a code (0906...): add the owner's code.
update public.contacts c
   set phone_number = '+' || d.dial
                      || substr(regexp_replace(c.phone_number, '\D', '', 'g'), 2)
  from _owner_dial d
 where d.owner_id = c.owner_id
   and d.dial is not null
   and c.contact_user_id is null
   and btrim(c.phone_number) !~ '^\+'
   and regexp_replace(c.phone_number, '\D', '', 'g') ~ '^0[0-9]{7,13}$';

-- 3. Nigerian local numbers saved as "+7011..." / "+9021..." (the 0 was
--    dropped and the rest read as another country's code).
update public.contacts c
   set phone_number = '+234' || regexp_replace(c.phone_number, '\D', '', 'g')
  from _owner_dial d
 where d.owner_id = c.owner_id
   and d.dial = '234'
   and c.contact_user_id is null
   and btrim(c.phone_number) ~ '^\+'
   and regexp_replace(c.phone_number, '\D', '', 'g') ~ '^[789][01][0-9]{8}$';

-- 4. Added by username only (no number, name = their username): not a
--    saved contact.
delete from public.contacts c
 using public.profiles p
 where p.id = c.contact_user_id
   and c.phone_number is null
   and coalesce(p.username, '') <> ''
   and lower(btrim(replace(coalesce(c.saved_name, ''), '@', '')))
       = lower(btrim(replace(p.username, '@', '')));

drop table if exists _owner_dial;

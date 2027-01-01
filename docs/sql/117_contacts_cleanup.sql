-- 117: Contact phone numbers with the right country code, and remove
-- "contacts" that were only auto-saved under a username (old Add by
-- username flow). Safe to run again.
-- A number is only changed when the owner does not already have a contact
-- with the corrected number (the same person saved twice is left as is).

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

-- Every fix we want: contact row -> corrected number.
drop table if exists _fix;
create temporary table _fix as
-- 1. Saved by number and on SchatzApp: the number from their account.
select c.id, c.owner_id,
       '+' || regexp_replace(p.phone_number, '\D', '', 'g') as new_number
  from public.contacts c
  join public.profiles p on p.id = c.contact_user_id
 where c.phone_number is not null
   and coalesce(p.phone_number, '') <> ''
   and length(regexp_replace(p.phone_number, '\D', '', 'g')) >= 8
   and right(regexp_replace(c.phone_number, '\D', '', 'g'), 9)
       = right(regexp_replace(p.phone_number, '\D', '', 'g'), 9)
union all
-- 2. Local numbers saved without a code (0906...): the owner's code.
select c.id, c.owner_id,
       '+' || d.dial || substr(regexp_replace(c.phone_number, '\D', '', 'g'), 2)
  from public.contacts c
  join _owner_dial d on d.owner_id = c.owner_id
 where d.dial is not null
   and c.contact_user_id is null
   and btrim(c.phone_number) !~ '^\+'
   and regexp_replace(c.phone_number, '\D', '', 'g') ~ '^0[0-9]{7,13}$'
union all
-- 3. Nigerian local numbers saved as "+7011..." / "+9021...".
select c.id, c.owner_id,
       '+234' || regexp_replace(c.phone_number, '\D', '', 'g')
  from public.contacts c
  join _owner_dial d on d.owner_id = c.owner_id
 where d.dial = '234'
   and c.contact_user_id is null
   and btrim(c.phone_number) ~ '^\+'
   and regexp_replace(c.phone_number, '\D', '', 'g') ~ '^[789][01][0-9]{8}$';

-- Apply: one row per (owner, new number), and never onto a number the
-- owner already has.
with pick as (
  select distinct on (f.owner_id, f.new_number) f.id, f.new_number
    from _fix f
    join public.contacts c on c.id = f.id
   where c.phone_number is distinct from f.new_number
     and not exists (
       select 1 from public.contacts x
        where x.owner_id = f.owner_id
          and x.phone_number = f.new_number)
   order by f.owner_id, f.new_number, f.id
)
update public.contacts c
   set phone_number = pick.new_number
  from pick
 where c.id = pick.id;

-- 4. Added by username only (no number, name = their username): not a
--    saved contact.
delete from public.contacts c
 using public.profiles p
 where p.id = c.contact_user_id
   and c.phone_number is null
   and coalesce(p.username, '') <> ''
   and lower(btrim(replace(coalesce(c.saved_name, ''), '@', '')))
       = lower(btrim(replace(p.username, '@', '')));

drop table if exists _fix;
drop table if exists _owner_dial;

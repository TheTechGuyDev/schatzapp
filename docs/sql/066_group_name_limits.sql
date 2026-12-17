-- 066: group names up to 57 characters, group bios up to 80.
-- Checked only when a name or bio is set or changed, so existing groups
-- keep working until someone edits them. Safe to run more than once.

create or replace function public._group_text_limits()
returns trigger language plpgsql as $$
begin
  if new.type is distinct from 'group' then return new; end if;
  if (tg_op = 'INSERT' or new.name is distinct from old.name)
     and char_length(btrim(coalesce(new.name, ''))) > 57 then
    raise exception 'Group name can be up to 57 characters' using errcode = '22023';
  end if;
  if (tg_op = 'INSERT' or new.description is distinct from old.description)
     and char_length(btrim(coalesce(new.description, ''))) > 80 then
    raise exception 'Group bio can be up to 80 characters' using errcode = '22023';
  end if;
  return new;
end $$;

drop trigger if exists conversations_group_text_limits on public.conversations;
create trigger conversations_group_text_limits
  before insert or update of name, description on public.conversations
  for each row execute function public._group_text_limits();

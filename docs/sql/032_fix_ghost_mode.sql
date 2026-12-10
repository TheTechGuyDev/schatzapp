-- 032: Ghost Mode and Full Ghost Mode failed with
-- 'column "last_seen_visibility" is of type visibility_level but
-- expression is of type text'. Values are now written as plain literals,
-- which suit both text and enum columns. Safe to run more than once.

create or replace function public._apply_ghost(p_user uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public._ensure_privacy_row(p_user);
  execute format(
    'update public.privacy_settings
        set ghost_mode = %L::boolean,
            last_seen_visibility = %L,
            read_receipts_enabled = %L::boolean,
            updated_at = now()
      where user_id = %L::uuid',
    p_on,
    case when p_on then 'nobody' else 'everyone' end,
    not p_on,
    p_user);
  if p_on then
    update public.profiles set is_online = false where id = p_user;
  end if;
end; $$;

create or replace function public.set_full_ghost_mode(p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  r public.privacy_settings;
  pr record;
  snap jsonb;
begin
  if me is null then raise exception 'Not signed in'; end if;
  perform public._ensure_privacy_row(me);
  select * into r from public.privacy_settings where user_id = me;
  select number_visibility, message_policy into pr from public.profiles where id = me;

  if p_on then
    if r.full_ghost_mode then return public.get_privacy_state(); end if;
    snap := jsonb_build_object(
      'about_visibility', coalesce(r.about_visibility::text, 'everyone'),
      'ghost_mode', coalesce(r.ghost_mode, false),
      'last_seen_visibility', coalesce(r.last_seen_visibility::text, 'everyone'),
      'read_receipts_enabled', coalesce(r.read_receipts_enabled, true),
      'number_visibility', coalesce(pr.number_visibility::text, 'default'),
      'message_policy', coalesce(pr.message_policy::text, 'everyone'));
    perform public._apply_bio_visibility(me, false);
    perform public._apply_ghost(me, true);
    execute format(
      'update public.profiles set number_visibility = %L, message_policy = %L
        where id = %L::uuid', 'default', 'contacts', me);
    update public.privacy_settings
       set full_ghost_mode = true, before_full_ghost = snap, updated_at = now()
     where user_id = me;
  else
    if not coalesce(r.full_ghost_mode, false) then
      return public.get_privacy_state();
    end if;
    snap := coalesce(r.before_full_ghost, '{}'::jsonb);
    update public.privacy_settings
       set full_ghost_mode = false, updated_at = now()
     where user_id = me;
    perform public._apply_ghost(me, coalesce((snap->>'ghost_mode')::boolean, false));
    execute format(
      'update public.privacy_settings
          set last_seen_visibility = %L,
              read_receipts_enabled = %L::boolean,
              before_full_ghost = null,
              updated_at = now()
        where user_id = %L::uuid',
      coalesce(snap->>'last_seen_visibility', r.last_seen_visibility::text, 'everyone'),
      coalesce((snap->>'read_receipts_enabled')::boolean, true),
      me);
    perform public._apply_bio_visibility(
      me, coalesce(snap->>'about_visibility', 'everyone') <> 'nobody');
    execute format(
      'update public.profiles set number_visibility = %L, message_policy = %L
        where id = %L::uuid',
      coalesce(snap->>'number_visibility', pr.number_visibility::text, 'default'),
      coalesce(snap->>'message_policy', pr.message_policy::text, 'everyone'),
      me);
  end if;
  return public.get_privacy_state();
end; $$;

revoke all on function public._apply_ghost(uuid, boolean) from public, anon, authenticated;
grant execute on function public.set_full_ghost_mode(boolean) to authenticated;

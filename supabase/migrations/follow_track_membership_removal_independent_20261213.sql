-- Library removal is always per-user. The shared track remains until an administrator
-- performs the separate global delete operation.
begin;

create or replace function public.remove_track_from_library(p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_membership_role text;
  v_deleted_activity_days integer := 0;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to remove a track.';
  end if;
  if p_track is null then
    raise exception using errcode = '22023', message = 'A track ID is required.';
  end if;

  perform 1
    from public.learning_tracks as lt
   where lt.id = p_track
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not available.';
  end if;

  select ut.role
    into v_membership_role
    from public.user_tracks as ut
   where ut.user_id = v_user
     and ut.track_id = p_track
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not in your library.';
  end if;

  update public.profiles
     set active_track_id = null,
         updated_at = pg_catalog.now()
   where id = v_user
     and active_track_id = p_track;

  -- user_tracks foreign keys cascade only this user's scoped progress and links.
  delete from public.user_activity_daily
   where user_id = v_user
     and track_id = p_track;
  get diagnostics v_deleted_activity_days = row_count;

  delete from public.user_tracks
   where user_id = v_user
     and track_id = p_track;
  if not found then
    raise exception using errcode = 'P0002', message = 'The track membership was not removed.';
  end if;

  return pg_catalog.jsonb_build_object(
    'track_id', p_track,
    'removed', true,
    'is_owner', v_membership_role = 'owner',
    'membership_role', v_membership_role,
    'deleted_activity_days', v_deleted_activity_days,
    'shared_track_preserved', true
  );
end;
$function$;

revoke all on function public.remove_track_from_library(uuid) from public, anon, authenticated;
grant execute on function public.remove_track_from_library(uuid) to authenticated;
notify pgrst, 'reload schema';

commit;

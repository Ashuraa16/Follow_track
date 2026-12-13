begin;

-- A learner may leave any track, including one they originally created.
-- Only that learner's membership and track-specific progress are removed.
-- The shared learning_tracks row and all other members remain untouched.
create or replace function public.remove_track_from_library(p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_membership_role text;
  v_revoked_links integer := 0;
  v_deleted_activity_days integer := 0;
  v_deleted_history_rows integer := 0;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to remove a track.';
  end if;
  if not public.is_account_active(v_user) then
    raise exception using errcode = '42501', message = 'Your account is not active.';
  end if;
  if p_track is null then
    raise exception using errcode = '22023', message = 'A track ID is required.';
  end if;

  select lt.owner_id
    into v_owner
    from public.learning_tracks as lt
   where lt.id = p_track
     and lt.archived_at is null
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not available.';
  end if;

  select ut.role
    into v_membership_role
    from public.user_tracks as ut
   where ut.user_id = v_user
     and ut.track_id = p_track
     and ut.archived_at is null
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not in your library.';
  end if;

  delete from public.track_share_links
   where user_id = v_user
     and track_id = p_track;
  get diagnostics v_revoked_links = row_count;

  delete from public.user_activity_daily
   where user_id = v_user
     and track_id = p_track;
  get diagnostics v_deleted_activity_days = row_count;

  delete from public.topic_progress_history
   where user_id = v_user
     and track_id = p_track;
  get diagnostics v_deleted_history_rows = row_count;

  update public.profiles
     set active_track_id = null,
         updated_at = pg_catalog.now()
   where id = v_user
     and active_track_id = p_track;

  -- Composite foreign keys cascade the remaining track-specific progress,
  -- focus sessions, learning events, practice, interview and reward claims.
  delete from public.user_tracks
   where user_id = v_user
     and track_id = p_track;
  if not found then
    raise exception using errcode = 'P0002', message = 'The track membership was not removed.';
  end if;

  return pg_catalog.jsonb_build_object(
    'track_id', p_track,
    'removed', true,
    'is_owner', (v_owner = v_user or v_membership_role = 'owner'),
    'membership_role', v_membership_role,
    'deleted_progress', pg_catalog.jsonb_build_object(
      'activity_days', v_deleted_activity_days,
      'topic_history_rows', v_deleted_history_rows,
      'membership_cascade', true
    ),
    'revoked_share_links', v_revoked_links,
    'shared_track_preserved', true
  );
end;
$function$;

revoke all on function public.remove_track_from_library(uuid)
  from public, anon, authenticated;
grant execute on function public.remove_track_from_library(uuid)
  to authenticated;

notify pgrst, 'reload schema';

commit;

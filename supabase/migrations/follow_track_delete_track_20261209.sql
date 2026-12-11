-- Delete one owned track and all data scoped to it.
-- Account-wide achievements, XP, rank, and league history are intentionally preserved.

begin;

create or replace function public.delete_learning_track(p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track_name text;
  v_deleted jsonb := '{}'::jsonb;
  v_rows bigint;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to delete a track.';
  end if;
  if p_track is null then
    raise exception using errcode = '22023', message = 'A track ID is required.';
  end if;

  select lt.name
  into v_track_name
  from public.learning_tracks as lt
  where lt.id = p_track
    and lt.owner_id = v_user
  for update;

  if not found then
    raise exception using errcode = '42501', message = 'Track not found or you do not own it.';
  end if;

  update public.profiles
  set active_track_id = null,
      updated_at = pg_catalog.now()
  where active_track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('active_profiles_cleared', v_rows);

  delete from public.topic_progress
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('topic_progress', v_rows);

  delete from public.interview_question_progress
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('interview_question_progress', v_rows);

  delete from public.practice_task_progress
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('practice_task_progress', v_rows);

  delete from public.track_progress
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('track_progress', v_rows);

  delete from public.reward_claims as rc
  where rc.track_id = p_track
     or exists (
       select 1
       from public.rewards as r
       where r.id = rc.reward_id
         and r.track_id = p_track
     );
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('reward_claims', v_rows);

  delete from public.focus_sessions
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('focus_sessions', v_rows);

  if pg_catalog.to_regclass('public.topic_progress_history') is not null then
    execute 'delete from public.topic_progress_history where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('public_topic_progress_history', v_rows);
  end if;

  if pg_catalog.to_regclass('private.topic_progress_history') is not null then
    execute 'delete from private.topic_progress_history where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('private_topic_progress_history', v_rows);
  end if;

  if pg_catalog.to_regclass('public.learning_events') is not null then
    execute 'delete from public.learning_events where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('public_learning_events', v_rows);
  end if;

  if pg_catalog.to_regclass('private.learning_events') is not null then
    execute 'delete from private.learning_events where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('private_learning_events', v_rows);
  end if;

  if pg_catalog.to_regclass('public.user_activity_daily') is not null then
    execute 'delete from public.user_activity_daily where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('public_user_activity_daily', v_rows);
  end if;

  if pg_catalog.to_regclass('private.user_activity_daily') is not null then
    execute 'delete from private.user_activity_daily where track_id = $1'
      using p_track;
    get diagnostics v_rows = row_count;
    v_deleted := v_deleted || pg_catalog.jsonb_build_object('private_user_activity_daily', v_rows);
  end if;

  delete from public.workspace_items
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('workspace_items', v_rows);

  delete from public.workspace_sections
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('workspace_sections', v_rows);

  delete from public.topic_resources
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('topic_resources', v_rows);

  delete from public.practice_tasks
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('practice_tasks', v_rows);

  delete from public.interview_questions
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('interview_questions', v_rows);

  delete from public.track_topics
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('track_topics', v_rows);

  delete from public.track_modules
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('track_modules', v_rows);

  delete from public.rewards
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('rewards', v_rows);

  delete from public.user_tracks
  where track_id = p_track;
  get diagnostics v_rows = row_count;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('memberships', v_rows);

  delete from public.learning_tracks
  where id = p_track
    and owner_id = v_user;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception using errcode = 'P0002', message = 'The track was not deleted.';
  end if;
  v_deleted := v_deleted || pg_catalog.jsonb_build_object('learning_tracks', v_rows);

  return pg_catalog.jsonb_build_object(
    'track_id', p_track,
    'track_name', v_track_name,
    'deleted', v_deleted
  );
end;
$function$;

revoke all on function public.delete_learning_track(uuid) from public, anon, authenticated;
grant execute on function public.delete_learning_track(uuid) to authenticated;

commit;

-- Remove one user's membership and progress without deleting the shared track.
-- Historical learning events keep their track reference after membership removal.

begin;

alter table public.learning_events
  drop constraint if exists learning_events_user_track_fkey;

create or replace function public.remove_track_from_profile(p_track uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to remove a track.';
  end if;

  perform 1
  from public.user_tracks as ut
  where ut.user_id = v_user
    and ut.track_id = p_track
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not in your library.';
  end if;

  update public.profiles
  set active_track_id = null, updated_at = now()
  where id = v_user
    and active_track_id = p_track;

  if to_regclass('public.topic_progress_history') is not null then
    execute 'delete from public.topic_progress_history where user_id = $1 and track_id = $2'
      using v_user, p_track;
  end if;

  if to_regclass('private.topic_progress_history') is not null then
    execute 'delete from private.topic_progress_history where user_id = $1 and track_id = $2'
      using v_user, p_track;
  end if;

  delete from public.topic_progress
  where user_id = v_user and track_id = p_track;

  delete from public.interview_question_progress
  where user_id = v_user and track_id = p_track;

  delete from public.practice_task_progress
  where user_id = v_user and track_id = p_track;

  delete from public.track_progress
  where user_id = v_user and track_id = p_track;

  delete from public.focus_sessions
  where user_id = v_user and track_id = p_track;

  delete from public.reward_claims
  where user_id = v_user and track_id = p_track;

  delete from public.user_tracks
  where user_id = v_user and track_id = p_track;
end;
$function$;

revoke all on function public.remove_track_from_profile(uuid) from public, anon, authenticated;
grant execute on function public.remove_track_from_profile(uuid) to authenticated;

commit;

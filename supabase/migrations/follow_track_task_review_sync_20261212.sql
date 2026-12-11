begin;

alter table public.practice_task_progress
  add column if not exists reviewed_at timestamptz;

create or replace function public.set_practice_task_progress(
  p_track uuid,
  p_task uuid,
  p_completed boolean,
  p_reviewed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_row public.practice_task_progress%rowtype;
  v_should_complete boolean := p_completed or p_reviewed;
begin
  if p_track is null or p_task is null or p_completed is null or p_reviewed is null then
    raise exception using errcode = '22023', message = 'Task status is required.';
  end if;

  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode = '42501', message = 'Track access denied.';
  end if;

  insert into public.practice_task_progress(user_id, task_id, track_id, completed_at, reviewed_at)
  select
    v_user,
    p_task,
    p_track,
    case when v_should_complete then now() else null end,
    case when p_reviewed then now() else null end
  where exists (
    select 1
    from public.practice_tasks task
    where task.id = p_task and task.track_id = p_track
  )
  on conflict (user_id, task_id) do update
    set completed_at = case
          when v_should_complete then coalesce(public.practice_task_progress.completed_at, now())
          else null
        end,
        reviewed_at = case
          when p_reviewed then coalesce(public.practice_task_progress.reviewed_at, now())
          else null
        end,
        updated_at = now()
  returning * into v_row;

  if v_row.task_id is null then
    raise exception using errcode = 'P0002', message = 'Task not found.';
  end if;

  if v_should_complete then
    perform public.award_xp(
      'practice-xp:' || p_task::text,
      'practice_completed',
      20,
      p_task,
      p_track
    );
  end if;

  update public.track_progress
     set expected_revision = expected_revision + 1,
         updated_at = now()
   where user_id = v_user and track_id = p_track;

  return to_jsonb(v_row);
end;
$function$;

revoke all on function public.set_practice_task_progress(uuid, uuid, boolean, boolean) from public, anon, authenticated;
grant execute on function public.set_practice_task_progress(uuid, uuid, boolean, boolean) to authenticated;

create or replace function public.get_track_share_task_reviews(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_link public.track_share_links%rowtype;
  v_reviews jsonb;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    return null;
  end if;

  select sl.*
    into v_link
    from public.track_share_links sl
    join public.user_tracks ut
      on ut.user_id = sl.user_id and ut.track_id = sl.track_id
    join public.learning_tracks lt
      on lt.id = sl.track_id
   where sl.code = p_code
     and sl.is_active
     and sl.revoked_at is null
     and ut.archived_at is null
     and lt.archived_at is null
   limit 1;
  if not found then
    return null;
  end if;

  select coalesce(
           jsonb_agg(
             jsonb_build_object('id', task.id, 'reviewedAt', progress.reviewed_at)
             order by task.position, task.id
           ),
           '[]'::jsonb
         )
    into v_reviews
    from public.practice_tasks task
    left join public.practice_task_progress progress
      on progress.task_id = task.id
     and progress.track_id = v_link.track_id
     and progress.user_id = v_link.user_id
   where task.track_id = v_link.track_id;

  return v_reviews;
end;
$function$;

revoke all on function public.get_track_share_task_reviews(text) from public, anon, authenticated;
grant execute on function public.get_track_share_task_reviews(text) to anon, authenticated;
alter function public.get_track_share_task_reviews(text) set statement_timeout = '3s';

notify pgrst, 'reload schema';

commit;

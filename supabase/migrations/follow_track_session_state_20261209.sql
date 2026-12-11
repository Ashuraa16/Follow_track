begin;

create or replace function public.pause_focus_session(p_session uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
begin
  update public.focus_sessions
  set paused_at=now()
  where id=p_session
    and user_id=v_user
    and status='active'
    and paused_at is null
  returning * into v_row;
  if not found then
    raise exception using errcode='P0002', message='Active session not found or already paused.';
  end if;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.resume_focus_session(p_session uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
begin
  update public.focus_sessions
  set accumulated_paused_seconds=accumulated_paused_seconds +
      greatest(0, extract(epoch from(now()-paused_at))::integer),
      paused_at=null
  where id=p_session
    and user_id=v_user
    and status='active'
    and paused_at is not null
  returning * into v_row;
  if not found then
    raise exception using errcode='P0002', message='Paused session not found.';
  end if;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.cancel_focus_session(p_session uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
begin
  update public.focus_sessions
  set status='cancelled',
      ended_at=now(),
      duration_seconds=0,
      paused_at=null
  where id=p_session
    and user_id=v_user
    and status='active'
  returning * into v_row;
  if not found then
    raise exception using errcode='P0002', message='Active session not found.';
  end if;
  update public.track_progress
  set active_session_id=null, updated_at=now()
  where user_id=v_user and track_id=v_row.track_id;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.finish_focus_session(p_session uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
  v_elapsed integer;
begin
  update public.focus_sessions s
  set ended_at=now(),
      duration_seconds=
        greatest(
          0,
          extract(epoch from(now()-s.started_at))::integer
          - s.accumulated_paused_seconds
          - case
              when s.paused_at is not null
              then extract(epoch from(now()-s.paused_at))::integer
              else 0
            end
        ),
      status='finished',
      paused_at=null
  where s.id=p_session
    and s.user_id=v_user
    and s.status='active'
  returning s.* into v_row;
  if not found then
    raise exception using errcode='P0002', message='Active session not found.';
  end if;
  v_elapsed:=coalesce(v_row.duration_seconds,0);
  if v_elapsed>=60 then
    perform public.award_xp(
      'session-xp:'||p_session::text,
      'focus_session_finished',
      least(30,greatest(10,(v_elapsed/1800)*10)),
      p_session,
      v_row.track_id
    );
    insert into public.learning_events(
      user_id,track_id,event_type,source_id,event_key
    ) values (
      v_user,v_row.track_id,'focus_session_finished',p_session,'session-event:'||p_session::text
    ) on conflict(user_id,event_key) do nothing;
    insert into public.user_activity_daily(
      user_id,track_id,day,study_seconds
    ) values (
      v_user,v_row.track_id,current_date,v_elapsed
    ) on conflict(user_id,track_id,day) do update
      set study_seconds=public.user_activity_daily.study_seconds+excluded.study_seconds;
  end if;
  update public.track_progress
  set active_session_id=null,updated_at=now()
  where user_id=v_user and track_id=v_row.track_id;
  return to_jsonb(v_row);
end;
$$;

grant execute on function public.pause_focus_session(uuid) to authenticated;
grant execute on function public.resume_focus_session(uuid) to authenticated;
grant execute on function public.cancel_focus_session(uuid) to authenticated;
grant execute on function public.finish_focus_session(uuid) to authenticated;

commit;

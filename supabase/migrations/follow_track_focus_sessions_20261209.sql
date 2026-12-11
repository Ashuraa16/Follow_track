begin;

drop function if exists public.start_focus_session(uuid);
drop function if exists public.finish_focus_session(uuid);

alter table public.focus_sessions
  add column if not exists title text,
  add column if not exists configured_duration_seconds integer,
  add column if not exists module_id uuid,
  add column if not exists topics_completed integer not null default 0,
  add column if not exists paused_at timestamptz,
  add column if not exists accumulated_paused_seconds integer not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.focus_sessions'::regclass
      and conname='focus_sessions_configured_duration_check'
  ) then
    alter table public.focus_sessions
      add constraint focus_sessions_configured_duration_check
      check (configured_duration_seconds is null or
             (configured_duration_seconds between 1800 and 10800));
  end if;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.focus_sessions'::regclass
      and conname='focus_sessions_module_track_fkey'
  ) then
    alter table public.focus_sessions
      add constraint focus_sessions_module_track_fkey
      foreign key (module_id, track_id)
      references public.track_modules(id, track_id)
      on delete set null;
  end if;
end $$;

alter table public.user_activity_daily
  add column if not exists topics_completed integer not null default 0;

create or replace function public.start_focus_session(
  p_track uuid,
  p_duration_seconds integer default 1800,
  p_title text default null,
  p_module uuid default null,
  p_topic uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
begin
  if v_user is null then
    raise exception using errcode='P0001', message='Authentication required.';
  end if;
  if p_duration_seconds is null or p_duration_seconds < 1800 or p_duration_seconds > 10800 then
    raise exception using errcode='22023', message='Session duration must be between 30 and 180 minutes.';
  end if;

  select s.* into v_row
  from public.focus_sessions s
  where s.user_id=v_user and s.track_id=p_track and s.status='active'
  limit 1;

  if found then
    return to_jsonb(v_row);
  end if;

  insert into public.focus_sessions(
    user_id, track_id, started_at, status, title,
    configured_duration_seconds, duration_seconds, module_id, topic_id,
    topics_completed
  )
  values(
    v_user, p_track, now(), 'active',
    nullif(btrim(coalesce(p_title,'')), ''),
    p_duration_seconds, p_duration_seconds, p_module, p_topic, 0
  )
  returning * into v_row;

  update public.track_progress
  set active_session_id=v_row.id, updated_at=now()
  where user_id=v_user and track_id=p_track;

  return to_jsonb(v_row);
end;
$$;

create or replace function public.finish_focus_session(
  p_session uuid,
  p_topics_completed integer default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
  v_elapsed integer;
  v_topics integer;
begin
  update public.focus_sessions s
  set ended_at=now(),
      duration_seconds=
        greatest(
          0,
          extract(epoch from(now()-s.started_at))::integer
          - s.accumulated_paused_seconds
          - case when s.paused_at is not null
            then extract(epoch from(now()-s.paused_at))::integer
            else 0 end
        ),
      topics_completed=greatest(0,coalesce(p_topics_completed,s.topics_completed)),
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
  v_topics:=coalesce(v_row.topics_completed,0);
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
      user_id,track_id,day,study_seconds,topics_completed
    ) values (
      v_user,v_row.track_id,current_date,v_elapsed,v_topics
    ) on conflict(user_id,track_id,day) do update
      set study_seconds=public.user_activity_daily.study_seconds+excluded.study_seconds,
          topics_completed=public.user_activity_daily.topics_completed+excluded.topics_completed;
  end if;
  update public.track_progress
  set active_session_id=null,updated_at=now()
  where user_id=v_user and track_id=v_row.track_id;
  return to_jsonb(v_row);
end;
$$;

grant execute on function public.start_focus_session(uuid,integer,text,uuid,uuid) to authenticated;
grant execute on function public.finish_focus_session(uuid,integer) to authenticated;

create or replace function public.reset_focus_session(p_session uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_row public.focus_sessions%rowtype;
begin
  update public.focus_sessions s
  set started_at=now(),
      paused_at=null,
      accumulated_paused_seconds=0,
      ended_at=null,
      duration_seconds=coalesce(s.configured_duration_seconds,1800),
      status='active'
  where s.id=p_session
    and s.user_id=v_user
    and s.status='active'
  returning s.* into v_row;
  if not found then
    raise exception using errcode='P0002', message='Active session not found.';
  end if;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.set_focus_session_context(
  p_session uuid,
  p_module uuid default null,
  p_topic uuid default null
)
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
  set module_id=p_module,
      topic_id=p_topic
  where id=p_session
    and user_id=v_user
    and status='active'
  returning * into v_row;
  if not found then
    raise exception using errcode='P0002', message='Active session not found.';
  end if;
  return to_jsonb(v_row);
end;
$$;

grant execute on function public.reset_focus_session(uuid) to authenticated;
grant execute on function public.set_focus_session_context(uuid,uuid,uuid) to authenticated;

commit;

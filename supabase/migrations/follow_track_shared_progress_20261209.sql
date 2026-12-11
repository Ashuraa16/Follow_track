begin;

create table if not exists public.track_share_links (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  track_id uuid not null,
  code text not null,
  is_active boolean not null default true,
  show_global_stats boolean not null default true,
  show_activity boolean not null default true,
  show_current_focus boolean not null default false,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  constraint track_share_links_code_check
    check (code ~ '^[0-9A-Za-z]{8}$'),
  constraint track_share_links_user_track_fkey
    foreign key (user_id, track_id)
    references public.user_tracks(user_id, track_id)
    on delete cascade
);

create unique index if not exists track_share_links_code_uidx
  on public.track_share_links(code);
create unique index if not exists track_share_links_one_active_per_track_uidx
  on public.track_share_links(user_id, track_id)
  where is_active and revoked_at is null;

alter table public.track_share_links enable row level security;

revoke all on table public.track_share_links from public, anon, authenticated;

drop policy if exists track_share_links_owner_select on public.track_share_links;
create policy track_share_links_owner_select
  on public.track_share_links
  for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists track_share_links_owner_insert on public.track_share_links;
create policy track_share_links_owner_insert
  on public.track_share_links
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists track_share_links_owner_update on public.track_share_links;
create policy track_share_links_owner_update
  on public.track_share_links
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create index if not exists topic_progress_user_track_shared_idx
  on public.topic_progress(user_id, track_id);
create index if not exists focus_sessions_user_track_started_shared_idx
  on public.focus_sessions(user_id, track_id, started_at desc);
create index if not exists learning_events_user_track_created_shared_idx
  on public.learning_events(user_id, track_id, created_at desc);
create index if not exists practice_task_progress_user_track_completed_shared_idx
  on public.practice_task_progress(user_id, track_id, completed_at);
create index if not exists interview_question_progress_user_track_state_shared_idx
  on public.interview_question_progress(user_id, track_id, state, updated_at);

commit;
begin;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create or replace function private.generate_track_share_code()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_alphabet constant text := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  v_bytes bytea;
  v_value integer;
  v_code text := '';
  v_index integer;
begin
  while pg_catalog.length(v_code) < 8 loop
    v_bytes := extensions.gen_random_bytes(16);
    for v_index in 0..pg_catalog.length(v_bytes) - 1 loop
      v_value := pg_catalog.get_byte(v_bytes, v_index);
      if v_value < 248 then
        v_code := v_code || pg_catalog.substr(v_alphabet, (v_value % 62) + 1, 1);
        if pg_catalog.length(v_code) = 8 then
          return v_code;
        end if;
      end if;
    end loop;
  end loop;
  return v_code;
end;
$function$;

revoke all on function private.generate_track_share_code() from public, anon, authenticated;

create or replace function public.create_or_get_share_link(p_track uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_code text;
  v_attempt integer;
  v_show_global boolean := true;
  v_show_activity boolean := true;
  v_show_focus boolean := false;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to share this track.';
  end if;

  perform 1
  from public.user_tracks ut
  join public.learning_tracks lt on lt.id = ut.track_id
  where ut.user_id = v_user
    and ut.track_id = p_track
    and ut.role = 'owner'
    and ut.archived_at is null
    and lt.archived_at is null
  for update of ut;
  if not found then
    raise exception using errcode = '42501', message = 'Track sharing is only available to its owner.';
  end if;

  select sl.code into v_code
  from public.track_share_links sl
  where sl.user_id = v_user
    and sl.track_id = p_track
    and sl.is_active
    and sl.revoked_at is null;
  if found then
    return v_code;
  end if;

  for v_attempt in 1..5 loop
    v_code := private.generate_track_share_code();
    begin
      insert into public.track_share_links(user_id, track_id, code)
      values (v_user, p_track, v_code);
      return v_code;
    exception when unique_violation then
      select sl.code into v_code
      from public.track_share_links sl
      where sl.user_id = v_user
        and sl.track_id = p_track
        and sl.is_active
        and sl.revoked_at is null;
      if found then
        return v_code;
      end if;
    end;
  end loop;

  raise exception using errcode = '23505', message = 'Could not create a share link. Try again.';
end;
$function$;

create or replace function public.update_share_link_settings(
  p_track uuid,
  p_show_global boolean,
  p_show_activity boolean,
  p_show_focus boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to update sharing settings.';
  end if;
  if p_show_global is null or p_show_activity is null or p_show_focus is null then
    raise exception using errcode = '22023', message = 'All privacy settings are required.';
  end if;

  perform 1
  from public.user_tracks ut
  join public.learning_tracks lt on lt.id = ut.track_id
  where ut.user_id = v_user
    and ut.track_id = p_track
    and ut.role = 'owner'
    and ut.archived_at is null
    and lt.archived_at is null
  for update of ut;
  if not found then
    raise exception using errcode = '42501', message = 'Track sharing is only available to its owner.';
  end if;

  update public.track_share_links sl
  set show_global_stats = p_show_global,
      show_activity = p_show_activity,
      show_current_focus = p_show_focus
  where sl.user_id = v_user
    and sl.track_id = p_track
    and sl.is_active
    and sl.revoked_at is null;

  if not found then
    raise exception using errcode = 'P0002', message = 'Active share link not found.';
  end if;
  return true;
end;
$function$;

create or replace function public.revoke_share_link(p_track uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to stop sharing.';
  end if;

  perform 1
  from public.user_tracks ut
  where ut.user_id = v_user
    and ut.track_id = p_track
    and ut.role = 'owner'
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Track sharing is only available to its owner.';
  end if;

  update public.track_share_links sl
  set is_active = false,
      revoked_at = coalesce(sl.revoked_at, pg_catalog.now())
  where sl.user_id = v_user
    and sl.track_id = p_track
    and sl.is_active
    and sl.revoked_at is null;
  return found;
end;
$function$;

create or replace function public.regenerate_share_link(p_track uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_code text;
  v_attempt integer;
  v_show_global boolean;
  v_show_activity boolean;
  v_show_focus boolean;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to regenerate this link.';
  end if;

  perform 1
  from public.user_tracks ut
  join public.learning_tracks lt on lt.id = ut.track_id
  where ut.user_id = v_user
    and ut.track_id = p_track
    and ut.role = 'owner'
    and ut.archived_at is null
    and lt.archived_at is null
  for update of ut;
  if not found then
    raise exception using errcode = '42501', message = 'Track sharing is only available to its owner.';
  end if;

  select sl.show_global_stats, sl.show_activity, sl.show_current_focus
  into v_show_global, v_show_activity, v_show_focus
  from public.track_share_links sl
  where sl.user_id = v_user
    and sl.track_id = p_track
    and sl.is_active
    and sl.revoked_at is null
  for update;
  if not found then
    v_show_global := true;
    v_show_activity := true;
    v_show_focus := false;
  end if;

  update public.track_share_links
  set is_active = false, revoked_at = pg_catalog.now()
  where user_id = v_user
    and track_id = p_track
    and is_active
    and revoked_at is null;

  for v_attempt in 1..5 loop
    v_code := private.generate_track_share_code();
    begin
      insert into public.track_share_links(
        user_id, track_id, code, show_global_stats, show_activity, show_current_focus
      )
      values (
        v_user, p_track, v_code, v_show_global, v_show_activity, v_show_focus
      );
      return v_code;
    exception when unique_violation then
      null;
    end;
  end loop;

  raise exception using errcode = '23505', message = 'Could not create a new share link. Try again.';
end;
$function$;

create or replace function public.get_my_share_links()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_links jsonb;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to view your share links.';
  end if;

  select coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'track_id', sl.track_id,
        'track_name', lt.name,
        'code', sl.code,
        'show_global_stats', sl.show_global_stats,
        'show_activity', sl.show_activity,
        'show_current_focus', sl.show_current_focus
      ) order by sl.created_at desc
    ),
    '[]'::jsonb
  )
  into v_links
  from public.track_share_links sl
  join public.user_tracks ut
    on ut.user_id = sl.user_id and ut.track_id = sl.track_id
  join public.learning_tracks lt on lt.id = sl.track_id
  where sl.user_id = v_user
    and sl.is_active
    and sl.revoked_at is null
    and ut.role = 'owner'
    and ut.archived_at is null
    and lt.archived_at is null;

  return v_links;
end;
$function$;

revoke all on function public.create_or_get_share_link(uuid) from public, anon, authenticated;
revoke all on function public.update_share_link_settings(uuid, boolean, boolean, boolean) from public, anon, authenticated;
revoke all on function public.revoke_share_link(uuid) from public, anon, authenticated;
revoke all on function public.regenerate_share_link(uuid) from public, anon, authenticated;
revoke all on function public.get_my_share_links() from public, anon, authenticated;

grant execute on function public.create_or_get_share_link(uuid) to authenticated;
grant execute on function public.update_share_link_settings(uuid, boolean, boolean, boolean) to authenticated;
grant execute on function public.revoke_share_link(uuid) to authenticated;
grant execute on function public.regenerate_share_link(uuid) to authenticated;
grant execute on function public.get_my_share_links() to authenticated;

commit;
begin;

create or replace function public.get_shared_progress(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_link public.track_share_links%rowtype;
  v_profile public.profiles%rowtype;
  v_track public.learning_tracks%rowtype;
  v_timezone text;
  v_now timestamptz := pg_catalog.now();
  v_today date;
  v_started_on date;
  v_payload jsonb;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    return null;
  end if;

  select sl.* into v_link
  from public.track_share_links sl
  join public.user_tracks ut
    on ut.user_id = sl.user_id and ut.track_id = sl.track_id
  join public.learning_tracks lt on lt.id = sl.track_id
  where sl.code = p_code
    and sl.is_active
    and sl.revoked_at is null
    and ut.archived_at is null
    and lt.archived_at is null
  limit 1;
  if not found then
    return null;
  end if;

  select p.* into v_profile
  from public.profiles p
  where p.id = v_link.user_id;
  if not found then
    return null;
  end if;

  select lt.* into v_track
  from public.learning_tracks lt
  where lt.id = v_link.track_id
    and lt.archived_at is null;
  if not found then
    return null;
  end if;

  v_timezone := coalesce(nullif(pg_catalog.btrim(v_profile.timezone), ''), 'UTC');
  if not exists (
    select 1 from pg_catalog.pg_timezone_names tz where tz.name = v_timezone
  ) then
    v_timezone := 'UTC';
  end if;
  v_today := (v_now at time zone v_timezone)::date;

  select (ut.enrolled_at at time zone v_timezone)::date
  into v_started_on
  from public.user_tracks ut
  where ut.user_id = v_link.user_id and ut.track_id = v_link.track_id;

  with
  topic_by_module as (
    select
      t.module_id,
      count(*)::integer as total,
      count(*) filter (where p.completed_at is not null)::integer as done,
      min((p.completed_at at time zone v_timezone)::date)
        filter (where p.completed_at is not null) as first_completed,
      max((p.completed_at at time zone v_timezone)::date)
        filter (where p.completed_at is not null) as last_completed
    from public.track_topics t
    left join public.topic_progress p
      on p.user_id = v_link.user_id
     and p.track_id = v_link.track_id
     and p.topic_id = t.id
    where t.track_id = v_link.track_id
      and t.parent_topic_id is null
    group by t.module_id
  ),
  task_by_module as (
    select
      t.module_id,
      count(*)::integer as total,
      count(*) filter (where p.completed_at is not null)::integer as done
    from public.practice_tasks t
    left join public.practice_task_progress p
      on p.user_id = v_link.user_id
     and p.track_id = v_link.track_id
     and p.task_id = t.id
    where t.track_id = v_link.track_id
    group by t.module_id
  ),
  challenge_by_module as (
    select
      q.module_id,
      count(*)::integer as total,
      count(*) filter (where p.state = 'practised')::integer as done
    from public.interview_questions q
    left join public.interview_question_progress p
      on p.user_id = v_link.user_id
     and p.track_id = v_link.track_id
     and p.question_id = q.id
    where q.track_id = v_link.track_id
    group by q.module_id
  ),
  session_by_module as (
    select
      s.module_id,
      sum(s.duration_seconds)::bigint as study_seconds
    from public.focus_sessions s
    where s.user_id = v_link.user_id
      and s.track_id = v_link.track_id
      and s.status = 'finished'
      and s.ended_at is not null
      and s.duration_seconds >= 60
      and s.module_id is not null
    group by s.module_id
  ),
  module_base as (
    select
      m.id,
      m.position,
      m.title,
      m.summary,
      coalesce(tp.total, 0) as topics_total,
      coalesce(tp.done, 0) as topics_done,
      tp.first_completed,
      tp.last_completed,
      coalesce(pt.total, 0) as tasks_total,
      coalesce(pt.done, 0) as tasks_done,
      coalesce(ch.total, 0) as challenges_total,
      coalesce(ch.done, 0) as challenges_done,
      sm.study_seconds
    from public.track_modules m
    left join topic_by_module tp on tp.module_id = m.id
    left join task_by_module pt on pt.module_id = m.id
    left join challenge_by_module ch on ch.module_id = m.id
    left join session_by_module sm on sm.module_id = m.id
    where m.track_id = v_link.track_id
  ),
  active_module as (
    select m.id
    from module_base m
    where m.topics_total > 0 and m.topics_done < m.topics_total
    order by m.position, m.id
    limit 1
  ),
  module_totals as (
    select
      count(*)::integer as total,
      count(*) filter (where m.topics_done = m.topics_total)::integer as done,
      coalesce(sum(m.topics_total), 0)::integer as topics_total,
      coalesce(sum(m.topics_done), 0)::integer as topics_done,
      coalesce(sum(m.tasks_total), 0)::integer as tasks_total,
      coalesce(sum(m.tasks_done), 0)::integer as tasks_done,
      coalesce(sum(m.challenges_total), 0)::integer as challenges_total,
      coalesce(sum(m.challenges_done), 0)::integer as challenges_done
    from module_base m
  ),
  module_json as (
    select coalesce(
      pg_catalog.jsonb_agg(rendered.data order by rendered.position, rendered.id),
      '[]'::jsonb
    ) as data
    from (
      select
        m.position,
        m.id,
        pg_catalog.jsonb_build_object(
          'position', m.position,
          'title', m.title,
          'summary', m.summary,
          'percent', case
            when m.topics_total = 0 then 0
            else round(100.0 * m.topics_done / m.topics_total)::integer
          end,
          'status', case
            when m.topics_total = 0 then 'upcoming'
            when m.topics_done = m.topics_total then 'completed'
            when m.id = (select id from active_module) then 'active'
            else 'upcoming'
          end,
          'tasks', pg_catalog.jsonb_build_object('done', m.tasks_done, 'total', m.tasks_total),
          'challenges', pg_catalog.jsonb_build_object('done', m.challenges_done, 'total', m.challenges_total),
          'topic_counts', pg_catalog.jsonb_build_object('done', m.topics_done, 'total', m.topics_total),
          'topics', (
            select coalesce(pg_catalog.jsonb_agg(topic_row.data order by topic_row.position, topic_row.id), '[]'::jsonb)
            from (
              select
                t.position,
                t.id,
                pg_catalog.jsonb_build_object(
                  'title', t.title,
                  'completed', (p.completed_at is not null),
                  'mastery', coalesce(p.mastery, 'learning'),
                  'completed_date', case
                    when p.completed_at is null then null
                    else pg_catalog.to_char((p.completed_at at time zone v_timezone)::date, 'YYYY-MM-DD')
                  end
                ) as data
              from public.track_topics t
              left join public.topic_progress p
                on p.user_id = v_link.user_id
               and p.track_id = v_link.track_id
               and p.topic_id = t.id
              where t.track_id = v_link.track_id
                and t.module_id = m.id
                and t.parent_topic_id is null
              order by t.position, t.id
              limit 300
            ) topic_row
          ),
          'completed_on', case
            when m.topics_total > 0 and m.topics_done = m.topics_total
              then pg_catalog.to_char(m.last_completed, 'YYYY-MM-DD')
            else null
          end,
          'days_taken', case
            when m.first_completed is null then null
            else greatest(1, coalesce(m.last_completed, v_today) - m.first_completed + 1)
          end,
          'study_seconds', case when v_link.show_activity then m.study_seconds else null end
        ) as data
      from module_base m
      order by m.position, m.id
      limit 200
    ) rendered
  ),
  topic_daily as (
    select
      (p.completed_at at time zone v_timezone)::date as activity_day,
      count(*)::integer as topics
    from public.topic_progress p
    join public.track_topics t
      on t.id = p.topic_id and t.track_id = p.track_id
     and t.parent_topic_id is null
    where p.user_id = v_link.user_id
      and p.track_id = v_link.track_id
      and p.completed_at is not null
    group by (p.completed_at at time zone v_timezone)::date
  ),
  practice_daily as (
    select
      (p.completed_at at time zone v_timezone)::date as activity_day,
      count(*)::integer as tasks
    from public.practice_task_progress p
    join public.practice_tasks t
      on t.id = p.task_id and t.track_id = p.track_id
    where p.user_id = v_link.user_id
      and p.track_id = v_link.track_id
      and p.completed_at is not null
    group by (p.completed_at at time zone v_timezone)::date
  ),
  challenge_daily as (
    select
      (p.updated_at at time zone v_timezone)::date as activity_day,
      count(*)::integer as challenges
    from public.interview_question_progress p
    join public.interview_questions q
      on q.id = p.question_id and q.track_id = p.track_id
    where p.user_id = v_link.user_id
      and p.track_id = v_link.track_id
      and p.state = 'practised'
    group by (p.updated_at at time zone v_timezone)::date
  ),
  session_daily as (
    select
      (s.ended_at at time zone v_timezone)::date as activity_day,
      sum(s.duration_seconds)::bigint as study_seconds,
      count(*)::integer as sessions
    from public.focus_sessions s
    where s.user_id = v_link.user_id
      and s.track_id = v_link.track_id
      and s.status = 'finished'
      and s.ended_at is not null
      and s.duration_seconds >= 60
    group by (s.ended_at at time zone v_timezone)::date
  ),
  activity_daily as (
    select
      days.activity_day,
      coalesce(tp.topics, 0) as topics,
      coalesce(pr.tasks, 0) as tasks,
      coalesce(ch.challenges, 0) as challenges,
      coalesce(se.study_seconds, 0)::bigint as study_seconds,
      coalesce(se.sessions, 0) as sessions
    from (
      select gs::date as activity_day
      from pg_catalog.generate_series(v_today - 83, v_today, interval '1 day') gs
    ) days
    left join topic_daily tp on tp.activity_day = days.activity_day
    left join practice_daily pr on pr.activity_day = days.activity_day
    left join challenge_daily ch on ch.activity_day = days.activity_day
    left join session_daily se on se.activity_day = days.activity_day
  ),
  daily_levels as (
    select
      d.activity_day,
      case
        when d.topics + d.tasks + d.challenges + d.study_seconds / 3600.0 <= 0 then 0
        else ntile(4) over (
          order by d.topics + d.tasks + d.challenges + d.study_seconds / 3600.0
        )
      end as level
    from activity_daily d
    where d.topics + d.tasks + d.challenges + d.study_seconds / 3600.0 > 0
  ),
  heatmap_days as (
    select gs::date as activity_day
    from pg_catalog.generate_series(
      date_trunc('week', v_today::timestamp)::date - 77,
      date_trunc('week', v_today::timestamp)::date + 6,
      interval '1 day'
    ) gs
  ),
  heatmap_json as (
    select coalesce(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'date', pg_catalog.to_char(d.activity_day, 'YYYY-MM-DD'),
          'level', coalesce(l.level, 0)
        ) order by d.activity_day
      ),
      '[]'::jsonb
    ) as data
    from heatmap_days d
    left join daily_levels l on l.activity_day = d.activity_day
  ),
  active_30 as (
    select
      d.activity_day,
      row_number() over (order by d.activity_day) as rn
    from activity_daily d
    where d.activity_day >= v_today - 29
      and (d.topics + d.tasks + d.challenges > 0 or d.study_seconds > 0)
  ),
  streak_runs as (
    select activity_day - rn::integer as run_key
    from active_30
  ),
  consistency_stats as (
    select
      (select count(*)::integer from activity_daily d
        where d.activity_day >= v_today - 29
          and (d.topics + d.tasks + d.challenges > 0 or d.study_seconds > 0)) as active_days_30,
      (select coalesce(max(run_count), 0)::integer
       from (
         select count(*) as run_count
         from streak_runs
         group by run_key
       ) runs) as best_run
  ),
  week_stats as (
    select
      count(*) filter (
        where d.activity_day >= v_today - 6
          and (d.topics + d.tasks + d.challenges > 0 or d.study_seconds > 0)
      )::integer as active_days_7,
      coalesce(sum(d.topics + d.tasks + d.challenges) filter (where d.activity_day >= v_today - 6), 0)::integer
        as activities_total
    from activity_daily d
  ),
  weekly_json as (
    select coalesce(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'label', case when weeks.week_number = 0 then 'This' else 'W-' || weeks.week_number::text end,
          'week_start', pg_catalog.to_char(weeks.week_start, 'YYYY-MM-DD'),
          'study_seconds', coalesce((
            select sum(s.duration_seconds)::bigint
            from public.focus_sessions s
            where s.user_id = v_link.user_id
              and s.track_id = v_link.track_id
              and s.status = 'finished'
              and s.ended_at is not null
              and s.duration_seconds >= 60
              and (s.ended_at at time zone v_timezone)::date >= weeks.week_start
              and (s.ended_at at time zone v_timezone)::date < weeks.week_start + 7
          ), 0)
        ) order by weeks.week_start
      ),
      '[]'::jsonb
    ) as data
    from (
      select
        i as week_number,
        date_trunc('week', v_today::timestamp)::date - (i * 7) as week_start
      from pg_catalog.generate_series(0, 7) i
    ) weeks
  ),
  study_stats as (
    select
      count(*)::integer as sessions,
      coalesce(sum(s.duration_seconds), 0)::bigint as total_seconds,
      round(avg(s.duration_seconds))::bigint as average_seconds,
      max(s.duration_seconds)::bigint as longest_seconds
    from public.focus_sessions s
    where s.user_id = v_link.user_id
      and s.track_id = v_link.track_id
      and s.status = 'finished'
      and s.ended_at is not null
      and s.duration_seconds >= 60
  ),
  best_day as (
    select d.activity_day, d.topics + d.tasks + d.challenges as activities, d.study_seconds
    from activity_daily d
    where d.topics + d.tasks + d.challenges > 0 or d.study_seconds > 0
    order by d.topics + d.tasks + d.challenges desc, d.study_seconds desc, d.activity_day desc
    limit 1
  ),
  mastery_stats as (
    select
      count(*) filter (where p.mastery = 'learning')::integer as learning,
      count(*) filter (where p.mastery = 'review')::integer as review,
      count(*) filter (where p.mastery = 'confident')::integer as confident,
      count(*)::integer as completed
    from public.topic_progress p
    join public.track_topics t
      on t.id = p.topic_id and t.track_id = p.track_id
     and t.parent_topic_id is null
    where p.user_id = v_link.user_id
      and p.track_id = v_link.track_id
      and p.completed_at is not null
  ),
  curve_start as (
    select greatest(coalesce(v_started_on, v_today), v_today - 118) as first_day
  ),
  curve_daily as (
    select
      gs::date as activity_day,
      coalesce(tp.topics, 0) as topics
    from curve_start cs
    cross join pg_catalog.generate_series(cs.first_day, v_today, interval '1 day') gs
    left join topic_daily tp on tp.activity_day = gs::date
  ),
  curve_prior as (
    select coalesce(sum(tp.topics), 0)::integer as topics
    from topic_daily tp, curve_start cs
    where tp.activity_day < cs.first_day
  ),
  curve_actual as (
    select
      cd.activity_day,
      (select topics from curve_prior)
        + sum(cd.topics) over (order by cd.activity_day)::integer as completed
    from curve_daily cd
  ),
  topic_history as (
    select
      coalesce(sum(tp.topics), 0)::integer as completions,
      min(tp.activity_day) as first_day,
      coalesce(sum(tp.topics) filter (where tp.activity_day >= v_today - 27), 0)::integer as last_28
    from topic_daily tp
  ),
  pace_counts as (
    select
      coalesce(sum(tp.topics) filter (where tp.activity_day >= v_today - 13), 0)::integer as recent_14,
      coalesce(sum(tp.topics) filter (where tp.activity_day >= v_today - 27 and tp.activity_day < v_today - 13), 0)::integer as previous_14
    from topic_daily tp
  ),
  estimate as (
    select
      case
        when h.completions >= 3
          and h.first_day is not null
          and v_today - h.first_day >= 6
          and h.last_28 > 0
          and mt.topics_total > mt.topics_done
          and ceil((mt.topics_total - mt.topics_done)::numeric / (h.last_28::numeric / 28.0)) <= 730
        then ceil((mt.topics_total - mt.topics_done)::numeric / (h.last_28::numeric / 28.0))::integer
        else null
      end as days_remaining
    from topic_history h
    cross join module_totals mt
  ),
  curve_json as (
    select coalesce(
      pg_catalog.jsonb_agg(points.point order by points.day_number, points.projected),
      '[]'::jsonb
    ) as data
    from (
      select
        (ca.activity_day - coalesce(v_started_on, v_today) + 1) as day_number,
        false as projected,
        pg_catalog.jsonb_build_object(
          'day', ca.activity_day - coalesce(v_started_on, v_today) + 1,
          'date', pg_catalog.to_char(ca.activity_day, 'YYYY-MM-DD'),
          'completed', ca.completed,
          'projected', false
        ) as point
      from curve_actual ca
      cross join module_totals mt
      where mt.topics_done > 0
      union all
      select
        (v_today - coalesce(v_started_on, v_today) + 1 + e.days_remaining) as day_number,
        true as projected,
        pg_catalog.jsonb_build_object(
          'day', v_today - coalesce(v_started_on, v_today) + 1 + e.days_remaining,
          'date', pg_catalog.to_char(v_today + e.days_remaining, 'YYYY-MM-DD'),
          'completed', mt.topics_total,
          'projected', true
        ) as point
      from estimate e
      cross join module_totals mt
      where e.days_remaining is not null
    ) points
  ),
  track_xp as (
    select coalesce(sum(d.xp_earned), 0)::integer as earned
    from public.user_activity_daily d
    where d.user_id = v_link.user_id and d.track_id = v_link.track_id
  ),
  global_stats as (
    select
      us.lifetime_xp,
      us.current_streak,
      us.longest_streak,
      rt.name as rank_name,
      rt.icon as rank_icon,
      rt.color as rank_color,
      next_rank.name as next_rank_name,
      case when next_rank.id is null then null
        else greatest(0, next_rank.minimum_xp - us.lifetime_xp)
      end as xp_to_next_rank,
      next_rank.minimum_xp as next_rank_minimum_xp,
      rt.minimum_xp as current_rank_minimum_xp,
      league.data as league,
      achievement_data.data as achievements,
      reward_data.data as rewards
    from public.user_stats us
    left join public.rank_tiers rt on rt.id = us.rank_tier_id
    left join lateral (
      select r.id, r.name, r.minimum_xp
      from public.rank_tiers r
      where r.minimum_xp > us.lifetime_xp
      order by r.minimum_xp
      limit 1
    ) next_rank on true
    left join lateral (
      select pg_catalog.jsonb_build_object(
        'name', tier.name,
        'points', lm.points,
        'next_tier_name', next_tier.name,
        'next_tier_minimum_points', next_tier.minimum_points,
        'progress_percent', case
          when next_tier.minimum_points is null then null
          when next_tier.minimum_points <= tier.minimum_points then null
          else least(100, greatest(0, round(
            100.0 * (lm.points - tier.minimum_points)
              / (next_tier.minimum_points - tier.minimum_points)
          )::integer))
        end
      ) as data
      from public.league_seasons season
      join public.league_memberships lm
        on lm.season_id = season.id and lm.user_id = us.user_id
      join public.league_tiers tier on tier.id = lm.league_tier_id
      left join lateral (
        select t.name, t.minimum_points
        from public.league_tiers t
        where t.position > tier.position
        order by t.position
        limit 1
      ) next_tier on true
      where season.is_active
        and season.starts_at <= v_now
        and season.ends_at >= v_now
      order by season.starts_at desc
      limit 1
    ) league on true
    left join lateral (
      select pg_catalog.jsonb_build_object(
        'total', (
          select count(*)::integer
          from public.user_achievements ua
          where ua.user_id = us.user_id
        ),
        'latest', coalesce((
          select pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
              'name', ad.name,
              'icon', ad.icon,
              'earned_at', ua.earned_at
            ) order by ua.earned_at desc
          )
          from (
            select ua.achievement_id, ua.earned_at
            from public.user_achievements ua
            where ua.user_id = us.user_id
            order by ua.earned_at desc
            limit 6
          ) ua
          join public.achievement_definitions ad on ad.id = ua.achievement_id
        ), '[]'::jsonb)
      ) as data
    ) achievement_data on true
    left join lateral (
      select coalesce(
        pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'title', r.title,
            'icon', r.icon,
            'claimed_at', rc.claimed_at
          ) order by rc.claimed_at desc
        ),
        '[]'::jsonb
      ) as data
      from (
        select rc.reward_id, rc.claimed_at
        from public.reward_claims rc
        where rc.user_id = us.user_id and rc.track_id = v_link.track_id
        order by rc.claimed_at desc
        limit 50
      ) rc
      join public.rewards r on r.id = rc.reward_id and r.track_id = v_link.track_id
    ) reward_data on true
    where us.user_id = v_link.user_id
    limit 1
  ),
  focus_data as (
    select pg_catalog.jsonb_build_object(
      'module_title', m.title,
      'topic_title', t.title
    ) as data
    from public.focus_sessions s
    left join public.track_modules m
      on m.id = s.module_id and m.track_id = s.track_id
    left join public.track_topics t
      on t.id = s.topic_id and t.track_id = s.track_id
    where s.user_id = v_link.user_id
      and s.track_id = v_link.track_id
      and s.status = 'active'
      and s.paused_at is null
    order by s.started_at desc
    limit 1
  ),
  last_activity as (
    select max(activity_at) as activity_at
    from (
      select e.created_at as activity_at
      from public.learning_events e
      where e.user_id = v_link.user_id and e.track_id = v_link.track_id
      union all
      select p.completed_at
      from public.topic_progress p
      where p.user_id = v_link.user_id and p.track_id = v_link.track_id and p.completed_at is not null
      union all
      select p.completed_at
      from public.practice_task_progress p
      where p.user_id = v_link.user_id and p.track_id = v_link.track_id and p.completed_at is not null
      union all
      select p.updated_at
      from public.interview_question_progress p
      where p.user_id = v_link.user_id and p.track_id = v_link.track_id and p.state = 'practised'
      union all
      select s.ended_at
      from public.focus_sessions s
      where s.user_id = v_link.user_id and s.track_id = v_link.track_id and s.status = 'finished'
    ) activity
  )
  select pg_catalog.jsonb_build_object(
    'v', 1,
    'generated_at', v_now,
    'timezone', v_timezone,
    'flags', pg_catalog.jsonb_build_object(
      'global', v_link.show_global_stats,
      'activity', v_link.show_activity,
      'focus', v_link.show_current_focus
    ),
    'profile', pg_catalog.jsonb_build_object(
      'display_name', v_profile.display_name,
      'username', v_profile.username,
      'avatar_url', case when v_profile.avatar_removed_at is null then v_profile.avatar_url else null end
    ),
    'track', pg_catalog.jsonb_build_object(
      'name', v_track.name,
      'subtitle', v_track.subtitle
    ),
    'core', pg_catalog.jsonb_build_object(
      'overall_percent', case
        when mt.topics_total = 0 then 0
        else round(100.0 * mt.topics_done / mt.topics_total)::integer
      end,
      'modules', pg_catalog.jsonb_build_object('done', mt.done, 'total', mt.total),
      'tasks', pg_catalog.jsonb_build_object('done', mt.tasks_done, 'total', mt.tasks_total),
      'challenges', pg_catalog.jsonb_build_object('done', mt.challenges_done, 'total', mt.challenges_total),
      'topics', pg_catalog.jsonb_build_object('done', mt.topics_done, 'total', mt.topics_total),
      'started_on', pg_catalog.to_char(v_started_on, 'YYYY-MM-DD'),
      'journey_day', greatest(1, v_today - v_started_on + 1),
      'last_active_at', case when v_link.show_activity then la.activity_at else null end,
      'last_updated', v_now,
      'week', case when v_link.show_activity then pg_catalog.jsonb_build_object(
        'active_days_7', ws.active_days_7,
        'activities_total', ws.activities_total
      ) else pg_catalog.jsonb_build_object('active_days_7', null, 'activities_total', null) end
    ),
    'modules', mj.data,
    'insights', case when not v_link.show_activity then null else pg_catalog.jsonb_build_object(
      'cumulative_curve', cj.data,
      'pace', case when th.completions = 0 then null else pg_catalog.jsonb_build_object(
        'topics_per_week', round(pc.recent_14 / 2.0, 1),
        'trend_percent', case when pc.previous_14 = 0 then null
          else round(100.0 * (pc.recent_14 - pc.previous_14) / pc.previous_14, 1)
        end
      ) end,
      'projected_finish', case when e.days_remaining is null then null else pg_catalog.jsonb_build_object(
        'date', pg_catalog.to_char(v_today + e.days_remaining, 'YYYY-MM-DD'),
        'days_remaining', e.days_remaining
      ) end,
      'consistency', pg_catalog.jsonb_build_object(
        'active_days_30', cs.active_days_30,
        'active_percent', round(100.0 * cs.active_days_30 / 30)::integer,
        'best_run', cs.best_run
      ),
      'heatmap', hj.data,
      'weekly_study', wj.data,
      'study', case when ss.sessions = 0 then null else pg_catalog.jsonb_build_object(
        'total_seconds', ss.total_seconds,
        'sessions', ss.sessions,
        'avg_seconds', ss.average_seconds,
        'longest_seconds', ss.longest_seconds
      ) end,
      'best_day', case when bd.activity_day is null then null else pg_catalog.jsonb_build_object(
        'date', pg_catalog.to_char(bd.activity_day, 'YYYY-MM-DD'),
        'activities', bd.activities,
        'study_seconds', bd.study_seconds
      ) end,
      'active_time_bucket', (
        select case
          when count(*) < 5 then null
          else (
            select buckets.bucket
            from (
              select
                case
                  when extract(hour from (s.started_at at time zone v_timezone)) >= 5
                    and extract(hour from (s.started_at at time zone v_timezone)) < 12 then 'Morning'
                  when extract(hour from (s.started_at at time zone v_timezone)) >= 12
                    and extract(hour from (s.started_at at time zone v_timezone)) < 17 then 'Afternoon'
                  when extract(hour from (s.started_at at time zone v_timezone)) >= 17
                    and extract(hour from (s.started_at at time zone v_timezone)) < 22 then 'Evening'
                  else 'Night'
                end as bucket,
                count(*) as sessions
              from public.focus_sessions s
              where s.user_id = v_link.user_id
                and s.track_id = v_link.track_id
                and s.status = 'finished'
                and s.ended_at is not null
                and s.duration_seconds >= 60
              group by 1
              order by count(*) desc, bucket
              limit 1
            ) buckets
          )
        end
        from public.focus_sessions s
        where s.user_id = v_link.user_id
          and s.track_id = v_link.track_id
          and s.status = 'finished'
          and s.ended_at is not null
          and s.duration_seconds >= 60
      ),
      'mastery_mix', case when ms.completed = 0 then null else pg_catalog.jsonb_build_object(
        'learning', pg_catalog.jsonb_build_object('count', ms.learning, 'percent', round(100.0 * ms.learning / ms.completed)::integer),
        'review', pg_catalog.jsonb_build_object('count', ms.review, 'percent', round(100.0 * ms.review / ms.completed)::integer),
        'confident', pg_catalog.jsonb_build_object('count', ms.confident, 'percent', round(100.0 * ms.confident / ms.completed)::integer)
      ) end,
      'confidence_score', case when ms.completed = 0 then null else round(100.0 * ms.confident / ms.completed)::integer end,
      'track_xp', case when not v_link.show_global_stats then null else pg_catalog.jsonb_build_object(
        'total', tx.earned,
        'lifetime_share_percent', case
          when gs.lifetime_xp is null or gs.lifetime_xp = 0 then null
          else round(100.0 * tx.earned / gs.lifetime_xp, 1)
        end
      ) end
    ) end,
    'global', case
      when not v_link.show_global_stats or gs.lifetime_xp is null then null
      else pg_catalog.jsonb_build_object(
        'lifetime_xp', gs.lifetime_xp,
        'rank', case when gs.rank_name is null then null else pg_catalog.jsonb_build_object(
          'name', gs.rank_name,
          'icon', gs.rank_icon,
          'color', gs.rank_color
        ) end,
        'xp_to_next_rank', gs.xp_to_next_rank,
        'next_rank_name', gs.next_rank_name,
        'rank_progress_percent', case
          when gs.next_rank_minimum_xp is null
            or gs.current_rank_minimum_xp is null
            or gs.next_rank_minimum_xp <= gs.current_rank_minimum_xp then null
          else least(100, greatest(0, round(
            100.0 * (gs.lifetime_xp - gs.current_rank_minimum_xp)
              / (gs.next_rank_minimum_xp - gs.current_rank_minimum_xp)
          )::integer))
        end,
        'current_streak', gs.current_streak,
        'longest_streak', gs.longest_streak,
        'league', gs.league,
        'achievements', gs.achievements,
        'rewards', gs.rewards
      )
    end,
    'focus', case
      when not v_link.show_current_focus then null
      else (select fd.data from focus_data fd)
    end
  )
  into v_payload
  from module_totals mt
  cross join module_json mj
  cross join week_stats ws
  cross join heatmap_json hj
  cross join weekly_json wj
  cross join study_stats ss
  cross join consistency_stats cs
  cross join mastery_stats ms
  cross join curve_json cj
  cross join topic_history th
  cross join pace_counts pc
  cross join estimate e
  cross join track_xp tx
  left join global_stats gs on true
  left join best_day bd on true
  cross join last_activity la;

  return v_payload;
end;
$function$;

revoke all on function public.get_shared_progress(text) from public, anon, authenticated;

grant execute on function public.get_shared_progress(text) to anon, authenticated;

alter function public.get_shared_progress(text) set statement_timeout = '3s';

notify pgrst, 'reload schema';

commit;

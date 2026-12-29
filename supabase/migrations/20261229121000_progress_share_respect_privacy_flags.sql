-- Respect per-link privacy toggles in the public progress payload.
-- Global profile metrics and live session details are only returned when opted in.
BEGIN;

CREATE OR REPLACE FUNCTION public.get_track_share(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '3s'
AS $function$
declare
  v_link public.track_share_links%rowtype; v_track public.learning_tracks%rowtype;
  v_profile public.profiles%rowtype; v_enrolled timestamptz;
  v_modules jsonb; v_activity jsonb:='[]'::jsonb; v_updated timestamptz;
  v_global jsonb; v_sessions jsonb:=jsonb_build_object('count',0,'totalSeconds',0); v_achievements_count integer:=0;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then return null; end if;
  select sl.* into v_link
  from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and public.is_account_active(sl.user_id)
    and ut.archived_at is null and ut.admin_removed_at is null and lt.archived_at is null
  limit 1;
  if not found then return null; end if;
  select * into v_track from public.learning_tracks where id=v_link.track_id and archived_at is null;
  if not found or coalesce(v_track.schema_version,1)<4 then return null; end if;
  select * into v_profile from public.profiles where id=v_link.user_id;
  if not found then return null; end if;
  select enrolled_at into v_enrolled from public.user_tracks
  where user_id=v_link.user_id and track_id=v_link.track_id and archived_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'position',m.position,'title',m.title,'summary',m.description,'studySeconds',null,
    'sections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',s.id,'position',s.position,'title',s.title,'summary',s.description,
        'topics',coalesce((
          select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
          from jsonb_array_elements(acts.activities) a(value)
          where a.value->>'sectionId'=s.id::text
            and a.value->>'itemType' in ('topic','subtopic','lesson','concept','reading','video')
        ),'[]'::jsonb),
        'activities',coalesce((
          select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
          from jsonb_array_elements(acts.activities) a(value)
          where a.value->>'sectionId'=s.id::text
        ),'[]'::jsonb)
      ) order by s.position,s.id)
      from public.track_items s where s.track_id=v_link.track_id and s.parent_item_id=m.id and s.item_type in ('section','main_section')
    ),'[]'::jsonb),
    'taskSections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',ts.id,'position',ts.position,'title',ts.title,'summary',ts.description,
        'activityIds',coalesce((
          select jsonb_agg(r.activity_id order by r.position,r.activity_id)
          from public.track_task_section_activity_refs r
          where r.track_id=v_link.track_id and r.task_section_id=ts.id
        ),'[]'::jsonb),
        'activityKeys',coalesce((
          select jsonb_agg(a.item_key order by r.position,a.id)
          from public.track_task_section_activity_refs r
          join public.track_items a on a.id=r.activity_id and a.track_id=r.track_id
          where r.track_id=v_link.track_id and r.task_section_id=ts.id
        ),'[]'::jsonb),
        'activities',coalesce((
          select jsonb_agg(jsonb_build_object(
            'id',a.id,'parentId',a.parent_item_id,'key',a.item_key,'type',a.item_type,
            'title',a.title,'description',a.description,'position',a.position,
            'estimatedMinutes',a.estimated_minutes,'required',a.is_required,
            'completionCriteria',a.completion_criteria,'content',a.content,
            'resources',a.resources,'dependencies',a.dependencies
          ) order by r.position,a.id)
          from public.track_task_section_activity_refs r
          join public.track_items a on a.id=r.activity_id and a.track_id=r.track_id
          where r.track_id=v_link.track_id and r.task_section_id=ts.id
        ),'[]'::jsonb)
      ) order by ts.position,ts.id)
      from public.track_items ts
      where ts.track_id=v_link.track_id and ts.parent_item_id=m.id and ts.item_type='task_section'
    ),'[]'::jsonb),
    'activities',acts.activities,
    'topics',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' in ('topic','subtopic','lesson','concept','reading','video')
    ),'[]'::jsonb),
    'challenges',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' in ('challenge','interview_question','question','quiz')
    ),'[]'::jsonb),
    'tasks',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' not in ('topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')
    ),'[]'::jsonb)
  ) order by m.position,m.id),'[]'::jsonb)
  into v_modules
  from public.track_items m
  cross join lateral (select public.get_track_module_activities_v4(v_link.track_id,m.id,v_link.user_id) activities) acts
  where m.track_id=v_link.track_id and m.parent_item_id is null and m.item_type='module';

  if v_link.show_activity then
    with progress_days as (
      select (p.completed_at at time zone coalesce(nullif(v_profile.timezone,''),'UTC'))::date as day,
        count(*) filter(where i.item_type in ('topic','subtopic','lesson','concept','reading','video'))::integer topics_completed,
        count(*) filter(where i.item_type not in ('topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz'))::integer practice_completed,
        count(*) filter(where i.item_type in ('challenge','interview_question','question','quiz'))::integer interview_completed
      from public.track_item_progress p join public.track_items i on i.id=p.item_id
      where i.track_id=v_link.track_id and p.user_id=v_link.user_id
        and p.status='completed' and p.completed_at is not null
      group by 1
    ), daily_days as (
      select day,topics_completed,practice_completed,interview_completed,study_seconds,xp_earned
      from public.user_activity_daily
      where user_id=v_link.user_id and track_id=v_link.track_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'day',coalesce(p.day,d.day)::text,
      'topicsCompleted',greatest(coalesce(p.topics_completed,0),coalesce(d.topics_completed,0)),
      'practiceCompleted',greatest(coalesce(p.practice_completed,0),coalesce(d.practice_completed,0)),
      'interviewCompleted',greatest(coalesce(p.interview_completed,0),coalesce(d.interview_completed,0)),
      'studySeconds',coalesce(d.study_seconds,0),
      'xpEarned',coalesce(d.xp_earned,0)
    ) order by coalesce(p.day,d.day)),'[]'::jsonb)
    into v_activity
    from progress_days p full outer join daily_days d on d.day=p.day;
  end if;
  select max(p.updated_at) into v_updated
  from public.track_item_progress p join public.track_items i on i.id=p.item_id
  where i.track_id=v_link.track_id and p.user_id=v_link.user_id;

  if v_link.show_global_stats then
    select jsonb_build_object(
      'lifetimeXp',coalesce(us.lifetime_xp,0),
      'currentStreak',coalesce(us.current_streak,0),
      'longestStreak',coalesce(us.longest_streak,0),
      'activeDays',coalesce(us.active_days,0),
      'rankName',rt.name,
      'leaguePoints',coalesce(lm.points,0),
      'leagueName',lt.name
    ) into v_global
    from public.user_stats us
    left join public.rank_tiers rt on rt.id=us.rank_tier_id
    left join public.league_memberships lm on lm.user_id=us.user_id
      and exists(select 1 from public.league_seasons ls where ls.id=lm.season_id and ls.is_active)
    left join public.league_tiers lt on lt.id=lm.league_tier_id
    where us.user_id=v_link.user_id;
    select count(*)::integer into v_achievements_count from public.user_achievements where user_id=v_link.user_id;
  end if;

  if v_link.show_activity then
    select jsonb_build_object('count',count(*)::integer,'totalSeconds',coalesce(sum(duration_seconds),0)::integer)
    into v_sessions from public.focus_sessions
    where user_id=v_link.user_id and track_id=v_link.track_id and status='finished';
  end if;

  return jsonb_build_object(
    'schemaVersion',v_track.schema_version,
    'owner',jsonb_build_object('displayName',coalesce(v_profile.display_name,'Learner'),
      'username',v_profile.username,'avatarUrl',v_profile.avatar_url,
      'timezone',coalesce(nullif(v_profile.timezone,''),'UTC')),
    'track',jsonb_build_object('id',v_track.id,'name',v_track.name,'subtitle',v_track.subtitle,'enrolledAt',v_enrolled),
    'flags',jsonb_build_object('showGlobalStats',v_link.show_global_stats,'showActivity',v_link.show_activity,'showCurrentFocus',v_link.show_current_focus),
    'modules',v_modules,'activity',v_activity,'sessions',v_sessions,
    'global',v_global,'achievementsCount',v_achievements_count,'updatedAt',coalesce(v_updated,v_enrolled,now())
  );
end;
$function$


COMMIT;

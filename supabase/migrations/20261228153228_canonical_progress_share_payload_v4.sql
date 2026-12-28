
create or replace function public.get_track_module_activities_v4(p_track uuid,p_module uuid,p_user uuid)
returns jsonb language sql stable security definer set search_path=''
as $function$
  with recursive descendants as (
    select ti.id,ti.parent_item_id,ti.item_key,ti.item_type,ti.title,ti.description,
      ti.position,ti.estimated_minutes,ti.is_required,ti.completion_criteria,ti.content,ti.resources,ti.dependencies,
      array[ti.position]::integer[] sort_path,
      case when ti.item_type='section' then ti.id else null::uuid end section_id,
      case when ti.item_type='section' then ti.title else null::text end section_title
    from public.track_items ti where ti.track_id=p_track and ti.parent_item_id=p_module
    union all
    select child.id,child.parent_item_id,child.item_key,child.item_type,child.title,child.description,
      child.position,child.estimated_minutes,child.is_required,child.completion_criteria,child.content,child.resources,child.dependencies,
      parent.sort_path||child.position,
      case when parent.item_type='section' then parent.id else parent.section_id end,
      case when parent.item_type='section' then parent.title else parent.section_title end
    from public.track_items child join descendants parent on child.parent_item_id=parent.id
    where child.track_id=p_track
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',d.id,'title',d.title,'parentId',d.parent_item_id,'position',d.position,
    'itemType',d.item_type,'description',d.description,'estimatedMinutes',d.estimated_minutes,
    'required',d.is_required,'completionCriteria',d.completion_criteria,'content',d.content,
    'resources',d.resources,'dependencies',d.dependencies,'sectionId',d.section_id,
    'sectionTitle',d.section_title,'progressPercent',coalesce(p.progress_percent,0),
    'status',coalesce(p.status,'not_started'),
    'state',case
      when d.item_type in ('challenge','interview_question','question') and p.status='completed' then 'practised'
      when d.item_type in ('challenge','interview_question','question') and p.status='in_progress' then 'review'
      else coalesce(p.status,'not_started') end,
    'completedAt',p.completed_at,'updatedAt',p.updated_at,
    'mastery',coalesce(p.evidence->>'mastery',p.evidence->>'legacyMastery','learning'),
    'reviewedAt',case when p.evidence->>'mastery'='review'
      or p.evidence->>'questionState'='review' or p.evidence->>'reviewed'='true'
      then p.updated_at else null end
  ) order by d.sort_path,d.id) filter(where d.item_type<>'section'),'[]'::jsonb)
  from descendants d left join public.track_item_progress p on p.item_id=d.id and p.user_id=p_user;
$function$;
revoke all on function public.get_track_module_activities_v4(uuid,uuid,uuid) from public,anon,authenticated;

create or replace function public.get_track_share(p_code text)
returns jsonb language plpgsql stable security definer set search_path=''
set statement_timeout='3s'
as $function$
declare
  v_link public.track_share_links%rowtype; v_track public.learning_tracks%rowtype;
  v_profile public.profiles%rowtype; v_enrolled timestamptz;
  v_modules jsonb; v_activity jsonb:='[]'::jsonb; v_updated timestamptz;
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
            and a.value->>'itemType' in ('topic','subtopic','lesson','concept')
        ),'[]'::jsonb),
        'activities',coalesce((
          select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
          from jsonb_array_elements(acts.activities) a(value)
          where a.value->>'sectionId'=s.id::text
        ),'[]'::jsonb)
      ) order by s.position,s.id)
      from public.track_items s where s.track_id=v_link.track_id and s.parent_item_id=m.id and s.item_type='section'
    ),'[]'::jsonb),
    'activities',acts.activities,
    'topics',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' in ('topic','subtopic','lesson','concept')
    ),'[]'::jsonb),
    'challenges',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' in ('challenge','interview_question','question')
    ),'[]'::jsonb),
    'tasks',coalesce((
      select jsonb_agg(a.value order by (a.value->>'position')::integer,a.value->>'id')
      from jsonb_array_elements(acts.activities) a(value)
      where a.value->>'itemType' not in ('topic','subtopic','lesson','concept','challenge','interview_question','question')
    ),'[]'::jsonb)
  ) order by m.position,m.id),'[]'::jsonb)
  into v_modules
  from public.track_items m
  cross join lateral (select public.get_track_module_activities_v4(v_link.track_id,m.id,v_link.user_id) activities) acts
  where m.track_id=v_link.track_id and m.parent_item_id is null and m.item_type='module';

  if v_link.show_activity then
    select coalesce(jsonb_agg(jsonb_build_object(
      'day',d.day,'topicsCompleted',d.topics_completed,
      'practiceCompleted',d.practice_completed,'interviewCompleted',d.interview_completed,
      'studySeconds',0,'xpEarned',0
    ) order by d.day),'[]'::jsonb)
    into v_activity
    from (
      select (p.completed_at at time zone coalesce(nullif(v_profile.timezone,''),'UTC'))::date::text as day,
        count(*) filter(where i.item_type in ('topic','subtopic','lesson','concept'))::integer topics_completed,
        count(*) filter(where i.item_type not in ('topic','subtopic','lesson','concept','challenge','interview_question','question'))::integer practice_completed,
        count(*) filter(where i.item_type in ('challenge','interview_question','question'))::integer interview_completed
      from public.track_item_progress p join public.track_items i on i.id=p.item_id
      where i.track_id=v_link.track_id and p.user_id=v_link.user_id
        and p.status='completed' and p.completed_at is not null
      group by 1
    ) d;
  end if;

  select max(p.updated_at) into v_updated
  from public.track_item_progress p join public.track_items i on i.id=p.item_id
  where i.track_id=v_link.track_id and p.user_id=v_link.user_id;

  return jsonb_build_object(
    'schemaVersion',v_track.schema_version,
    'owner',jsonb_build_object('displayName',coalesce(v_profile.display_name,'Learner'),
      'username',v_profile.username,'avatarUrl',v_profile.avatar_url,
      'timezone',coalesce(nullif(v_profile.timezone,''),'UTC')),
    'track',jsonb_build_object('id',v_track.id,'name',v_track.name,'subtitle',v_track.subtitle,'enrolledAt',v_enrolled),
    'flags',jsonb_build_object('showGlobalStats',false,'showActivity',v_link.show_activity,'showCurrentFocus',v_link.show_current_focus),
    'modules',v_modules,'activity',v_activity,'sessions',jsonb_build_object('count',0,'totalSeconds',0),
    'global',null,'achievementsCount',0,'updatedAt',coalesce(v_updated,v_enrolled,now())
  );
end;
$function$;

revoke all on function public.get_track_share_v1(text) from public,anon,authenticated;
revoke all on function public.get_track_share_task_reviews(text) from public,anon,authenticated;
grant execute on function public.get_track_share(text) to anon,authenticated;

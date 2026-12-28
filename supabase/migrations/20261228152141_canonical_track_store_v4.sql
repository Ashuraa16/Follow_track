-- Keep existing V3 curriculum support and allow the frozen Mother Prompt V6 release.
CREATE OR REPLACE FUNCTION public.validate_ai_curriculum_v3(p_curriculum jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  m jsonb; sec jsonb; topic jsonb; resource jsonb; exam jsonb;
  v_ids text[] := array[]::text[];
  v_keys text[] := array[]::text[];
  v_key text;
  v_dep text;
  v_module_keys text[] := array[]::text[];
  v_section_keys text[] := array[]::text[];
  v_topic_keys text[] := array[]::text[];
  v_has_cycle boolean := false;
  v_section_total integer := 0;
  v_topic_total integer := 0;
  v_module_pos integer := 0;
  v_section_pos integer;
  v_topic_pos integer;
begin
  if jsonb_typeof(p_curriculum) is distinct from 'object'
     or p_curriculum->>'format' is distinct from 'follow-track-curriculum'
     or p_curriculum->>'schemaVersion' is distinct from '3'
     or p_curriculum->>'promptVersion' not in ('3.0.0','6.0','7.0')
     or jsonb_typeof(p_curriculum->'track') is distinct from 'object'
     or nullif(pg_catalog.btrim(p_curriculum#>>'{track,name}'),'') is null
     or nullif(pg_catalog.btrim(p_curriculum#>>'{track,goal}'),'') is null
     or nullif(pg_catalog.btrim(p_curriculum#>>'{track,desiredOutcome}'),'') is null
     or jsonb_typeof(p_curriculum#>'{track,subtitle}') is distinct from 'string'
     or jsonb_typeof(p_curriculum#>'{track,description}') is distinct from 'string'
     or jsonb_typeof(p_curriculum#>'{track,domain}') is distinct from 'string'
     or jsonb_typeof(p_curriculum#>'{track,startingLevel}') is distinct from 'string'
     or jsonb_typeof(p_curriculum#>'{track,assumptions}') is distinct from 'array'
     or jsonb_typeof(p_curriculum#>'{track,successCriteria}') is distinct from 'array'
     or coalesce((p_curriculum#>>'{track,estimatedDurationMinutes}')::integer,-1)<0
     or coalesce((p_curriculum#>>'{track,recommendedWeeklyMinutes}')::integer,-1)<0
     or jsonb_typeof(p_curriculum#>'{track,examTargets}') is distinct from 'array'
     or jsonb_typeof(p_curriculum->'globalResources') is distinct from 'array'
     or jsonb_typeof(p_curriculum->'assessmentPlan') is distinct from 'object'
     or not (p_curriculum->'assessmentPlan' ? 'diagnostic')
     or jsonb_typeof(p_curriculum#>'{assessmentPlan,checkpoints}') is distinct from 'array'
     or jsonb_typeof(p_curriculum#>'{assessmentPlan,finalEvidence}') is distinct from 'array'
     or jsonb_typeof(p_curriculum->'generationNotes') is distinct from 'object'
     or jsonb_typeof(p_curriculum#>'{generationNotes,structureRationale}') is distinct from 'string'
     or jsonb_typeof(p_curriculum#>'{generationNotes,coverageChecks}') is distinct from 'array'
     or jsonb_typeof(p_curriculum#>'{generationNotes,limitations}') is distinct from 'array'
     or jsonb_typeof(p_curriculum->'modules') is distinct from 'array'
     or jsonb_array_length(case when jsonb_typeof(p_curriculum->'modules')='array' then p_curriculum->'modules' else '[]'::jsonb end)=0
     or jsonb_array_length(case when jsonb_typeof(p_curriculum->'modules')='array' then p_curriculum->'modules' else '[]'::jsonb end)>40 then
    raise exception using errcode='22023',message='Invalid v3 curriculum root.';
  end if;

  for exam in select value from jsonb_array_elements(p_curriculum#>'{track,examTargets}') loop
    if jsonb_typeof(exam) <> 'object'
       or nullif(pg_catalog.btrim(exam->>'name'),'') is null
       or nullif(pg_catalog.btrim(exam->>'jurisdictionOrBody'),'') is null
       or not (exam ? 'officialUrl')
       or (exam->'officialUrl' is not null and exam->'officialUrl' <> 'null'::jsonb and coalesce(exam->>'officialUrl','') !~* '^https://')
       or (coalesce(exam->>'verification','') not in ('verified','unverified'))
       or exam->>'notes' is null then
      raise exception using errcode='22023',message='Exam targets must have a name and valid official URL or null.';
    end if;
  end loop;
  if jsonb_array_length(p_curriculum->'globalResources')>100 then raise exception using errcode='22023',message='Too many global resources.'; end if;
  for resource in select value from jsonb_array_elements(p_curriculum->'globalResources') loop
    if jsonb_typeof(resource) <> 'object'
       or nullif(pg_catalog.btrim(resource->>'title'),'') is null
       or nullif(pg_catalog.btrim(resource->>'provider'),'') is null
       or coalesce(resource->>'url','') !~* '^https://'
       or coalesce(resource->>'resourceType','') not in ('article','video','course','documentation','book','tool','official_exam','sample_paper','other')
       or coalesce(resource->>'access','') not in ('free','freemium','paid','unknown')
       or coalesce(resource->>'verification','') not in ('verified','unverified')
       or nullif(pg_catalog.btrim(resource->>'whyRelevant'),'') is null then
      raise exception using errcode='22023',message='Global resources must be complete and use HTTPS URLs.';
    end if;
  end loop;

  for m in select value from jsonb_array_elements(p_curriculum->'modules') loop
    if nullif(pg_catalog.btrim(m->>'key'),'') is null
       or m->>'key' !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       or nullif(pg_catalog.btrim(m->>'title'),'') is null
       or jsonb_typeof(m->'summary') is distinct from 'string'
       or coalesce((m->>'position')::integer,-1)<>v_module_pos
       or coalesce((m->>'estimatedMinutes')::integer,-1)<0
       or jsonb_typeof(m->'prerequisiteModuleKeys') is distinct from 'array'
       or jsonb_typeof(m->'sections') is distinct from 'array'
       or jsonb_array_length(case when jsonb_typeof(m->'sections')='array' then m->'sections' else '[]'::jsonb end)=0
       or jsonb_array_length(case when jsonb_typeof(m->'sections')='array' then m->'sections' else '[]'::jsonb end)>60 then
      raise exception using errcode='22023',message='Every module needs a unique key, ordered position and at least one section.';
    end if;
    if coalesce(m->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
      raise exception using errcode='22023',message='Module IDs must be UUIDs.';
    end if;
    v_key:=m->>'key';
    if v_key=any(v_keys) or m->>'id'=any(v_ids) then raise exception using errcode='22023',message='Curriculum IDs and semantic keys must be unique.'; end if;
    v_keys:=array_append(v_keys,v_key);v_ids:=array_append(v_ids,m->>'id');v_module_keys:=array_append(v_module_keys,v_key);
    v_section_pos:=0;
    for sec in select value from jsonb_array_elements(m->'sections') loop
      v_section_total:=v_section_total+1;
      if v_section_total>600 then raise exception using errcode='22023',message='Curriculum has too many sections.'; end if;
      if nullif(pg_catalog.btrim(sec->>'key'),'') is null
         or sec->>'key' !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
         or nullif(pg_catalog.btrim(sec->>'title'),'') is null
         or jsonb_typeof(sec->'summary') is distinct from 'string'
         or coalesce((sec->>'position')::integer,-1)<>v_section_pos
         or coalesce((sec->>'estimatedMinutes')::integer,-1)<0
         or jsonb_typeof(sec->'prerequisiteSectionKeys') is distinct from 'array'
         or jsonb_typeof(sec->'topics') is distinct from 'array'
         or jsonb_array_length(case when jsonb_typeof(sec->'topics')='array' then sec->'topics' else '[]'::jsonb end)=0
         or jsonb_array_length(case when jsonb_typeof(sec->'topics')='array' then sec->'topics' else '[]'::jsonb end)>100 then
        raise exception using errcode='22023',message='Every section needs a unique key, ordered position and at least one topic.';
      end if;
      if coalesce(sec->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
        raise exception using errcode='22023',message='Section IDs must be UUIDs.';
      end if;
      v_key:=sec->>'key';
      if v_key=any(v_keys) or sec->>'id'=any(v_ids) then raise exception using errcode='22023',message='Curriculum IDs and semantic keys must be unique.'; end if;
      v_keys:=array_append(v_keys,v_key);v_ids:=array_append(v_ids,sec->>'id');v_section_keys:=array_append(v_section_keys,v_key);
      v_topic_pos:=0;
      for topic in select value from jsonb_array_elements(sec->'topics') loop
        v_topic_total:=v_topic_total+1;
        if v_topic_total>2000 then raise exception using errcode='22023',message='Curriculum has too many topics.'; end if;
        if nullif(pg_catalog.btrim(topic->>'key'),'') is null
           or topic->>'key' !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
           or nullif(pg_catalog.btrim(topic->>'title'),'') is null
           or jsonb_typeof(topic->'description') is distinct from 'string'
           or coalesce((topic->>'position')::integer,-1)<>v_topic_pos
           or coalesce((topic->>'estimatedMinutes')::integer,-1)<0
           or jsonb_typeof(topic->'dependsOnKeys') is distinct from 'array'
           or jsonb_typeof(topic->'required') is distinct from 'boolean'
           or coalesce(topic->>'type','') not in ('lesson','concept','reading','video','exercise','drill','coding_task','research_task','project','quiz','reflection','simulation','field_practice','review','checkpoint','other')
           or jsonb_typeof(coalesce(topic->'content','{}'::jsonb)) is distinct from 'object'
           or jsonb_typeof(coalesce(topic->'resources','[]'::jsonb)) is distinct from 'array'
           or jsonb_typeof(coalesce(topic->'completionCriteria','[]'::jsonb)) is distinct from 'array'
           or (coalesce((topic->>'required')::boolean,true) and jsonb_array_length(case when jsonb_typeof(topic->'completionCriteria')='array' then topic->'completionCriteria' else '[]'::jsonb end)=0) then
          raise exception using errcode='22023',message='Every topic needs a supported type, ordered position, object content and completion criteria.';
        end if;
        if coalesce(topic->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
          raise exception using errcode='22023',message='Topic IDs must be UUIDs.';
        end if;
        v_key:=topic->>'key';
        if v_key=any(v_keys) or topic->>'id'=any(v_ids) then raise exception using errcode='22023',message='Curriculum IDs and semantic keys must be unique.'; end if;
        v_keys:=array_append(v_keys,v_key);v_ids:=array_append(v_ids,topic->>'id');v_topic_keys:=array_append(v_topic_keys,v_key);
        for resource in select value from jsonb_array_elements(coalesce(topic->'resources','[]'::jsonb)) loop
          if jsonb_typeof(resource) <> 'object'
             or nullif(pg_catalog.btrim(resource->>'title'),'') is null
             or nullif(pg_catalog.btrim(resource->>'provider'),'') is null
             or coalesce(resource->>'url','') !~* '^https://'
             or coalesce(resource->>'resourceType','') not in ('article','video','course','documentation','book','tool','official_exam','sample_paper','other')
             or coalesce(resource->>'access','') not in ('free','freemium','paid','unknown')
             or coalesce(resource->>'verification','') not in ('verified','unverified')
             or nullif(pg_catalog.btrim(resource->>'whyRelevant'),'') is null then
            raise exception using errcode='22023',message='Topic resources must be complete and use HTTPS URLs.';
          end if;
        end loop;
        v_topic_pos:=v_topic_pos+1;
      end loop;
      v_section_pos:=v_section_pos+1;
    end loop;
    v_module_pos:=v_module_pos+1;
  end loop;

  -- Resolve prerequisites at their intended hierarchy level.
  for m in select value from jsonb_array_elements(p_curriculum->'modules') loop
    if jsonb_typeof(coalesce(m->'prerequisiteModuleKeys','[]'::jsonb)) is distinct from 'array' then
      raise exception using errcode='22023',message='Module prerequisites must be an array.';
    end if;
    for v_dep in select jsonb_array_elements_text(coalesce(m->'prerequisiteModuleKeys','[]'::jsonb)) loop
      if v_dep is null or not (v_dep=any(v_module_keys)) then raise exception using errcode='22023',message='A module prerequisite does not exist.'; end if;
    end loop;
    for sec in select value from jsonb_array_elements(m->'sections') loop
      if jsonb_typeof(coalesce(sec->'prerequisiteSectionKeys','[]'::jsonb)) is distinct from 'array' then
        raise exception using errcode='22023',message='Section prerequisites must be an array.';
      end if;
      for v_dep in select jsonb_array_elements_text(coalesce(sec->'prerequisiteSectionKeys','[]'::jsonb)) loop
        if v_dep is null or not (v_dep=any(v_section_keys)) then raise exception using errcode='22023',message='A section prerequisite does not exist.'; end if;
      end loop;
      for topic in select value from jsonb_array_elements(sec->'topics') loop
        if jsonb_typeof(coalesce(topic->'dependsOnKeys','[]'::jsonb)) is distinct from 'array' then
          raise exception using errcode='22023',message='Topic dependencies must be an array.';
        end if;
        for v_dep in select jsonb_array_elements_text(coalesce(topic->'dependsOnKeys','[]'::jsonb)) loop
          if v_dep is null or not (v_dep=any(v_keys)) then raise exception using errcode='22023',message='A topic dependency does not exist.'; end if;
        end loop;
      end loop;
    end loop;
  end loop;

  with recursive edges(src,dst) as (
    select module_json->>'key',dependency_key.value
    from jsonb_array_elements(p_curriculum->'modules') as module_rows(module_json)
    cross join lateral jsonb_array_elements_text(coalesce(module_json->'prerequisiteModuleKeys','[]'::jsonb)) as dependency_key(value)
    union all
    select section_json->>'key',dependency_key.value
    from jsonb_array_elements(p_curriculum->'modules') as module_rows(module_json)
    cross join lateral jsonb_array_elements(module_json->'sections') as section_rows(section_json)
    cross join lateral jsonb_array_elements_text(coalesce(section_json->'prerequisiteSectionKeys','[]'::jsonb)) as dependency_key(value)
    union all
    select topic_json->>'key',dependency_key.value
    from jsonb_array_elements(p_curriculum->'modules') as module_rows(module_json)
    cross join lateral jsonb_array_elements(module_json->'sections') as section_rows(section_json)
    cross join lateral jsonb_array_elements(section_json->'topics') as topic_rows(topic_json)
    cross join lateral jsonb_array_elements_text(coalesce(topic_json->'dependsOnKeys','[]'::jsonb)) as dependency_key(value)
    union all
    select section_json->>'key',module_json->>'key'
    from jsonb_array_elements(p_curriculum->'modules') as module_rows(module_json)
    cross join lateral jsonb_array_elements(module_json->'sections') as section_rows(section_json)
    union all
    select topic_json->>'key',section_json->>'key'
    from jsonb_array_elements(p_curriculum->'modules') as module_rows(module_json)
    cross join lateral jsonb_array_elements(module_json->'sections') as section_rows(section_json)
    cross join lateral jsonb_array_elements(section_json->'topics') as topic_rows(topic_json)
  ), walk(start_key,node_key,path,cycle) as (
    select src,dst,array[src,dst],src=dst from edges
    union all
    select w.start_key,e.dst,w.path||e.dst,e.dst=any(w.path)
    from walk w join edges e on e.src=w.node_key
    where not w.cycle and cardinality(w.path)<3000
  )
  select exists(select 1 from walk where cycle) into v_has_cycle;
  if v_has_cycle then raise exception using errcode='22023',message='Curriculum dependencies contain a cycle.'; end if;
end;
$function$;


-- Canonical curriculum cutover: track_items is the only track-content store.
insert into public.track_items (
  id, track_id, parent_item_id, item_key, item_type, title, description,
  position, estimated_minutes, is_required, completion_criteria, content,
  resources, dependencies, created_at, updated_at
)
select m.id,m.track_id,null,'legacy-module-'||m.id::text,'module',m.title,coalesce(m.summary,''),
  greatest(0,m.position),0,true,'[]'::jsonb,'{}'::jsonb,'[]'::jsonb,'[]'::jsonb,m.created_at,m.updated_at
from public.track_modules m
where not exists(select 1 from public.track_items i where i.id=m.id)
on conflict(id) do nothing;

insert into public.track_items (
  id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,
  is_required,completion_criteria,content,resources,dependencies,created_at,updated_at
)
select t.id,t.track_id,t.module_id,'legacy-topic-'||t.id::text,'topic',t.title,'',
  greatest(0,t.position*3),0,true,'[]'::jsonb,'{}'::jsonb,
  coalesce((select jsonb_agg(jsonb_build_object('type',r.resource_type,'title',r.title,'url',r.url,'content',r.content) order by r.position,r.id)
    from public.topic_resources r where r.track_id=t.track_id and r.topic_id=t.id),'[]'::jsonb),
  '[]'::jsonb,t.created_at,t.updated_at
from public.track_topics t
where t.parent_topic_id is null
  and not exists(select 1 from public.track_items i where i.id=t.id)
on conflict(id) do nothing;

insert into public.track_items (
  id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,
  is_required,completion_criteria,content,resources,dependencies,created_at,updated_at
)
select t.id,t.track_id,t.parent_topic_id,'legacy-subtopic-'||t.id::text,'subtopic',t.title,'',
  greatest(0,t.position*3),0,true,'[]'::jsonb,'{}'::jsonb,
  coalesce((select jsonb_agg(jsonb_build_object('type',r.resource_type,'title',r.title,'url',r.url,'content',r.content) order by r.position,r.id)
    from public.topic_resources r where r.track_id=t.track_id and r.topic_id=t.id),'[]'::jsonb),
  '[]'::jsonb,t.created_at,t.updated_at
from public.track_topics t
where t.parent_topic_id is not null
  and not exists(select 1 from public.track_items i where i.id=t.id)
on conflict(id) do nothing;

insert into public.track_items (
  id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,
  is_required,completion_criteria,content,resources,dependencies,created_at,updated_at
)
select q.id,q.track_id,q.module_id,'legacy-challenge-'||q.id::text,'challenge',
  left(q.body,180),q.body,greatest(0,q.position*3+1),0,true,'[]'::jsonb,
  jsonb_build_object('prompt',q.body,'legacyType','interview_question'),
  '[]'::jsonb,'[]'::jsonb,now(),now()
from public.interview_questions q
where not exists(select 1 from public.track_items i where i.id=q.id)
on conflict(id) do nothing;

insert into public.track_items (
  id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,
  is_required,completion_criteria,content,resources,dependencies,created_at,updated_at
)
select t.id,t.track_id,t.module_id,'legacy-practical-'||t.id::text,'practical_task',
  left(t.body,180),t.body,greatest(0,t.position*3+2),0,true,'[]'::jsonb,
  jsonb_build_object('instructions',t.body,'legacyType','practice_task'),
  '[]'::jsonb,'[]'::jsonb,now(),now()
from public.practice_tasks t
where not exists(select 1 from public.track_items i where i.id=t.id)
on conflict(id) do nothing;

insert into public.track_item_progress(
  user_id,item_id,status,progress_percent,notes,evidence,started_at,completed_at,revision,updated_at
)
select p.user_id,p.topic_id,
  case when p.completed_at is not null then 'completed'
       when coalesce(p.mastery,'learning')<>'learning' then 'in_progress' else 'not_started' end,
  case when p.completed_at is not null then 100
       when coalesce(p.mastery,'learning')<>'learning' then 25 else 0 end,
  '',jsonb_build_object('legacySource','topic_progress','mastery',coalesce(p.mastery,'learning')),
  p.updated_at,p.completed_at,1,coalesce(p.updated_at,now())
from public.topic_progress p
join public.track_items i on i.id=p.topic_id and i.track_id=p.track_id
on conflict(user_id,item_id) do nothing;

insert into public.track_item_progress(
  user_id,item_id,status,progress_percent,notes,evidence,started_at,completed_at,revision,updated_at
)
select p.user_id,p.question_id,
  case when p.state='practised' then 'completed' when p.state='review' then 'in_progress' else 'not_started' end,
  case when p.state='practised' then 100 when p.state='review' then 25 else 0 end,
  '',jsonb_build_object('legacySource','interview_question_progress','questionState',p.state),
  p.updated_at,case when p.state='practised' then p.updated_at else null end,1,coalesce(p.updated_at,now())
from public.interview_question_progress p
join public.track_items i on i.id=p.question_id and i.track_id=p.track_id
on conflict(user_id,item_id) do nothing;

insert into public.track_item_progress(
  user_id,item_id,status,progress_percent,notes,evidence,started_at,completed_at,revision,updated_at
)
select p.user_id,p.task_id,
  case when p.completed_at is not null then 'completed' when p.reviewed_at is not null then 'in_progress' else 'not_started' end,
  case when p.completed_at is not null then 100 when p.reviewed_at is not null then 25 else 0 end,
  '',jsonb_build_object('legacySource','practice_task_progress','reviewed',p.reviewed_at is not null),
  p.updated_at,coalesce(p.completed_at,p.reviewed_at),1,coalesce(p.updated_at,now())
from public.practice_task_progress p
join public.track_items i on i.id=p.task_id and i.track_id=p.track_id
on conflict(user_id,item_id) do nothing;

create index if not exists track_items_track_parent_position_idx
  on public.track_items(track_id,parent_item_id,position);

update public.learning_tracks lt
set schema_version=4,updated_at=now()
where lt.schema_version<4
  and exists(select 1 from public.track_items ti where ti.track_id=lt.id and ti.item_type='module');

create or replace function public.set_track_item_progress(
  p_track uuid,p_item uuid,p_status text,p_progress_percent integer default null,
  p_notes text default null,p_evidence jsonb default null
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_item_type text; v_previous_status text;
  v_row public.track_item_progress%rowtype; v_module_id uuid;
  v_required integer:=0; v_done integer:=0; v_item_xp integer:=0;
  v_xp_awarded integer:=0; v_module_completed boolean:=false;
  v_timezone text:='UTC'; v_today date;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  if p_status not in ('not_started','in_progress','completed','skipped','blocked') then
    raise exception using errcode='22023',message='Invalid activity progress status.';
  end if;
  select item_type into v_item_type from public.track_items where id=p_item and track_id=p_track;
  if not found or v_item_type in ('module','section') then
    raise exception using errcode='P0002',message='Learning activity not found.';
  end if;
  select status into v_previous_status from public.track_item_progress where user_id=v_user and item_id=p_item;

  insert into public.track_item_progress(user_id,item_id,status,progress_percent,notes,evidence,started_at,completed_at,revision,updated_at)
  values(v_user,p_item,p_status,
    case when p_status='completed' then 100 when p_status='not_started' then 0
         else greatest(0,least(99,coalesce(p_progress_percent,25))) end,
    coalesce(p_notes,''),coalesce(p_evidence,'{}'::jsonb),
    case when p_status='not_started' then null else now() end,
    case when p_status='completed' then now() else null end,1,now())
  on conflict(user_id,item_id) do update set
    status=excluded.status,progress_percent=excluded.progress_percent,
    notes=case when p_notes is null then public.track_item_progress.notes else p_notes end,
    evidence=case when p_evidence is null then public.track_item_progress.evidence else public.track_item_progress.evidence||p_evidence end,
    started_at=case when excluded.status='not_started' then null else coalesce(public.track_item_progress.started_at,now()) end,
    completed_at=case when excluded.status='completed' then coalesce(public.track_item_progress.completed_at,now()) else null end,
    revision=public.track_item_progress.revision+1,updated_at=now()
  returning * into v_row;

  if p_status='completed' and coalesce(v_previous_status,'not_started')<>'completed' then
    v_item_xp:=case
      when v_item_type in ('topic','subtopic','lesson','concept','checkpoint') then 10
      when v_item_type in ('exercise','drill','coding_task') then 15
      when v_item_type in ('project','simulation','research_task','practical_task') then 20
      when v_item_type in ('challenge','interview_question','question') then 5
      when v_item_type='reflection' then 5 else 10 end;
    v_xp_awarded:=public.award_xp('track-item-xp:'||p_item::text,'track_item_completed',v_item_xp,p_item,p_track);
    insert into public.learning_events(user_id,track_id,event_type,source_id,event_key,metadata)
    values(v_user,p_track,'track_item_completed',p_item,'track-item-event:'||p_item::text,
      jsonb_build_object('itemType',v_item_type,'xp',v_item_xp))
    on conflict(user_id,event_key) do nothing;

    select coalesce(pr.timezone,'UTC') into v_timezone from public.profiles pr where pr.id=v_user;
    begin v_today:=(now() at time zone coalesce(nullif(v_timezone,''),'UTC'))::date;
    exception when others then v_today:=(now() at time zone 'UTC')::date; end;
    insert into public.user_activity_daily(user_id,track_id,day,topics_completed,practice_completed,interview_completed)
    values(v_user,p_track,v_today,
      case when v_item_type in ('topic','subtopic','lesson','concept') then 1 else 0 end,
      case when v_item_type not in ('topic','subtopic','lesson','concept','challenge','interview_question','question') then 1 else 0 end,
      case when v_item_type in ('challenge','interview_question','question') then 1 else 0 end)
    on conflict(user_id,track_id,day) do update set
      topics_completed=public.user_activity_daily.topics_completed+excluded.topics_completed,
      practice_completed=public.user_activity_daily.practice_completed+excluded.practice_completed,
      interview_completed=public.user_activity_daily.interview_completed+excluded.interview_completed;

    with recursive ancestors as (
      select id,parent_item_id,item_type from public.track_items where id=p_item and track_id=p_track
      union all
      select parent.id,parent.parent_item_id,parent.item_type
      from public.track_items parent join ancestors child on parent.id=child.parent_item_id
      where parent.track_id=p_track
    )
    select id into v_module_id from ancestors where item_type='module' limit 1;

    if v_module_id is not null then
      with recursive descendants as (
        select id,parent_item_id,item_type,is_required from public.track_items where id=v_module_id and track_id=p_track
        union all
        select child.id,child.parent_item_id,child.item_type,child.is_required
        from public.track_items child join descendants parent on child.parent_item_id=parent.id
        where child.track_id=p_track
      )
      select count(*) filter(where d.item_type not in ('module','section') and d.is_required),
        count(*) filter(where d.item_type not in ('module','section') and d.is_required and pr.status='completed')
      into v_required,v_done
      from descendants d left join public.track_item_progress pr on pr.item_id=d.id and pr.user_id=v_user;

      if v_required>0 and v_done>=v_required then
        v_module_completed:=true;
        perform public.award_xp('track-module-xp:'||v_module_id::text,'module_completed',50,v_module_id,p_track);
        insert into public.learning_events(user_id,track_id,event_type,source_id,event_key,metadata)
        values(v_user,p_track,'module_completed',v_module_id,'track-module-event:'||v_module_id::text,
          jsonb_build_object('moduleId',v_module_id))
        on conflict(user_id,event_key) do nothing;
      end if;
    end if;
  end if;

  update public.track_progress set expected_revision=expected_revision+1,updated_at=now()
  where user_id=v_user and track_id=p_track;

  return jsonb_build_object('id',v_row.id,'user_id',v_row.user_id,'item_id',v_row.item_id,
    'status',v_row.status,'progress_percent',v_row.progress_percent,'notes',v_row.notes,
    'evidence',v_row.evidence,'started_at',v_row.started_at,'completed_at',v_row.completed_at,
    'revision',v_row.revision,'updated_at',v_row.updated_at,'xp_awarded',v_xp_awarded,
    'module_completed',v_module_completed);
end;
$function$;

revoke all on function public.set_track_item_progress(uuid,uuid,text,integer,text,jsonb) from public,anon;
grant execute on function public.set_track_item_progress(uuid,uuid,text,integer,text,jsonb) to authenticated;

create or replace function public.export_track(p_track uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_track public.learning_tracks%rowtype; v_modules jsonb; v_rewards jsonb;
begin
  if not public.is_track_member(p_track) then raise exception using errcode='42501',message='Track access denied.'; end if;
  select * into v_track from public.learning_tracks where id=p_track and archived_at is null;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_track.schema_version<4 then raise exception using errcode='55000',message='Track content has not been migrated to the canonical store.'; end if;

  select coalesce(jsonb_agg(module_json order by module_position),'[]'::jsonb) into v_modules
  from (
    select m.position as module_position,
      jsonb_build_object('id',m.id::text,'number',m.position+1,'title',m.title,'summary',m.description,
        'topics',coalesce(a.topics,'[]'::jsonb),'questions',coalesce(a.questions,'[]'::jsonb),
        'tasks',coalesce(a.tasks,'[]'::jsonb),'activities',coalesce(a.activities,'[]'::jsonb)) as module_json
    from public.track_items m
    left join lateral (
      with recursive descendants as (
        select ti.id,ti.parent_item_id,ti.item_key,ti.item_type,ti.title,ti.description,ti.position,
          ti.estimated_minutes,ti.is_required,ti.completion_criteria,ti.content,ti.resources,ti.dependencies,
          array[ti.position]::integer[] as sort_path,
          case when ti.item_type='section' then ti.id else null::uuid end as section_id,
          case when ti.item_type='section' then ti.title else null::text end as section_title
        from public.track_items ti where ti.track_id=p_track and ti.parent_item_id=m.id
        union all
        select child.id,child.parent_item_id,child.item_key,child.item_type,child.title,child.description,child.position,
          child.estimated_minutes,child.is_required,child.completion_criteria,child.content,child.resources,child.dependencies,
          parent.sort_path||child.position,
          case when parent.item_type='section' then parent.id else parent.section_id end,
          case when parent.item_type='section' then parent.title else parent.section_title end
        from public.track_items child join descendants parent on child.parent_item_id=parent.id
        where child.track_id=p_track
      )
      select
        coalesce(jsonb_agg(jsonb_build_object('id',id::text,'parentId',parent_item_id::text,'key',item_key,'type',item_type,
          'title',title,'description',description,'position',position,'estimatedMinutes',estimated_minutes,'required',is_required,
          'completionCriteria',completion_criteria,'content',content,'resources',resources,'dependencies',dependencies,
          'sectionId',section_id::text,'sectionTitle',section_title) order by sort_path,id)
          filter(where item_type<>'section'),'[]'::jsonb) as activities,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type in ('topic','subtopic','lesson','concept')),'[]'::jsonb) as topics,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type in ('challenge','interview_question','question')),'[]'::jsonb) as questions,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question')),'[]'::jsonb) as tasks
      from descendants
    ) a on true
    where m.track_id=p_track and m.parent_item_id is null and m.item_type='module'
  ) modules;

  select coalesce(jsonb_agg(jsonb_build_object('id',r.id::text,'type',r.kind,'title',r.title,
    'description',r.description,'icon',r.icon,'triggerType',r.trigger_type,
    'triggerIndex',(select m.position from public.track_items m where m.id=r.trigger_id and m.track_id=p_track and m.item_type='module'),
    'reason',r.reason,'costLabel',r.cost_label)
    order by r.title,r.id),'[]'::jsonb)
  into v_rewards from public.rewards r where r.track_id=p_track and r.source='custom';

  return jsonb_build_object('format','learning-quest-content','schemaVersion',4,
    'track',jsonb_build_object('ownerName',v_track.owner_display_name,'name',v_track.name,
      'subtitle',v_track.subtitle,'description',v_track.description),
    'modules',v_modules,'coding','[]'::jsonb,'machine','[]'::jsonb,'rewards',v_rewards);
end;
$function$;

create or replace function public.create_my_ai_track_v4(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_track_id uuid;
begin
  v_track_id:=public.create_my_ai_track_v3(p_curriculum);
  update public.learning_tracks set schema_version=4,updated_at=now()
  where id=v_track_id and owner_id=auth.uid();
  return v_track_id;
end;
$function$;

create or replace function public.create_ai_track_v4(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_track_id uuid;
begin
  v_track_id:=public.create_ai_track_v3(p_curriculum);
  update public.learning_tracks set schema_version=4,updated_at=now()
  where id=v_track_id and owner_id=auth.uid();
  return v_track_id;
end;
$function$;

create or replace function public.save_ai_track_v4(p_track_id uuid,p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_result uuid;
begin
  v_result:=public.save_ai_track_v3(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=4,updated_at=now()
  where id=p_track_id and (owner_id=auth.uid() or public.is_super_admin());
  return v_result;
end;
$function$;

create or replace function public.admin_get_ai_track_v3(p_track uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_track public.learning_tracks%rowtype; v_modules jsonb;
begin
  perform public.assert_super_admin();
  select * into v_track from public.learning_tracks where id=p_track;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_track.schema_version not in (3,4) then raise exception using errcode='22023',message='This is not a V3 AI curriculum.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'key',m.item_key,'title',m.title,'summary',m.description,'position',m.position,
    'estimatedMinutes',m.estimated_minutes,'prerequisiteModuleKeys',coalesce(m.dependencies,'[]'::jsonb),
    'sections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',s.id,'key',s.item_key,'title',s.title,'summary',s.description,'position',s.position,
        'estimatedMinutes',s.estimated_minutes,'prerequisiteSectionKeys',coalesce(s.dependencies,'[]'::jsonb),
        'topics',coalesce((
          select jsonb_agg(jsonb_build_object('id',t.id,'key',t.item_key,'type',t.item_type,'title',t.title,
            'description',t.description,'position',t.position,'estimatedMinutes',t.estimated_minutes,
            'required',t.is_required,'completionCriteria',t.completion_criteria,'content',t.content,
            'resources',t.resources,'dependsOnKeys',t.dependencies)
            order by t.position,t.created_at,t.id)
          from public.track_items t where t.track_id=p_track and t.parent_item_id=s.id
        ),'[]'::jsonb)
      ) order by s.position,s.created_at,s.id)
      from public.track_items s where s.track_id=p_track and s.parent_item_id=m.id and s.item_type='section'
    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)
  into v_modules from public.track_items m
  where m.track_id=p_track and m.parent_item_id is null and m.item_type='module';

  return (coalesce(v_track.curriculum_metadata,'{}'::jsonb)
    || jsonb_build_object('track',coalesce(v_track.curriculum_metadata->'track','{}'::jsonb)
      || jsonb_build_object('name',v_track.name,'subtitle',v_track.subtitle,'description',v_track.description)))
    || jsonb_build_object('format','follow-track-curriculum','schemaVersion',3,'promptVersion','7.0','modules',v_modules);
end;
$function$;

revoke all on function public.admin_get_ai_track_v3(uuid) from public,anon,authenticated;

create or replace function public.resubmit_ai_track_v3(p_track_id uuid,p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_owner uuid; v_status text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select owner_id,approval_status into v_owner,v_status from public.learning_tracks
  where id=p_track_id and schema_version in (3,4) for update;
  if not found then raise exception using errcode='P0002',message='Submission not found.'; end if;
  if v_owner is distinct from v_user then raise exception using errcode='42501',message='Track access denied.'; end if;
  if v_status<>'rejected' then raise exception using errcode='55000',message='Only a rejected submission can be resubmitted.'; end if;
  perform public.save_ai_track_v3(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=4,approval_status='pending',submitted_at=now(),
    reviewed_at=null,reviewed_by=null,review_note=null,updated_at=now() where id=p_track_id;
  return p_track_id;
end;
$function$;

revoke all on function public.create_my_ai_track_v4(jsonb) from public,anon;
revoke all on function public.create_ai_track_v4(jsonb) from public,anon;
revoke all on function public.save_ai_track_v4(uuid,jsonb) from public,anon;
grant execute on function public.create_my_ai_track_v4(jsonb) to authenticated;
grant execute on function public.create_ai_track_v4(jsonb) to authenticated;
grant execute on function public.save_ai_track_v4(uuid,jsonb) to authenticated;

comment on table public.track_items is
'Canonical source of truth for every learning track: modules, sections, topics, challenges, practical tasks, projects and other ordered activities.';
comment on table public.track_item_progress is
'Canonical per-user progress for every item in public.track_items.';

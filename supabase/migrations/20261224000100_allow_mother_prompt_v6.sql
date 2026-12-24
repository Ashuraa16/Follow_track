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
     or p_curriculum->>'promptVersion' not in ('3.0.0','6.0')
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

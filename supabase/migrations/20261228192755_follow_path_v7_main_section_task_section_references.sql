-- Follow Path V7 canonical Main Section and reference-only Task Sections.
-- Reproducible source for the V7 production migration applied on 2026-12-29.

create table if not exists public.track_task_section_activity_refs (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null,
  task_section_id uuid not null,
  activity_id uuid not null,
  position integer not null default 0 check (position >= 0),
  created_at timestamptz not null default now(),
  constraint track_task_section_activity_refs_no_self_reference check (task_section_id <> activity_id),
  constraint track_task_section_activity_refs_section_activity_unique unique (task_section_id, activity_id),
  constraint track_task_section_activity_refs_section_position_unique unique (task_section_id, position),
  constraint track_task_section_activity_refs_section_track_fkey
    foreign key (task_section_id, track_id) references public.track_items (id, track_id) on delete cascade,
  constraint track_task_section_activity_refs_activity_track_fkey
    foreign key (activity_id, track_id) references public.track_items (id, track_id) on delete cascade
);
comment on table public.track_task_section_activity_refs is
  'V7 relation table: Task Sections reference canonical activity rows; activity content and learner progress are stored once.';
create index if not exists track_task_section_activity_refs_activity_idx
  on public.track_task_section_activity_refs (activity_id, track_id);

CREATE OR REPLACE FUNCTION public.create_my_ai_track_v7(p_curriculum jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_track_id uuid; v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  perform public.validate_ai_curriculum_v7(p_curriculum);
  v_track_id:=public.create_my_ai_track_v3(p_curriculum);
  perform public.persist_ai_task_sections_v7(v_track_id,p_curriculum);
  update public.learning_tracks set schema_version=7,
    curriculum_metadata=coalesce(curriculum_metadata,'{}'::jsonb)||jsonb_build_object('curriculumSchemaVersion',7,'promptVersion','7.0'),
    updated_at=now() where id=v_track_id and owner_id=v_user;
  return v_track_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.export_track_v7(p_track uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_pack jsonb; v_module jsonb; v_main jsonb; v_tasks jsonb;
  v_module_id uuid; v_index integer; v_length integer;
begin
  v_pack:=public.export_track_v4(p_track);
  v_length:=jsonb_array_length(coalesce(v_pack->'modules','[]'::jsonb));
  if v_length>0 then
    for v_index in 0..v_length-1 loop
      v_module:=v_pack->'modules'->v_index;
      v_module_id:=(v_module->>'id')::uuid;
      select jsonb_build_object('id',ms.id,'key',ms.item_key,'title',ms.title,'summary',ms.description,
        'position',ms.position,'estimatedMinutes',ms.estimated_minutes,'activities',coalesce(v_module->'activities','[]'::jsonb))
      into v_main from public.track_items ms
      where ms.track_id=p_track and ms.parent_item_id=v_module_id and ms.item_type='main_section'
      order by ms.position limit 1;
      if v_main is null then
        select jsonb_build_object('id',s.id,'key',s.item_key,'title','Main Section','summary',s.description,
          'position',s.position,'estimatedMinutes',s.estimated_minutes,'activities',coalesce(v_module->'activities','[]'::jsonb))
        into v_main from public.track_items s
        where s.track_id=p_track and s.parent_item_id=v_module_id and s.item_type='section'
        order by s.position limit 1;
      end if;
      select coalesce(jsonb_agg(jsonb_build_object(
        'id',ts.id,'key',ts.item_key,'title',ts.title,'summary',ts.description,
        'position',ts.position,'estimatedMinutes',ts.estimated_minutes,
        'activityIds',coalesce(refs.activity_ids,'[]'::jsonb),
        'activityKeys',coalesce(refs.activity_keys,'[]'::jsonb),
        'activities',coalesce(refs.activities,'[]'::jsonb)
      ) order by ts.position,ts.id),'[]'::jsonb)
      into v_tasks from public.track_items ts
      left join lateral (
        select jsonb_agg(a.id order by r.position,a.id) activity_ids,
          jsonb_agg(a.item_key order by r.position,a.id) activity_keys,
          jsonb_agg(jsonb_build_object('id',a.id,'parentId',a.parent_item_id,'key',a.item_key,
            'type',a.item_type,'title',a.title,'description',a.description,'position',a.position,
            'estimatedMinutes',a.estimated_minutes,'required',a.is_required,
            'completionCriteria',a.completion_criteria,'content',a.content,'resources',a.resources,
            'dependencies',a.dependencies) order by r.position,a.id) activities
        from public.track_task_section_activity_refs r
        join public.track_items a on a.id=r.activity_id and a.track_id=r.track_id
        where r.task_section_id=ts.id and r.track_id=p_track
      ) refs on true
      where ts.track_id=p_track and ts.parent_item_id=v_module_id and ts.item_type='task_section';
      v_module:=v_module||jsonb_build_object('mainSection',coalesce(v_main,'{}'::jsonb),'taskSections',coalesce(v_tasks,'[]'::jsonb));
      v_pack:=jsonb_set(v_pack,ARRAY['modules',v_index::text],v_module,true);
    end loop;
  end if;
  v_pack:=jsonb_set(v_pack,'{schemaVersion}','7'::jsonb,true);
  return v_pack;
end;
$function$


CREATE OR REPLACE FUNCTION public.persist_ai_task_sections_v7(p_track_id uuid, p_curriculum jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_module jsonb; v_task jsonb; v_key text;
  v_module_id uuid; v_main_id uuid; v_task_id uuid; v_activity_id uuid; v_position integer;
begin
  update public.track_items set item_type='main_section',updated_at=now()
   where track_id=p_track_id and item_type='section';
  delete from public.track_items where track_id=p_track_id and item_type='task_section';

  for v_module in select value from jsonb_array_elements(p_curriculum->'modules') loop
    select id into v_module_id from public.track_items
     where track_id=p_track_id and item_key=v_module->>'key' and item_type='module' limit 1;
    select id into v_main_id from public.track_items
     where track_id=p_track_id and parent_item_id=v_module_id and item_type='main_section' limit 1;
    if v_module_id is null or v_main_id is null then
      raise exception using errcode='23503',message='Module Main Section could not be resolved.';
    end if;

    for v_task in select value from jsonb_array_elements(coalesce(v_module->'taskSections','[]'::jsonb)) loop
      v_task_id:=(v_task->>'id')::uuid;
      insert into public.track_items(
        id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,
        is_required,completion_criteria,content,resources,dependencies
      ) values(
        v_task_id,p_track_id,v_module_id,v_task->>'key','task_section',
        left(v_task->>'title',200),coalesce(v_task->>'summary',''),
        (v_task->>'position')::integer,(v_task->>'estimatedMinutes')::integer,
        false,'[]'::jsonb,jsonb_build_object('kind','task_section','activityKeys',v_task->'activityKeys'),
        '[]'::jsonb,'[]'::jsonb
      );
      v_position:=0;
      for v_key in select jsonb_array_elements_text(v_task->'activityKeys') loop
        select id into v_activity_id from public.track_items
         where track_id=p_track_id and parent_item_id=v_main_id and item_key=v_key
           and item_type not in ('module','section','main_section','task_section') limit 1;
        if v_activity_id is null then
          raise exception using errcode='23503',message='Task Section activity key could not be resolved: '||v_key;
        end if;
        insert into public.track_task_section_activity_refs(track_id,task_section_id,activity_id,position)
        values(p_track_id,v_task_id,v_activity_id,v_position);
        v_position:=v_position+1;
      end loop;
    end loop;
  end loop;
end;
$function$


CREATE OR REPLACE FUNCTION public.save_ai_track_v7(p_track_id uuid, p_curriculum jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_owner uuid;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501',message='An active signed-in account is required.';
  end if;
  perform public.validate_ai_curriculum_v7(p_curriculum);
  select owner_id into v_owner from public.learning_tracks where id=p_track_id for update;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_owner is distinct from v_user then perform public.assert_super_admin(); end if;
  perform public.save_ai_track_v3(p_track_id,p_curriculum);
  perform public.persist_ai_task_sections_v7(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=7,
    curriculum_metadata=coalesce(curriculum_metadata,'{}'::jsonb)||jsonb_build_object('curriculumSchemaVersion',7,'promptVersion','7.0'),
    updated_at=now() where id=p_track_id;
  return p_track_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.validate_ai_curriculum_v7(p_curriculum jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  m jsonb; s jsonb; ts jsonb; topic jsonb;
  v_keys text[]:=array[]::text[]; v_ids text[]:=array[]::text[];
  v_activity_keys text[]; v_key text; v_id text; v_ref text; v_task_pos integer;
begin
  perform public.validate_ai_curriculum_v3(p_curriculum);
  if p_curriculum->>'promptVersion' is distinct from '7.0' then
    raise exception using errcode='22023',message='V7 curriculum requires promptVersion 7.0.';
  end if;
  for m in select value from jsonb_array_elements(p_curriculum->'modules') loop
    if (m->>'id')=any(v_ids) or (m->>'key')=any(v_keys) then
      raise exception using errcode='22023',message='Curriculum IDs and keys must be globally unique.';
    end if;
    v_ids:=array_append(v_ids,lower(m->>'id')); v_keys:=array_append(v_keys,m->>'key');

    if jsonb_typeof(m->'sections') is distinct from 'array' or jsonb_array_length(m->'sections')<>1 then
      raise exception using errcode='22023',message='Each module must contain exactly one canonical Main Section.';
    end if;
    s:=m->'sections'->0;
    if lower(btrim(coalesce(s->>'title',''))) <> 'main section' then
      raise exception using errcode='22023',message='The single canonical section in each module must be titled Main Section.';
    end if;
    if (s->>'id')=any(v_ids) or (s->>'key')=any(v_keys) then
      raise exception using errcode='22023',message='Curriculum IDs and keys must be globally unique.';
    end if;
    v_ids:=array_append(v_ids,lower(s->>'id')); v_keys:=array_append(v_keys,s->>'key');

    v_activity_keys:=array[]::text[];
    for topic in select value from jsonb_array_elements(s->'topics') loop
      if (topic->>'id')=any(v_ids) or (topic->>'key')=any(v_keys) then
        raise exception using errcode='22023',message='Curriculum IDs and keys must be globally unique.';
      end if;
      v_ids:=array_append(v_ids,lower(topic->>'id'));
      v_keys:=array_append(v_keys,topic->>'key');
      v_activity_keys:=array_append(v_activity_keys,topic->>'key');
    end loop;

    if jsonb_typeof(m->'taskSections') is distinct from 'array' then
      raise exception using errcode='22023',message='Every module must include taskSections (an array, possibly empty).';
    end if;
    v_task_pos:=0;
    for ts in select value from jsonb_array_elements(m->'taskSections') loop
      if jsonb_typeof(ts) is distinct from 'object'
         or coalesce(ts->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
         or nullif(btrim(ts->>'key'),'') is null
         or ts->>'key' !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
         or nullif(btrim(ts->>'title'),'') is null
         or jsonb_typeof(ts->'summary') is distinct from 'string'
         or coalesce((ts->>'position')::integer,-1)<>v_task_pos
         or coalesce((ts->>'estimatedMinutes')::integer,-1)<0
         or jsonb_typeof(ts->'activityKeys') is distinct from 'array'
         or jsonb_array_length(coalesce(ts->'activityKeys','[]'::jsonb))=0 then
        raise exception using errcode='22023',
          message='Each Task Section needs a unique UUID/key, title, summary, ordered position, duration and activityKeys.';
      end if;
      v_id:=lower(ts->>'id'); v_key:=ts->>'key';
      if v_id=any(v_ids) or v_key=any(v_keys) then
        raise exception using errcode='22023',message='Task Section IDs and keys must be globally unique.';
      end if;
      v_ids:=array_append(v_ids,v_id); v_keys:=array_append(v_keys,v_key);
      for v_ref in select jsonb_array_elements_text(ts->'activityKeys') loop
        if not (v_ref=any(v_activity_keys)) then
          raise exception using errcode='22023',message='Task Section references an activity outside its module Main Section.';
        end if;
      end loop;
      if (select count(*) from jsonb_array_elements_text(ts->'activityKeys'))
         <> (select count(distinct value) from jsonb_array_elements_text(ts->'activityKeys')) then
        raise exception using errcode='22023',message='A Task Section cannot reference the same activity more than once.';
      end if;
      v_task_pos:=v_task_pos+1;
    end loop;
  end loop;
end;
$function$


CREATE OR REPLACE FUNCTION public.validate_track_task_section_activity_ref()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_section public.track_items%rowtype; v_activity public.track_items%rowtype;
  v_section_parent_type text; v_activity_parent_type text;
begin
  select * into v_section from public.track_items
   where id=new.task_section_id and track_id=new.track_id;
  if not found or v_section.item_type<>'task_section' then
    raise exception using errcode='23514',message='Reference must point to a Task Section in the same track.';
  end if;
  select * into v_activity from public.track_items
   where id=new.activity_id and track_id=new.track_id;
  if not found or v_activity.item_type in ('module','section','main_section','task_section') then
    raise exception using errcode='23514',message='Reference must point to a canonical learning activity.';
  end if;
  select parent.item_type into v_section_parent_type from public.track_items parent
   where parent.id=v_section.parent_item_id and parent.track_id=new.track_id;
  if v_section_parent_type<>'module' then
    raise exception using errcode='23514',message='Task Sections must belong directly to a module.';
  end if;
  select parent.item_type into v_activity_parent_type from public.track_items parent
   where parent.id=v_activity.parent_item_id and parent.track_id=new.track_id;
  if v_activity_parent_type<>'main_section' then
    raise exception using errcode='23514',message='Canonical activities must belong to the module Main Section.';
  end if;
  if not exists(select 1 from public.track_items ms
    where ms.id=v_activity.parent_item_id and ms.parent_item_id=v_section.parent_item_id
      and ms.track_id=new.track_id and ms.item_type='main_section') then
    raise exception using errcode='23514',message='Task Section and activity must belong to the same module.';
  end if;
  return new;
end;
$function$


drop trigger if exists validate_track_task_section_activity_ref on public.track_task_section_activity_refs;
create trigger validate_track_task_section_activity_ref
before insert or update of track_id, task_section_id, activity_id
on public.track_task_section_activity_refs
for each row execute function public.validate_track_task_section_activity_ref();
alter table public.track_task_section_activity_refs enable row level security;

drop policy if exists track_task_section_refs_select_enrolled on public.track_task_section_activity_refs;
create policy track_task_section_refs_select_enrolled
on public.track_task_section_activity_refs for select to authenticated
using (
  public.is_super_admin()
  or exists (
    select 1 from public.user_tracks ut
    where ut.user_id=(select auth.uid()) and ut.track_id=track_task_section_activity_refs.track_id
      and ut.archived_at is null and ut.admin_removed_at is null
  )
);
drop policy if exists track_task_section_refs_manage_owner_or_admin on public.track_task_section_activity_refs;
create policy track_task_section_refs_manage_owner_or_admin
on public.track_task_section_activity_refs for all to authenticated
using (
  public.is_super_admin()
  or exists (
    select 1 from public.learning_tracks lt join public.user_tracks ut on ut.track_id=lt.id
    where lt.id=track_task_section_activity_refs.track_id and lt.owner_id=(select auth.uid())
      and ut.user_id=(select auth.uid()) and ut.archived_at is null and ut.admin_removed_at is null
      and public.is_account_active((select auth.uid()))
  )
)
with check (
  public.is_super_admin()
  or exists (
    select 1 from public.learning_tracks lt join public.user_tracks ut on ut.track_id=lt.id
    where lt.id=track_task_section_activity_refs.track_id and lt.owner_id=(select auth.uid())
      and ut.user_id=(select auth.uid()) and ut.archived_at is null and ut.admin_removed_at is null
      and public.is_account_active((select auth.uid()))
  )
);
grant select,insert,update,delete on public.track_task_section_activity_refs to authenticated;

-- Main Sections and Task Sections are structural nodes, never progress-bearing activities.
do $$
declare v_definition text;
begin
  v_definition:=pg_get_functiondef('public.set_track_item_progress(uuid,uuid,text,integer,text,jsonb)'::regprocedure);
  v_definition:=replace(v_definition,
    $needle$v_item_type in ('module','section')$needle$,
    $replacement$v_item_type in ('module','section','main_section','task_section')$replacement$);
  v_definition:=replace(v_definition,
    $needle$d.item_type not in ('module','section')$needle$,
    $replacement$d.item_type not in ('module','section','main_section','task_section')$replacement$);
  execute v_definition;
  v_definition:=pg_get_functiondef('public.export_track_v4(uuid)'::regprocedure);
  v_definition:=replace(v_definition,$needle$ti.item_type='section'$needle$,$replacement$ti.item_type in ('section','main_section')$replacement$);
  v_definition:=replace(v_definition,$needle$parent.item_type='section'$needle$,$replacement$parent.item_type in ('section','main_section')$replacement$);
  v_definition:=replace(v_definition,$needle$item_type<>'section'$needle$,$replacement$item_type not in ('section','main_section','task_section')$replacement$);
  v_definition:=replace(v_definition,
    $needle$item_type not in ('module','section','topic'$needle$,
    $replacement$item_type not in ('module','section','main_section','task_section','topic'$replacement$);
  execute v_definition;
  v_definition:=pg_get_functiondef('public.get_track_module_activities_v4(uuid,uuid,uuid)'::regprocedure);
  v_definition:=replace(v_definition,$needle$ti.item_type='section'$needle$,$replacement$ti.item_type in ('section','main_section')$replacement$);
  v_definition:=replace(v_definition,$needle$parent.item_type='section'$needle$,$replacement$parent.item_type in ('section','main_section')$replacement$);
  v_definition:=replace(v_definition,$needle$d.item_type<>'section'$needle$,$replacement$d.item_type not in ('section','main_section','task_section')$replacement$);
  execute v_definition;
end;
$$;

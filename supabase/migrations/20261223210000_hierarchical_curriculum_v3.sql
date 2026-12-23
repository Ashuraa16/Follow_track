-- Follow Track curriculum schema v3: Track -> Module -> Section -> Topic.
-- Additive: existing v1/v2 tracks and legacy tables remain readable.
-- Stable item_key values preserve item UUIDs and progress during edits.

alter table public.learning_tracks add column if not exists curriculum_metadata jsonb not null default '{}'::jsonb;
alter table public.learning_tracks drop constraint if exists learning_tracks_curriculum_metadata_object;
alter table public.learning_tracks add constraint learning_tracks_curriculum_metadata_object check (jsonb_typeof(curriculum_metadata) = 'object');

create or replace function public.save_ai_track_v3(p_track_id uuid, p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_owner_id uuid;
  v_module jsonb;
  v_section jsonb;
  v_topic jsonb;
  v_module_id uuid;
  v_section_id uuid;
  v_topic_id uuid;
  v_key text;
  v_keep_ids uuid[] := array[]::uuid[];
  v_special boolean := false;
begin
  if v_user_id is null then raise exception using errcode='42501', message='Authentication required'; end if;
  if not public.is_account_active(v_user_id) then raise exception using errcode='42501', message='Your account is not active'; end if;
  if jsonb_typeof(p_curriculum) <> 'object'
     or p_curriculum->>'format' <> 'follow-track-curriculum'
     or (p_curriculum->>'schemaVersion')::integer <> 3
     or jsonb_typeof(p_curriculum->'modules') <> 'array'
     or jsonb_array_length(p_curriculum->'modules') = 0 then
    raise exception using errcode='22023', message='Invalid v3 curriculum payload';
  end if;

  perform public.validate_ai_curriculum_v3(p_curriculum);
  select owner_id into v_owner_id from public.learning_tracks where id=p_track_id for update;
  if not found then raise exception using errcode='P0002', message='Track not found'; end if;
  if v_owner_id is distinct from v_user_id then perform public.assert_super_admin(); end if;

  update public.learning_tracks
  set name=left(coalesce(p_curriculum#>>'{track,name}','Learning track'),100),
      subtitle=left(coalesce(p_curriculum#>>'{track,subtitle}',''),160),
      description=coalesce(p_curriculum#>>'{track,description}',''),
      schema_version=3,
      curriculum_metadata=(p_curriculum - 'modules'),
      content_version=content_version+1,
      updated_at=now()
  where id=p_track_id;

  for v_module in select value from jsonb_array_elements(p_curriculum->'modules') loop
    v_key := v_module->>'key';
    select id into v_module_id from public.track_items where track_id=p_track_id and item_key=v_key;
    if v_module_id is null then v_module_id := (v_module->>'id')::uuid; end if;
    insert into public.track_items(id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
    values(v_module_id,p_track_id,null,v_key,'module',left(coalesce(v_module->>'title','Untitled module'),200),coalesce(v_module->>'summary',''),
      greatest(0,coalesce((v_module->>'position')::integer,0)),greatest(0,coalesce((v_module->>'estimatedMinutes')::integer,0)),true,'[]'::jsonb,'{}'::jsonb,'[]'::jsonb,
      coalesce(v_module->'prerequisiteModuleKeys','[]'::jsonb))
    on conflict(id) do update set parent_item_id=null,item_key=excluded.item_key,item_type='module',title=excluded.title,description=excluded.description,
      position=excluded.position,estimated_minutes=excluded.estimated_minutes,dependencies=excluded.dependencies,updated_at=now() where track_items.track_id=excluded.track_id;
    v_keep_ids := array_append(v_keep_ids,v_module_id);

    for v_section in select value from jsonb_array_elements(coalesce(v_module->'sections','[]'::jsonb)) loop
      v_key := v_section->>'key';
      select id into v_section_id from public.track_items where track_id=p_track_id and item_key=v_key;
      if v_section_id is null then v_section_id := (v_section->>'id')::uuid; end if;
      insert into public.track_items(id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
      values(v_section_id,p_track_id,v_module_id,v_key,'section',left(coalesce(v_section->>'title','Untitled section'),200),coalesce(v_section->>'summary',''),
        greatest(0,coalesce((v_section->>'position')::integer,0)),greatest(0,coalesce((v_section->>'estimatedMinutes')::integer,0)),true,'[]'::jsonb,'{}'::jsonb,'[]'::jsonb,
        coalesce(v_section->'prerequisiteSectionKeys','[]'::jsonb))
      on conflict(id) do update set parent_item_id=excluded.parent_item_id,item_key=excluded.item_key,item_type='section',title=excluded.title,description=excluded.description,
        position=excluded.position,estimated_minutes=excluded.estimated_minutes,dependencies=excluded.dependencies,updated_at=now() where track_items.track_id=excluded.track_id;
      v_keep_ids := array_append(v_keep_ids,v_section_id);

      for v_topic in select value from jsonb_array_elements(coalesce(v_section->'topics','[]'::jsonb)) loop
        v_key := v_topic->>'key';
        select id into v_topic_id from public.track_items where track_id=p_track_id and item_key=v_key;
        if v_topic_id is null then v_topic_id := (v_topic->>'id')::uuid; end if;
        insert into public.track_items(id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
        values(v_topic_id,p_track_id,v_section_id,v_key,coalesce(v_topic->>'type','lesson'),left(coalesce(v_topic->>'title','Untitled topic'),200),
          coalesce(v_topic->>'description',''),greatest(0,coalesce((v_topic->>'position')::integer,0)),
          greatest(0,coalesce((v_topic->>'estimatedMinutes')::integer,0)),coalesce((v_topic->>'required')::boolean,true),
          coalesce(v_topic->'completionCriteria','[]'::jsonb),coalesce(v_topic->'content','{}'::jsonb),
          coalesce(v_topic->'resources','[]'::jsonb),coalesce(v_topic->'dependsOnKeys','[]'::jsonb))
        on conflict(id) do update set parent_item_id=excluded.parent_item_id,item_key=excluded.item_key,item_type=excluded.item_type,title=excluded.title,
          description=excluded.description,position=excluded.position,estimated_minutes=excluded.estimated_minutes,is_required=excluded.is_required,
          completion_criteria=excluded.completion_criteria,content=excluded.content,resources=excluded.resources,dependencies=excluded.dependencies,updated_at=now() where track_items.track_id=excluded.track_id;
        v_keep_ids := array_append(v_keep_ids,v_topic_id);
      end loop;
    end loop;
  end loop;

  -- Unchanged semantic keys keep their UUIDs and progress rows. Only removed curriculum
  -- nodes are deleted; their dependent progress is removed by the existing FK cascade.
  delete from public.track_items where track_id=p_track_id and not (id = any(v_keep_ids));
  return p_track_id;
end;
$$;

revoke all on function public.save_ai_track_v3(uuid,jsonb) from public, anon;
grant execute on function public.save_ai_track_v3(uuid,jsonb) to authenticated;

create or replace function public.create_ai_track_v3(p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_track_id uuid;
  v_owner_name text;
  v_special boolean := false;
begin
  if v_user_id is null then raise exception using errcode='42501', message='Authentication required'; end if;
  if not public.is_account_active(v_user_id) then raise exception using errcode='42501', message='Your account is not active'; end if;
  if jsonb_typeof(p_curriculum) <> 'object'
     or p_curriculum->>'format' <> 'follow-track-curriculum'
     or (p_curriculum->>'schemaVersion')::integer <> 3
     or jsonb_typeof(p_curriculum->'modules') <> 'array'
     or jsonb_array_length(p_curriculum->'modules') = 0 then
    raise exception using errcode='22023', message='Invalid v3 curriculum payload';
  end if;
  perform public.validate_ai_curriculum_v3(p_curriculum);
  v_special := public.is_special_user(v_user_id);
  select coalesce(display_name,'Learner') into v_owner_name from public.profiles where id=v_user_id;
  insert into public.learning_tracks(owner_id,name,subtitle,description,owner_display_name,visibility,source,schema_version,content_version,approval_status,submitted_at,reviewed_at,review_note)
  values(v_user_id,left(coalesce(p_curriculum#>>'{track,name}','Learning track'),100),
    left(coalesce(p_curriculum#>>'{track,subtitle}',''),160),coalesce(p_curriculum#>>'{track,description}',''),
    coalesce(v_owner_name,'Learner'),'private','ai_generated',3,0,
    case when v_special then 'approved' else 'pending' end,now(),
    case when v_special then now() else null end,
    case when v_special then 'Automatically approved for a Special User.' else null end)
  returning id into v_track_id;

  perform public.save_ai_track_v3(v_track_id,p_curriculum);

  if v_special then
    insert into public.user_tracks(user_id,track_id,role,enrolled_at) values(v_user_id,v_track_id,'owner',now()) on conflict(user_id,track_id) do nothing;
    insert into public.track_progress(user_id,track_id) values(v_user_id,v_track_id) on conflict(user_id,track_id) do nothing;
  end if;
  return v_track_id;
end;
$$;
revoke all on function public.create_ai_track_v3(jsonb) from public, anon;
grant execute on function public.create_ai_track_v3(jsonb) to authenticated;

-- V2 share links remain compatible. V3 adds nested sections while preserving the
-- flattened topics array consumed by older share-page renderers.
create or replace function public.get_track_share(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '3s'
as $$
declare
  v_link public.track_share_links%rowtype;
  v_track public.learning_tracks%rowtype;
  v_profile public.profiles%rowtype;
  v_enrolled timestamptz;
  v_modules jsonb;
  v_activity jsonb := '[]'::jsonb;
  v_updated timestamptz;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then return null; end if;
  select sl.* into v_link from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and public.is_account_active(sl.user_id)
    and ut.archived_at is null and ut.admin_removed_at is null and lt.archived_at is null limit 1;
  if not found then return null; end if;
  select * into v_track from public.learning_tracks where id=v_link.track_id and archived_at is null;
  if not found then return null; end if;
  if coalesce(v_track.schema_version,1) < 2 then return public.get_track_share_v1(p_code); end if;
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
          select jsonb_agg(jsonb_build_object(
            'id',t.id,'title',t.title,'parentId',t.parent_item_id,'position',t.position,'sectionTitle',s.title,
            'itemType',t.item_type,'description',t.description,'progressPercent',coalesce(tp.progress_percent,0),
            'status',coalesce(tp.status,'not_started'),
            'state',case when tp.status='completed' then 'completed' else coalesce(tp.status,'not_started') end,
            'completedAt',tp.completed_at,'mastery','learning'
          ) order by t.position,t.created_at,t.id)
          from public.track_items t
          left join public.track_item_progress tp on tp.item_id=t.id and tp.user_id=v_link.user_id
          where t.track_id=v_link.track_id and t.parent_item_id=s.id
        ),'[]'::jsonb)
      ) order by s.position,s.id)
      from public.track_items s where s.track_id=v_link.track_id and s.parent_item_id=m.id and s.item_type='section'
    ),'[]'::jsonb),
    'topics',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',t.id,'title',t.title,'parentId',t.parent_item_id,'position',t.position,
        'itemType',t.item_type,'description',t.description,'progressPercent',coalesce(tp.progress_percent,0),
        'status',coalesce(tp.status,'not_started'),
        'state',case when tp.status='completed' then 'completed' else coalesce(tp.status,'not_started') end,
        'completedAt',tp.completed_at,'mastery','learning'
      ) order by coalesce(s.position,-1),t.position,t.created_at,t.id)
      from public.track_items t
      left join public.track_items s on s.id=t.parent_item_id and s.item_type='section'
      left join public.track_item_progress tp on tp.item_id=t.id and tp.user_id=v_link.user_id
      where t.track_id=v_link.track_id and (
        t.parent_item_id=m.id and t.item_type <> 'section'
        or t.parent_item_id in (select sx.id from public.track_items sx where sx.track_id=v_link.track_id and sx.parent_item_id=m.id and sx.item_type='section')
      )
    ),'[]'::jsonb),
    'tasks','[]'::jsonb,'challenges','[]'::jsonb
  ) order by m.position,m.id),'[]'::jsonb)
  into v_modules from public.track_items m
  where m.track_id=v_link.track_id and m.parent_item_id is null and m.item_type='module';

  if v_link.show_activity then
    select coalesce(jsonb_agg(jsonb_build_object('day',d.day,'topicsCompleted',d.completed_count,
      'practiceCompleted',0,'interviewCompleted',0,'studySeconds',0,'xpEarned',0) order by d.day),'[]'::jsonb)
    into v_activity from (
      select (tp.completed_at at time zone coalesce(nullif(v_profile.timezone,''),'UTC'))::date::text as day,
             count(*)::integer as completed_count
      from public.track_item_progress tp join public.track_items ti on ti.id=tp.item_id
      where ti.track_id=v_link.track_id and tp.user_id=v_link.user_id
        and tp.status='completed' and tp.completed_at is not null group by 1
    ) d;
  end if;
  select max(tp.updated_at) into v_updated from public.track_item_progress tp
  join public.track_items ti on ti.id=tp.item_id where ti.track_id=v_link.track_id and tp.user_id=v_link.user_id;
  return jsonb_build_object('schemaVersion',v_track.schema_version,
    'owner',jsonb_build_object('displayName',coalesce(v_profile.display_name,'Learner'),'username',v_profile.username,
      'avatarUrl',v_profile.avatar_url,'timezone',coalesce(nullif(v_profile.timezone,''),'UTC')),
    'track',jsonb_build_object('id',v_track.id,'name',v_track.name,'subtitle',v_track.subtitle,'enrolledAt',v_enrolled),
    'flags',jsonb_build_object('showGlobalStats',false,'showActivity',v_link.show_activity,'showCurrentFocus',v_link.show_current_focus),
    'modules',v_modules,'activity',v_activity,'sessions',jsonb_build_object('count',0,'totalSeconds',0),
    'global',null,'achievementsCount',0,'updatedAt',coalesce(v_updated,v_enrolled,now()));
end;
$$;
revoke all on function public.get_track_share(text) from public;
grant execute on function public.get_track_share(text) to anon, authenticated;

-- Import V2/V3 curricula without carrying the owner's progress into the new track.
-- Copy in parent-before-child order and remap every item UUID, regardless of depth.
create or replace function public.import_track_from_share(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_link public.track_share_links%rowtype;
  v_source public.learning_tracks%rowtype;
  v_new_track uuid;
  v_existing_approved boolean;
  v_owner_name text;
  v_special boolean := false;
  v_id_map jsonb;
  v_item record;
begin
  if v_user is null then raise exception using errcode='42501',message='Sign in before importing a shared track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select sl.* into v_link from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and public.is_account_active(sl.user_id)
    and ut.archived_at is null and ut.admin_removed_at is null
    and lt.archived_at is null and lt.approval_status='approved' limit 1;
  if not found then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;

  -- Repeated clicks and network retries return the same import for this user/code.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.share_import.'||v_user::text||':'||p_code,0)
  );
  select id,(approval_status='approved') into v_new_track,v_existing_approved
    from public.learning_tracks
   where owner_id=v_user and import_key='share:'||p_code
   for update;
  if found then
    update public.learning_tracks set archived_at=null,updated_at=pg_catalog.now()
     where id=v_new_track and archived_at is not null;
    if v_existing_approved then
      insert into public.user_tracks(user_id,track_id,role,enrolled_at)
      values(v_user,v_new_track,'owner',now()) on conflict(user_id,track_id) do update set archived_at=null,admin_removed_at=null;
      insert into public.track_progress(user_id,track_id)
      values(v_user,v_new_track) on conflict(user_id,track_id) do nothing;
    end if;
    return v_new_track;
  end if;

  select * into v_source from public.learning_tracks where id=v_link.track_id;
  if coalesce(v_source.schema_version,1) not in (2,3) then
    raise exception using errcode='55000',message='This track format cannot be imported yet.';
  end if;
  select coalesce(display_name,'Learner') into v_owner_name from public.profiles where id=v_user;
  v_special:=public.is_special_user(v_user);
  select coalesce(jsonb_object_agg(ti.id::text,gen_random_uuid()::text),'{}'::jsonb)
    into v_id_map from public.track_items ti where ti.track_id=v_source.id;

  insert into public.learning_tracks(owner_id,name,subtitle,description,owner_display_name,visibility,source,
    schema_version,content_version,curriculum_metadata,import_key,approval_status,submitted_at,reviewed_at,review_note)
  values(v_user,left('Copy of '||v_source.name,100),left(coalesce(v_source.subtitle,''),160),
    coalesce(v_source.description,''),coalesce(v_owner_name,'Learner'),'private','shared_import',
    v_source.schema_version,1,case when v_source.schema_version=3 then jsonb_set(coalesce(v_source.curriculum_metadata,'{}'::jsonb),'{track,name}',to_jsonb(left('Copy of '||v_source.name,100)),true) else coalesce(v_source.curriculum_metadata,'{}'::jsonb) end,'share:'||p_code,case when v_special then 'approved' else 'pending' end,now(),
    case when v_special then now() else null end,
    case when v_special then 'Automatically approved for a Special User.' else null end)
  returning id into v_new_track;

  for v_item in
    with recursive item_tree as (
      select ti.*,0 as depth from public.track_items ti
      where ti.track_id=v_source.id and ti.parent_item_id is null
      union all
      select child.*,parent.depth+1 from public.track_items child
      join item_tree parent on child.parent_item_id=parent.id
      where child.track_id=v_source.id
    )
    select * from item_tree order by depth,position,created_at,id
  loop
    insert into public.track_items(id,track_id,parent_item_id,item_key,item_type,title,description,position,
      estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
    values(
      (v_id_map->>v_item.id::text)::uuid,v_new_track,
      case when v_item.parent_item_id is null then null else (v_id_map->>v_item.parent_item_id::text)::uuid end,
      v_item.item_key,v_item.item_type,v_item.title,v_item.description,v_item.position,
      v_item.estimated_minutes,v_item.is_required,v_item.completion_criteria,v_item.content,v_item.resources,v_item.dependencies
    );
  end loop;

  if v_special then
    insert into public.user_tracks(user_id,track_id,role,enrolled_at) values(v_user,v_new_track,'owner',now()) on conflict(user_id,track_id) do nothing;
    insert into public.track_progress(user_id,track_id) values(v_user,v_new_track) on conflict(user_id,track_id) do nothing;
  end if;
  return v_new_track;
end;
$$;
revoke all on function public.import_track_from_share(text) from public, anon;
grant execute on function public.import_track_from_share(text) to authenticated;


-- Super Admin can inspect and edit the complete v3 curriculum without touching
-- legacy modules/topics tables. The returned JSON is the exact save RPC contract.
create or replace function public.admin_get_ai_track_v3(p_track uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_track public.learning_tracks%rowtype;
  v_modules jsonb;
begin
  perform public.assert_super_admin();
  select * into v_track from public.learning_tracks where id=p_track;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_track.schema_version <> 3 then raise exception using errcode='22023',message='This is not a v3 AI curriculum.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'key',m.item_key,'title',m.title,'summary',m.description,'position',m.position,
    'estimatedMinutes',m.estimated_minutes,'prerequisiteModuleKeys',coalesce(m.dependencies,'[]'::jsonb),
    'sections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',s.id,'key',s.item_key,'title',s.title,'summary',s.description,'position',s.position,
        'estimatedMinutes',s.estimated_minutes,'prerequisiteSectionKeys',coalesce(s.dependencies,'[]'::jsonb),
        'topics',coalesce((
          select jsonb_agg(jsonb_build_object(
            'id',t.id,'key',t.item_key,'type',t.item_type,'title',t.title,'description',t.description,
            'position',t.position,'estimatedMinutes',t.estimated_minutes,'required',t.is_required,
            'completionCriteria',t.completion_criteria,'content',t.content,'resources',t.resources,
            'dependsOnKeys',t.dependencies
          ) order by t.position,t.created_at,t.id)
          from public.track_items t where t.track_id=p_track and t.parent_item_id=s.id
        ),'[]'::jsonb)
      ) order by s.position,s.created_at,s.id)
      from public.track_items s where s.track_id=p_track and s.parent_item_id=m.id and s.item_type='section'
    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)
  into v_modules
  from public.track_items m
  where m.track_id=p_track and m.parent_item_id is null and m.item_type='module';

  return (
    coalesce(v_track.curriculum_metadata,'{}'::jsonb)
    || jsonb_build_object('track',
      coalesce(v_track.curriculum_metadata->'track','{}'::jsonb)
      || jsonb_build_object('name',v_track.name,'subtitle',v_track.subtitle,'description',v_track.description)
    )
  ) || jsonb_build_object(
    'format','follow-track-curriculum','schemaVersion',v_track.schema_version,'promptVersion','3.0.0','modules',v_modules
  );
end;
$$;
revoke all on function public.admin_get_ai_track_v3(uuid) from public, anon;
grant execute on function public.admin_get_ai_track_v3(uuid) to authenticated;

-- Include schema_version in the Super Admin directory so the UI can route v3
-- content editing to the correct JSON contract rather than the legacy importer.
create or replace function public.admin_list_tracks(
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_search text := nullif(pg_catalog.btrim(p_search),'');
  v_limit integer := greatest(1,least(coalesce(p_limit,50),100));
  v_offset integer := greatest(coalesce(p_offset,0),0);
  v_total bigint;
  v_items jsonb;
begin
  perform public.assert_super_admin();
  select count(*) into v_total from public.learning_tracks lt
  where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%';

  select coalesce(jsonb_agg(to_jsonb(t) order by t.position,t.created_at desc),'[]'::jsonb)
  into v_items
  from (
    select lt.id,lt.owner_id,lt.owner_display_name,lt.name,lt.subtitle,lt.description,
      lt.visibility,lt.source,lt.position,lt.archived_at,lt.content_version,lt.schema_version,
      lt.created_at,lt.updated_at,lt.approval_status,lt.submitted_at,lt.reviewed_at,lt.review_note,
      (select count(*) from public.user_tracks ut where ut.track_id=lt.id and ut.archived_at is null and ut.admin_removed_at is null) as enrollment_count,
      case when lt.schema_version=3 then
        (select count(*) from public.track_items mi where mi.track_id=lt.id and mi.parent_item_id is null and mi.item_type='module')
      else (select count(*) from public.track_modules m where m.track_id=lt.id) end as module_count
    from public.learning_tracks lt
    where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%'
    order by lt.position,lt.created_at desc
    limit v_limit offset v_offset
  ) t;
  return jsonb_build_object('total',v_total,'items',v_items,'limit',v_limit,'offset',v_offset);
end;
$$;
revoke all on function public.admin_list_tracks(text,integer,integer) from public, anon;
grant execute on function public.admin_list_tracks(text,integer,integer) to authenticated;


create or replace function public.validate_ai_curriculum_v3(p_curriculum jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $$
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
     or p_curriculum->>'format' <> 'follow-track-curriculum'
     or coalesce(p_curriculum->>'schemaVersion','0') <> '3'
     or coalesce(p_curriculum->>'promptVersion','') <> '3.0.0'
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
    select m->>'key',d.value
    from jsonb_array_elements(p_curriculum->'modules') m
    cross join lateral jsonb_array_elements_text(coalesce(m->'prerequisiteModuleKeys','[]'::jsonb)) d(value)
    union all
    select sec->>'key',d.value
    from jsonb_array_elements(p_curriculum->'modules') m
    cross join lateral jsonb_array_elements(m->'sections') sec
    cross join lateral jsonb_array_elements_text(coalesce(sec->'prerequisiteSectionKeys','[]'::jsonb)) d(value)
    union all
    select topic->>'key',d.value
    from jsonb_array_elements(p_curriculum->'modules') m
    cross join lateral jsonb_array_elements(m->'sections') sec
    cross join lateral jsonb_array_elements(sec->'topics') topic
    cross join lateral jsonb_array_elements_text(coalesce(topic->'dependsOnKeys','[]'::jsonb)) d(value)
    union all
    select sec->>'key',m->>'key'
    from jsonb_array_elements(p_curriculum->'modules') m
    cross join lateral jsonb_array_elements(m->'sections') sec
    union all
    select topic->>'key',sec->>'key'
    from jsonb_array_elements(p_curriculum->'modules') m
    cross join lateral jsonb_array_elements(m->'sections') sec
    cross join lateral jsonb_array_elements(sec->'topics') topic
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
$;
revoke all on function public.validate_ai_curriculum_v3(jsonb) from public, anon, authenticated;


-- Learners can inspect their own pending/rejected V3 submissions without
-- creating a library membership before approval.
create or replace function public.list_my_ai_submissions()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_items jsonb;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'track_id',lt.id,'name',lt.name,'subtitle',lt.subtitle,'description',lt.description,
    'approval_status',lt.approval_status,'review_note',lt.review_note,
    'submitted_at',lt.submitted_at,'updated_at',lt.updated_at,'schema_version',lt.schema_version
  ) order by lt.updated_at desc,lt.created_at desc),'[]'::jsonb)
  into v_items
  from public.learning_tracks lt
  where lt.owner_id=v_user and lt.schema_version=3
    and lt.approval_status in ('pending','rejected') and lt.archived_at is null;
  return v_items;
end;
$$;
revoke all on function public.list_my_ai_submissions() from public,anon;
grant execute on function public.list_my_ai_submissions() to authenticated;


-- Editing a rejected V3 submission sends it back through the existing admin
-- notification trigger. It never bypasses approval.
create or replace function public.resubmit_ai_track_v3(p_track_id uuid,p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_status text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select owner_id,approval_status into v_owner,v_status
    from public.learning_tracks where id=p_track_id and schema_version=3 for update;
  if not found then raise exception using errcode='P0002',message='Submission not found.'; end if;
  if v_owner is distinct from v_user then raise exception using errcode='42501',message='Track access denied.'; end if;
  if v_status <> 'rejected' then raise exception using errcode='55000',message='Only a rejected submission can be resubmitted.'; end if;
  perform public.save_ai_track_v3(p_track_id,p_curriculum);
  update public.learning_tracks
     set approval_status='pending',submitted_at=pg_catalog.now(),reviewed_at=null,
         reviewed_by=null,review_note=null,updated_at=pg_catalog.now()
   where id=p_track_id;
  return p_track_id;
end;
$$;
revoke all on function public.resubmit_ai_track_v3(uuid,jsonb) from public,anon;
grant execute on function public.resubmit_ai_track_v3(uuid,jsonb) to authenticated;


-- Pending/rejected submissions can be permanently deleted by their creator.
-- Approved tracks remain governed by the normal remove-from-library workflow.
create or replace function public.delete_my_ai_submission(p_track_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_status text;
  v_rows integer;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select approval_status into v_status
    from public.learning_tracks
   where id=p_track_id and owner_id=v_user and schema_version=3
   for update;
  if not found then raise exception using errcode='P0002',message='Your submission was not found.'; end if;
  if v_status not in ('pending','rejected') then
    raise exception using errcode='55000',message='Only pending or rejected submissions can be deleted here.';
  end if;
  delete from public.admin_notifications where metadata->>'track_id'=p_track_id::text;
  delete from public.user_notifications where metadata->>'track_id'=p_track_id::text;
  delete from public.learning_tracks where id=p_track_id and owner_id=v_user;
  get diagnostics v_rows=row_count;
  return v_rows=1;
end;
$$;
revoke all on function public.delete_my_ai_submission(uuid) from public,anon;
grant execute on function public.delete_my_ai_submission(uuid) to authenticated;


-- Owners cannot SELECT pending/rejected rows through the normal assigned-track
-- RLS policies. This narrowly scoped RPC returns only the caller's own V3
-- submission and keeps those rows out of the normal learner-library policy.
create or replace function public.get_my_ai_submission_v3(p_track_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_track public.learning_tracks%rowtype;
  v_modules jsonb;
  v_curriculum jsonb;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select * into v_track
    from public.learning_tracks
   where id=p_track_id and owner_id=v_user and schema_version=3
     and approval_status in ('pending','rejected') and archived_at is null;
  if not found then raise exception using errcode='P0002',message='Your pending/rejected submission was not found.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'key',m.item_key,'title',m.title,'summary',m.description,'position',m.position,
    'estimatedMinutes',m.estimated_minutes,'prerequisiteModuleKeys',coalesce(m.dependencies,'[]'::jsonb),
    'sections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',sec.id,'key',sec.item_key,'title',sec.title,'summary',sec.description,'position',sec.position,
        'estimatedMinutes',sec.estimated_minutes,'prerequisiteSectionKeys',coalesce(sec.dependencies,'[]'::jsonb),
        'topics',coalesce((
          select jsonb_agg(jsonb_build_object(
            'id',t.id,'key',t.item_key,'type',t.item_type,'title',t.title,'description',t.description,
            'position',t.position,'estimatedMinutes',t.estimated_minutes,'required',t.is_required,
            'completionCriteria',t.completion_criteria,'content',t.content,'resources',t.resources,
            'dependsOnKeys',t.dependencies
          ) order by t.position,t.created_at,t.id)
          from public.track_items t where t.track_id=p_track_id and t.parent_item_id=sec.id
        ),'[]'::jsonb)
      ) order by sec.position,sec.created_at,sec.id)
      from public.track_items sec where sec.track_id=p_track_id and sec.parent_item_id=m.id and sec.item_type='section'
    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)
  into v_modules
  from public.track_items m
  where m.track_id=p_track_id and m.parent_item_id is null and m.item_type='module';

  v_curriculum := (
    coalesce(v_track.curriculum_metadata,'{}'::jsonb)
    || jsonb_build_object('track',
      coalesce(v_track.curriculum_metadata->'track','{}'::jsonb)
      || jsonb_build_object('name',v_track.name,'subtitle',v_track.subtitle,'description',v_track.description)
    )
  ) || jsonb_build_object(
    'format','follow-track-curriculum','schemaVersion',3,'promptVersion','3.0.0','modules',v_modules
  );

  return jsonb_build_object('approvalStatus',v_track.approval_status,'curriculum',v_curriculum);
end;
$$;
revoke all on function public.get_my_ai_submission_v3(uuid) from public,anon;
grant execute on function public.get_my_ai_submission_v3(uuid) to authenticated;

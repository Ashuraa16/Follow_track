-- Follow Path V7 structural-node compatibility.
-- Main Sections and Task Sections must never be treated as learner activities.
-- Keep reference rows intact when sharing, cloning or importing V7 tracks.

do $$
declare d text; old text; new text;
begin
  d:=pg_get_functiondef('public.claim_track_reward_v4(uuid,uuid)'::regprocedure);
  d:=replace(d,$needle$d.item_type not in ('module','section')$needle$,
    $replacement$d.item_type not in ('module','section','main_section','task_section')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.evaluate_achievements(uuid)'::regprocedure);
  d:=replace(d,
    $needle$i.item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$i.item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','challenge','interview_question','question')$replacement$);
  d:=replace(d,$needle$a.item_type not in ('module','section')$needle$,
    $replacement$a.item_type not in ('module','section','main_section','task_section')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.start_focus_session_v4(uuid,integer,text,uuid,uuid)'::regprocedure);
  d:=replace(d,$needle$v_activity_type in ('module','section')$needle$,
    $replacement$v_activity_type in ('module','section','main_section','task_section')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.set_focus_session_context_v4(uuid,uuid,uuid)'::regprocedure);
  d:=replace(d,$needle$v_type in ('module','section')$needle$,
    $replacement$v_type in ('module','section','main_section','task_section')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.admin_get_ai_track_v3(uuid)'::regprocedure);
  d:=replace(d,$needle$v_track.schema_version not in (3,4)$needle$,
    $replacement$v_track.schema_version not in (3,4,7)$replacement$);
  d:=replace(d,$needle$s.item_type='section'$needle$,
    $replacement$s.item_type in ('section','main_section')$replacement$);
  old:=$needle$    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)$needle$;
  new:=$replacement$    ),'[]'::jsonb),
    'taskSections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',ts.id,'key',ts.item_key,'title',ts.title,'summary',ts.description,
        'position',ts.position,'estimatedMinutes',ts.estimated_minutes,
        'activityKeys',coalesce((
          select jsonb_agg(a.item_key order by r.position,a.id)
          from public.track_task_section_activity_refs r
          join public.track_items a on a.id=r.activity_id and a.track_id=r.track_id
          where r.track_id=p_track and r.task_section_id=ts.id
        ),'[]'::jsonb)
      ) order by ts.position,ts.created_at,ts.id)
      from public.track_items ts
      where ts.track_id=p_track and ts.parent_item_id=m.id and ts.item_type='task_section'
    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)$replacement$;
  if position(old in d)=0 then raise exception 'admin_get_ai_track_v3 patch marker missing'; end if;
  d:=replace(d,old,new);
  execute d;

  d:=pg_get_functiondef('public.get_track_share(text)'::regprocedure);
  d:=replace(d,$needle$s.item_type='section'$needle$,
    $replacement$s.item_type in ('section','main_section')$replacement$);
  old:=$needle$    ),'[]'::jsonb),
    'activities',acts.activities,$needle$;
  new:=$replacement$    ),'[]'::jsonb),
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
    'activities',acts.activities,$replacement$;
  if position(old in d)=0 then raise exception 'get_track_share patch marker missing'; end if;
  d:=replace(d,old,new);
  execute d;

  d:=pg_get_functiondef('public.clone_track_items_v4(uuid,uuid)'::regprocedure);
  old:=$needle$  end loop;
  return v_map;$needle$;
  new:=$replacement$  end loop;
  insert into public.track_task_section_activity_refs(track_id,task_section_id,activity_id,position)
  select p_target,(v_map->>r.task_section_id::text)::uuid,(v_map->>r.activity_id::text)::uuid,r.position
  from public.track_task_section_activity_refs r where r.track_id=p_source;
  return v_map;$replacement$;
  if position(old in d)=0 then raise exception 'clone_track_items_v4 patch marker missing'; end if;
  d:=replace(d,old,new);
  execute d;

  d:=pg_get_functiondef('public.duplicate_track(uuid,text)'::regprocedure);
  d:=replace(d,$needle$v_source.visibility,'clone',4,1,'approved',$needle$,
    $replacement$v_source.visibility,'clone',v_source.schema_version,1,'approved',$replacement$);
  old:=$needle$  with item_map as materialized (
    select old_item.id old_id,new_item.id new_id
    from public.track_items old_item
    join public.track_items new_item
      on new_item.track_id=v_new and new_item.item_key=old_item.item_key
    where old_item.track_id=p_track
  )
  insert into public.rewards($needle$;
  new:=$replacement$  insert into public.track_task_section_activity_refs(track_id,task_section_id,activity_id,position)
  select v_new,new_section.id,new_activity.id,r.position
  from public.track_task_section_activity_refs r
  join public.track_items old_section on old_section.id=r.task_section_id
  join public.track_items new_section on new_section.track_id=v_new and new_section.item_key=old_section.item_key
  join public.track_items old_activity on old_activity.id=r.activity_id
  join public.track_items new_activity on new_activity.track_id=v_new and new_activity.item_key=old_activity.item_key
  where r.track_id=p_track;

  with item_map as materialized (
    select old_item.id old_id,new_item.id new_id
    from public.track_items old_item
    join public.track_items new_item
      on new_item.track_id=v_new and new_item.item_key=old_item.item_key
    where old_item.track_id=p_track
  )
  insert into public.rewards($replacement$;
  if position(old in d)=0 then raise exception 'duplicate_track patch marker missing'; end if;
  d:=replace(d,old,new);
  execute d;

  d:=pg_get_functiondef('public.import_track_from_share(text)'::regprocedure);
  d:=replace(d,$needle$not in (2,3)$needle$,$replacement$not in (2,3,4,7)$replacement$);
  old:=$needle$  end loop;

  if v_special then$needle$;
  new:=$replacement$  end loop;

  insert into public.track_task_section_activity_refs(track_id,task_section_id,activity_id,position)
  select v_new_track,(v_id_map->>r.task_section_id::text)::uuid,(v_id_map->>r.activity_id::text)::uuid,r.position
  from public.track_task_section_activity_refs r where r.track_id=v_source.id;

  if v_special then$replacement$;
  if position(old in d)=0 then raise exception 'import_track_from_share patch marker missing'; end if;
  d:=replace(d,old,new);
  execute d;
end;
$$;

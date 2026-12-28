-- V7 pending/rejected submission lifecycle compatibility.

do $$
declare d text; old text; new text;
begin
  d:=pg_get_functiondef('public.get_my_ai_submission_v3(uuid)'::regprocedure);
  d:=replace(d,$needle$schema_version=3$needle$,$replacement$schema_version in (3,4,7)$replacement$);
  d:=replace(d,$needle$sec.item_type='section'$needle$,$replacement$sec.item_type in ('section','main_section')$replacement$);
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
          where r.track_id=p_track_id and r.task_section_id=ts.id
        ),'[]'::jsonb)
      ) order by ts.position,ts.created_at,ts.id)
      from public.track_items ts
      where ts.track_id=p_track_id and ts.parent_item_id=m.id and ts.item_type='task_section'
    ),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb)$replacement$;
  if position(old in d)=0 then raise exception 'get_my_ai_submission_v3 taskSections marker missing'; end if;
  d:=replace(d,old,new);
  d:=replace(d,$needle$'promptVersion','3.0.0'$needle$,
    $replacement$'promptVersion',case when v_track.schema_version=7 then '7.0' else '3.0.0' end$replacement$);
  execute d;

  d:=pg_get_functiondef('public.list_my_ai_submissions()'::regprocedure);
  d:=replace(d,$needle$lt.schema_version=3$needle$,$replacement$lt.schema_version in (3,4,7)$replacement$);
  execute d;

  d:=pg_get_functiondef('public.delete_my_ai_submission(uuid)'::regprocedure);
  d:=replace(d,$needle$schema_version=3$needle$,$replacement$schema_version in (3,4,7)$replacement$);
  execute d;

  d:=pg_get_functiondef('public.resubmit_ai_track_v3(uuid,jsonb)'::regprocedure);
  d:=replace(d,
    $needle$declare v_user uuid:=auth.uid(); v_owner uuid; v_status text;$needle$,
    $replacement$declare v_user uuid:=auth.uid(); v_owner uuid; v_status text; v_schema_version integer;$replacement$);
  d:=replace(d,
    $needle$select owner_id,approval_status into v_owner,v_status from public.learning_tracks
  where id=p_track_id and schema_version in (3,4) for update;$needle$,
    $replacement$select owner_id,approval_status,schema_version into v_owner,v_status,v_schema_version from public.learning_tracks
  where id=p_track_id and schema_version in (3,4,7) for update;$replacement$);
  d:=replace(d,
    $needle$  perform public.save_ai_track_v3(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=4,approval_status='pending',submitted_at=now(),$needle$,
    $replacement$  if v_schema_version=7 then
    perform public.save_ai_track_v7(p_track_id,p_curriculum);
  else
    perform public.save_ai_track_v3(p_track_id,p_curriculum);
  end if;
  update public.learning_tracks set schema_version=case when v_schema_version=7 then 7 else 4 end,approval_status='pending',submitted_at=now(),$replacement$);
  execute d;
end;
$$;

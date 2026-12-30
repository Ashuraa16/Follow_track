-- Follow Path curriculum V8: dynamic AI-defined learning-section views.
-- Additive compatibility layer. Existing V7 tracks and RPCs remain supported.

create or replace function public.validate_ai_curriculum_v8(p_curriculum jsonb)
returns void language plpgsql immutable set search_path=''
as $function$
declare v_legacy jsonb; v_module jsonb; v_section jsonb; v_activity_keys text[]; v_ref text; v_pos integer;
begin
  if jsonb_typeof(p_curriculum) is distinct from 'object'
     or p_curriculum->>'promptVersion' is distinct from '8.0'
     or jsonb_typeof(p_curriculum->'modules') is distinct from 'array'
     or jsonb_array_length(coalesce(p_curriculum->'modules','[]'::jsonb))=0 then
    raise exception using errcode='22023',message='Invalid V8 curriculum envelope.';
  end if;
  for v_module in select value from jsonb_array_elements(p_curriculum->'modules') loop
    if jsonb_typeof(v_module->'learningSections') is distinct from 'array' then
      raise exception using errcode='22023',message='Every module requires learningSections (an array, possibly empty).';
    end if;
    if jsonb_typeof(v_module->'sections') is distinct from 'array'
       or jsonb_array_length(v_module->'sections')<>1
       or lower(btrim(coalesce(v_module->'sections'->0->>'title',''))) <> 'main section' then
      raise exception using errcode='22023',message='Every module requires exactly one Main Section.';
    end if;
    v_activity_keys:=array[]::text[];
    for v_section in select value from jsonb_array_elements(v_module->'sections'->0->'topics') loop
      v_activity_keys:=array_append(v_activity_keys,v_section->>'key');
    end loop;
    v_pos:=0;
    for v_section in select value from jsonb_array_elements(v_module->'learningSections') loop
      if jsonb_typeof(v_section) is distinct from 'object'
        or coalesce(v_section->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
        or nullif(btrim(v_section->>'key'),'') is null
        or (v_section->>'key') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
        or nullif(btrim(v_section->>'title'),'') is null
        or jsonb_typeof(v_section->'summary') is distinct from 'string'
        or coalesce((v_section->>'position')::integer,-1)<>v_pos
        or coalesce((v_section->>'estimatedMinutes')::integer,-1)<0
        or jsonb_typeof(v_section->'activityKeys') is distinct from 'array'
        or jsonb_array_length(coalesce(v_section->'activityKeys','[]'::jsonb))=0 then
        raise exception using errcode='22023',message='Learning Section needs unique identity, title, summary, contiguous position, duration and activityKeys.';
      end if;
      for v_ref in select jsonb_array_elements_text(v_section->'activityKeys') loop
        if not (v_ref=any(v_activity_keys)) then
          raise exception using errcode='22023',message='Learning Section references an activity outside its module Main Section.';
        end if;
      end loop;
      if (select count(*) from jsonb_array_elements_text(v_section->'activityKeys'))
         <> (select count(distinct value) from jsonb_array_elements_text(v_section->'activityKeys')) then
        raise exception using errcode='22023',message='A Learning Section cannot reference the same activity more than once.';
      end if;
      v_pos:=v_pos+1;
    end loop;
  end loop;
  select jsonb_set(
    jsonb_set(p_curriculum,'{promptVersion}','"7.0"'::jsonb,true),
    '{modules}',
    coalesce(jsonb_agg(
      (m.value - 'learningSections') || jsonb_build_object('taskSections',coalesce(m.value->'learningSections','[]'::jsonb))
      order by m.ordinality
    ),'[]'::jsonb),
    true
  ) into v_legacy
  from jsonb_array_elements(p_curriculum->'modules') with ordinality m(value,ordinality);
  perform public.validate_ai_curriculum_v7(v_legacy);
end;
$function$;

create or replace function public.create_my_ai_track_v8(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_legacy jsonb; v_track uuid;
begin
  if auth.uid() is null or not public.is_account_active(auth.uid()) then
    raise exception using errcode='42501',message='An active signed-in account is required.';
  end if;
  perform public.validate_ai_curriculum_v8(p_curriculum);
  select jsonb_set(
    jsonb_set(p_curriculum,'{promptVersion}','"7.0"'::jsonb,true),
    '{modules}',
    coalesce(jsonb_agg((m.value - 'learningSections') || jsonb_build_object('taskSections',coalesce(m.value->'learningSections','[]'::jsonb)) order by m.ordinality),'[]'::jsonb),
    true
  ) into v_legacy from jsonb_array_elements(p_curriculum->'modules') with ordinality m(value,ordinality);
  v_track:=public.create_my_ai_track_v7(v_legacy);
  update public.learning_tracks set schema_version=8,
    curriculum_metadata=coalesce(curriculum_metadata,'{}'::jsonb)||jsonb_build_object('curriculumSchemaVersion',8,'promptVersion','8.0'),
    updated_at=now() where id=v_track and owner_id=auth.uid();
  return v_track;
end;
$function$;

create or replace function public.save_ai_track_v8(p_track_id uuid,p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_legacy jsonb; v_owner uuid;
begin
  if auth.uid() is null or not public.is_account_active(auth.uid()) then
    raise exception using errcode='42501',message='An active signed-in account is required.';
  end if;
  perform public.validate_ai_curriculum_v8(p_curriculum);
  select owner_id into v_owner from public.learning_tracks where id=p_track_id for update;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_owner is distinct from auth.uid() then perform public.assert_super_admin(); end if;
  select jsonb_set(
    jsonb_set(p_curriculum,'{promptVersion}','"7.0"'::jsonb,true),
    '{modules}',
    coalesce(jsonb_agg((m.value - 'learningSections') || jsonb_build_object('taskSections',coalesce(m.value->'learningSections','[]'::jsonb)) order by m.ordinality),'[]'::jsonb),
    true
  ) into v_legacy from jsonb_array_elements(p_curriculum->'modules') with ordinality m(value,ordinality);
  perform public.save_ai_track_v7(p_track_id,v_legacy);
  update public.learning_tracks set schema_version=8,
    curriculum_metadata=coalesce(curriculum_metadata,'{}'::jsonb)||jsonb_build_object('curriculumSchemaVersion',8,'promptVersion','8.0'),
    updated_at=now() where id=p_track_id;
  return p_track_id;
end;
$function$;

create or replace function public.export_track_v8(p_track uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_pack jsonb; v_modules jsonb;
begin
  v_pack:=public.export_track_v7(p_track);
  select coalesce(jsonb_agg(
    (m.value - 'taskSections') || jsonb_build_object('learningSections',coalesce(m.value->'taskSections','[]'::jsonb))
    order by m.ordinality
  ),'[]'::jsonb) into v_modules
  from jsonb_array_elements(coalesce(v_pack->'modules','[]'::jsonb)) with ordinality m(value,ordinality);
  v_pack:=jsonb_set(v_pack,'{modules}',v_modules,true);
  return jsonb_set(v_pack,'{schemaVersion}','8'::jsonb,true);
end;
$function$;

revoke all on function public.validate_ai_curriculum_v8(jsonb) from public,anon;
revoke all on function public.create_my_ai_track_v8(jsonb) from public,anon;
revoke all on function public.save_ai_track_v8(uuid,jsonb) from public,anon;
revoke all on function public.export_track_v8(uuid) from public,anon;
grant execute on function public.validate_ai_curriculum_v8(jsonb) to authenticated;
grant execute on function public.create_my_ai_track_v8(jsonb) to authenticated;
grant execute on function public.save_ai_track_v8(uuid,jsonb) to authenticated;
grant execute on function public.export_track_v8(uuid) to authenticated;

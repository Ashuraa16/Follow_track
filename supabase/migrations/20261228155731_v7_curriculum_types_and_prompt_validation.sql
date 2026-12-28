
create or replace function public.validate_ai_curriculum_sequence_v3(p_curriculum jsonb)
returns void language plpgsql immutable set search_path=''
as $function$
begin
  -- Every dependency must point backwards in the single canonical learning journey.
  -- Array order is authoritative; persisted positions mirror it.
  if exists (
    with nodes(item_key,sequence_rank) as (
      select m.value->>'key',(m.ordinality::numeric-1)*1000000000000
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value,ordinality)
      union all
      select s.value->>'key',(m.ordinality::numeric-1)*1000000000000+(s.ordinality::numeric-1)*1000000
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value,ordinality)
      cross join lateral jsonb_array_elements(m.value->'sections') with ordinality as s(value,ordinality)
      union all
      select t.value->>'key',(m.ordinality::numeric-1)*1000000000000+(s.ordinality::numeric-1)*1000000+(t.ordinality::numeric-1)
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value,ordinality)
      cross join lateral jsonb_array_elements(m.value->'sections') with ordinality as s(value,ordinality)
      cross join lateral jsonb_array_elements(s.value->'topics') with ordinality as t(value,ordinality)
    ),
    edges(source_key,dependency_key) as (
      select m.value->>'key',d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements_text(coalesce(m.value->'prerequisiteModuleKeys','[]'::jsonb)) as d(value)
      union all
      select s.value->>'key',d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements(m.value->'sections') as s(value)
      cross join lateral jsonb_array_elements_text(coalesce(s.value->'prerequisiteSectionKeys','[]'::jsonb)) as d(value)
      union all
      select t.value->>'key',d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements(m.value->'sections') as s(value)
      cross join lateral jsonb_array_elements(s.value->'topics') as t(value)
      cross join lateral jsonb_array_elements_text(coalesce(t.value->'dependsOnKeys','[]'::jsonb)) as d(value)
    )
    select 1 from edges e
    join nodes src on src.item_key=e.source_key
    join nodes dep on dep.item_key=e.dependency_key
    where dep.sequence_rank>=src.sequence_rank
  ) then
    raise exception using errcode='22023',
      message='Curriculum sequence is invalid: every prerequisite must appear before the activity that depends on it.';
  end if;
end;
$function$;

create or replace function public.create_my_ai_track_v4(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_track_id uuid;
begin
  perform public.validate_ai_curriculum_v3(p_curriculum);
  perform public.validate_ai_curriculum_sequence_v3(p_curriculum);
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
  perform public.validate_ai_curriculum_v3(p_curriculum);
  perform public.validate_ai_curriculum_sequence_v3(p_curriculum);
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
  perform public.validate_ai_curriculum_v3(p_curriculum);
  perform public.validate_ai_curriculum_sequence_v3(p_curriculum);
  v_result:=public.save_ai_track_v3(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=4,updated_at=now()
  where id=p_track_id and (owner_id=auth.uid() or public.is_super_admin());
  return v_result;
end;
$function$;

revoke all on function public.validate_ai_curriculum_sequence_v3(jsonb) from public,anon;
revoke all on function public.create_my_ai_track_v4(jsonb) from public,anon;
revoke all on function public.create_ai_track_v4(jsonb) from public,anon;
revoke all on function public.save_ai_track_v4(uuid,jsonb) from public,anon;
grant execute on function public.create_my_ai_track_v4(jsonb) to authenticated;
grant execute on function public.create_ai_track_v4(jsonb) to authenticated;
grant execute on function public.save_ai_track_v4(uuid,jsonb) to authenticated;

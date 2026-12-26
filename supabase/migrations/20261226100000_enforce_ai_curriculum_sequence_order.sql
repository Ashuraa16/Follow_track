-- Enforce a single canonical, prerequisite-safe AI curriculum sequence.
-- Array order is the source of truth; track_items.position persists that order.
-- This validator is called by validate_ai_curriculum_v3, which is used by both
-- create_my_ai_track_v3 and save_ai_track_v3.

create or replace function public.validate_ai_curriculum_sequence_v3(p_curriculum jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $function$
begin
  if exists (
    with nodes(item_key, sequence_rank) as (
      select m.value->>'key',
             (m.ordinality::numeric - 1) * 1000000000000
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value, ordinality)
      union all
      select s.value->>'key',
             (m.ordinality::numeric - 1) * 1000000000000
             + (s.ordinality::numeric - 1) * 1000000
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value, ordinality)
      cross join lateral jsonb_array_elements(m.value->'sections') with ordinality as s(value, ordinality)
      union all
      select t.value->>'key',
             (m.ordinality::numeric - 1) * 1000000000000
             + (s.ordinality::numeric - 1) * 1000000
             + (t.ordinality::numeric - 1)
      from jsonb_array_elements(p_curriculum->'modules') with ordinality as m(value, ordinality)
      cross join lateral jsonb_array_elements(m.value->'sections') with ordinality as s(value, ordinality)
      cross join lateral jsonb_array_elements(s.value->'topics') with ordinality as t(value, ordinality)
    ),
    edges(source_key, dependency_key) as (
      select m.value->>'key', d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements_text(coalesce(m.value->'prerequisiteModuleKeys','[]'::jsonb)) as d(value)
      union all
      select s.value->>'key', d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements(m.value->'sections') as s(value)
      cross join lateral jsonb_array_elements_text(coalesce(s.value->'prerequisiteSectionKeys','[]'::jsonb)) as d(value)
      union all
      select t.value->>'key', d.value
      from jsonb_array_elements(p_curriculum->'modules') as m(value)
      cross join lateral jsonb_array_elements(m.value->'sections') as s(value)
      cross join lateral jsonb_array_elements(s.value->'topics') as t(value)
      cross join lateral jsonb_array_elements_text(coalesce(t.value->'dependsOnKeys','[]'::jsonb)) as d(value)
    )
    select 1
    from edges e
    join nodes src on src.item_key = e.source_key
    join nodes dep on dep.item_key = e.dependency_key
    where dep.sequence_rank >= src.sequence_rank
  ) then
    raise exception using errcode='22023',
      message='Curriculum sequence is invalid: every prerequisite must appear before the activity that depends on it.';
  end if;
end;
$function$;

do $migration$
declare
  v_definition text;
  v_updated text;
begin
  v_definition := pg_catalog.pg_get_functiondef('public.validate_ai_curriculum_v3(jsonb)'::regprocedure);
  v_updated := pg_catalog.replace(
    v_definition,
    E'end;\n$function$',
    E'perform public.validate_ai_curriculum_sequence_v3(p_curriculum);\nend;\n$function$'
  );
  if v_updated = v_definition then
    raise exception 'Could not safely attach sequence validation to validate_ai_curriculum_v3.';
  end if;
  execute v_updated;
end;
$migration$;

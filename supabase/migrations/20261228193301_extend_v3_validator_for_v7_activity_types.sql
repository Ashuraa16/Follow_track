-- Extend the V3 validator's activity vocabulary for V7 curricula.
-- V7 keeps the curriculum payload at schemaVersion 3 while adding canonical activity types.

do $$
declare
  v_definition text;
  v_old text := $old$coalesce(topic->>'type','') not in ('lesson','concept','reading','video','exercise','drill','coding_task','research_task','project','quiz','reflection','simulation','field_practice','review','checkpoint','other')$old$;
  v_new text := $new$coalesce(topic->>'type','') not in ('topic','subtopic','lesson','concept','challenge','interview_question','question','exercise','drill','coding_task','project','simulation','research_task','checkpoint','reflection','practical_task','reading','video','quiz','field_practice','review','other')$new$;
begin
  v_definition := pg_get_functiondef('public.validate_ai_curriculum_v3(jsonb)'::regprocedure);
  if position(v_old in v_definition) = 0 then
    if position(v_new in v_definition) > 0 then return; end if;
    raise exception 'Could not locate the V3 activity type constraint to extend safely.';
  end if;
  v_definition := replace(v_definition,v_old,v_new);
  execute v_definition;
end;
$$;

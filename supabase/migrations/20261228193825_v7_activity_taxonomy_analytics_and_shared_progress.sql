-- Align V7 activity taxonomy across progress, analytics, export and shared views.
-- Reading/video are learning topics; quizzes are assessment/challenge activities.

do $$
declare d text;
begin
  d:=pg_get_functiondef('public.set_track_item_progress(uuid,uuid,text,integer,text,jsonb)'::regprocedure);
  d:=replace(d,
    $needle$v_item_type in ('topic','subtopic','lesson','concept','checkpoint')$needle$,
    $replacement$v_item_type in ('topic','subtopic','lesson','concept','reading','video','checkpoint')$replacement$);
  d:=replace(d,
    $needle$v_item_type in ('challenge','interview_question','question')$needle$,
    $replacement$v_item_type in ('challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$v_item_type in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$v_item_type in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,
    $needle$v_item_type not in ('topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$v_item_type not in ('topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.evaluate_achievements(uuid)'::regprocedure);
  d:=replace(d,$needle$i.item_type in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$i.item_type in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,$needle$i.item_type in ('challenge','interview_question','question')$needle$,
    $replacement$i.item_type in ('challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$i.item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$i.item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.export_track_v4(uuid)'::regprocedure);
  d:=replace(d,$needle$item_type in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$item_type in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,$needle$item_type in ('challenge','interview_question','question')$needle$,
    $replacement$item_type in ('challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.get_track_module_activities_v4(uuid,uuid,uuid)'::regprocedure);
  d:=replace(d,$needle$d.item_type in ('challenge','interview_question','question')$needle$,
    $replacement$d.item_type in ('challenge','interview_question','question','quiz')$replacement$);
  execute d;

  d:=pg_get_functiondef('public.get_track_share(text)'::regprocedure);
  d:=replace(d,
    $needle$a.value->>'itemType' in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$a.value->>'itemType' in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,
    $needle$a.value->>'itemType' in ('challenge','interview_question','question')$needle$,
    $replacement$a.value->>'itemType' in ('challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$a.value->>'itemType' not in ('topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$a.value->>'itemType' not in ('topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$i.item_type in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$i.item_type in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,
    $needle$i.item_type not in ('topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$i.item_type not in ('topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  execute d;
end;
$$;

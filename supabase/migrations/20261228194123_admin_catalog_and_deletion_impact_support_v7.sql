-- Admin catalog and deletion-impact functions must recognize canonical V7 tracks.

do $$
declare d text;
begin
  d:=pg_get_functiondef('public.admin_get_track_details_v4(uuid)'::regprocedure);
  d:=replace(d,$needle$lt.schema_version=4$needle$,$replacement$lt.schema_version in (4,7)$replacement$);
  d:=replace(d,$needle$Canonical V4 track not found.$needle$,$replacement$Canonical V4/V7 track not found.$replacement$);
  execute d;

  d:=pg_get_functiondef('public.admin_list_tracks(text,integer,integer)'::regprocedure);
  d:=replace(d,$needle$case when lt.schema_version=3 then$needle$,
    $replacement$case when lt.schema_version in (3,4,7) then$replacement$);
  execute d;

  d:=pg_get_functiondef('public.admin_get_track_deletion_impact(uuid)'::regprocedure);
  d:=replace(d,$needle$item_type in ('topic','subtopic','lesson','concept')$needle$,
    $replacement$item_type in ('topic','subtopic','lesson','concept','reading','video')$replacement$);
  d:=replace(d,$needle$item_type in ('challenge','interview_question','question')$needle$,
    $replacement$item_type in ('challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,
    $needle$item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question')$needle$,
    $replacement$item_type not in ('module','section','main_section','task_section','topic','subtopic','lesson','concept','reading','video','challenge','interview_question','question','quiz')$replacement$);
  d:=replace(d,$needle$item_type not in ('module','section')$needle$,
    $replacement$item_type not in ('module','section','main_section','task_section')$replacement$);
  execute d;
end;
$$;

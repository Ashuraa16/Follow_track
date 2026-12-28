-- Keep the content-addressed deduplication hash in sync after V7 edits.
do $$
declare d text;
begin
  d:=pg_get_functiondef('public.save_ai_track_v7(uuid,jsonb)'::regprocedure);
  d:=replace(d,
    $needle$  perform public.persist_ai_task_sections_v7(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=7,$needle$,
    $replacement$  perform public.persist_ai_task_sections_v7(p_track_id,p_curriculum);
  update public.learning_tracks set content_hash=private.track_import_sha256(p_curriculum),
    schema_version=7,$replacement$);
  if position('content_hash=private.track_import_sha256(p_curriculum)' in d)=0 then
    raise exception 'Could not add V7 content hash update.';
  end if;
  execute d;
end;
$$;

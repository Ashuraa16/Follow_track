-- Apply dependency-order validation to V7 create and save paths as well.
do $$
declare d text;
begin
  d:=pg_get_functiondef('public.create_my_ai_track_v7(jsonb)'::regprocedure);
  d:=replace(d,
    $needle$  perform public.validate_ai_curriculum_v7(p_curriculum);
  v_track_id:=public.create_my_ai_track_v3(p_curriculum);$needle$,
    $replacement$  perform public.validate_ai_curriculum_v7(p_curriculum);
  perform public.validate_ai_curriculum_sequence_v3(p_curriculum);
  v_track_id:=public.create_my_ai_track_v3(p_curriculum);$replacement$);
  if position('validate_ai_curriculum_sequence_v3(p_curriculum)' in d)=0 then
    raise exception 'Could not add V7 create sequence validation.';
  end if;
  execute d;

  d:=pg_get_functiondef('public.save_ai_track_v7(uuid,jsonb)'::regprocedure);
  d:=replace(d,
    $needle$  perform public.validate_ai_curriculum_v7(p_curriculum);
  select owner_id into v_owner$needle$,
    $replacement$  perform public.validate_ai_curriculum_v7(p_curriculum);
  perform public.validate_ai_curriculum_sequence_v3(p_curriculum);
  select owner_id into v_owner$replacement$);
  if position('validate_ai_curriculum_sequence_v3(p_curriculum)' in d)=0 then
    raise exception 'Could not add V7 save sequence validation.';
  end if;
  execute d;
end;
$$;

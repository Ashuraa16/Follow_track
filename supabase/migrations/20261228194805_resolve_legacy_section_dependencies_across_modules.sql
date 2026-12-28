-- Resolve section prerequisites across module boundaries during legacy V7 export.
do $$
declare d text;
begin
  d:=pg_get_functiondef('public.export_track_v7(uuid)'::regprocedure);
  d:=replace(d,
    $needle$        select s.id,s.item_key,s.dependencies
        from public.track_items s
        where s.track_id=p_track and s.parent_item_id=v_module_id
          and s.item_type in ('section','main_section')
        order by s.position,s.created_at,s.id$needle$,
    $replacement$        select s.id,s.item_key,s.dependencies
        from public.track_items s
        where s.track_id=p_track and s.item_type in ('section','main_section')
        order by s.track_id,s.parent_item_id,s.position,s.created_at,s.id$replacement$);
  if position('where s.track_id=p_track and s.item_type in (''section'',''main_section'')' in d)=0 then
    raise exception 'Could not expand V7 legacy section dependency map across modules.';
  end if;
  execute d;
end;
$$;

-- Preserve legacy section prerequisites when exposing old tracks as one V7 Main Section.
-- Each old section prerequisite becomes a dependency from the first activity in the
-- dependent section to the last activity in the prerequisite section.

do $$
declare d text; old text; new text;
begin
  d:=pg_get_functiondef('public.export_track_v7(uuid)'::regprocedure);
  d:=replace(d,
    $needle$  v_module_id uuid; v_index integer; v_length integer;$needle$,
    $replacement$  v_module_id uuid; v_index integer; v_length integer;
  v_section record; v_first_activity_id uuid; v_section_key_map jsonb;
  v_prereq_key text; v_prereq_activity_key text; v_activity_index integer;
  v_activity jsonb; v_deps jsonb; v_new_deps jsonb; v_dep jsonb;$replacement$);
  d:=replace(d,
    $needle$      v_module_id:=(v_module->>'id')::uuid;$needle$,
    $replacement$      v_module_id:=(v_module->>'id')::uuid;
      v_section_key_map:='{}'::jsonb;
      for v_section in
        select s.id,s.item_key,s.dependencies
        from public.track_items s
        where s.track_id=p_track and s.parent_item_id=v_module_id
          and s.item_type in ('section','main_section')
        order by s.position,s.created_at,s.id
      loop
        select a.item_key into v_prereq_activity_key
        from public.track_items a
        where a.track_id=p_track and a.parent_item_id=v_section.id
          and a.item_type not in ('module','section','main_section','task_section')
        order by a.position desc,a.created_at desc,a.id desc limit 1;
        if v_prereq_activity_key is not null then
          v_section_key_map:=v_section_key_map||jsonb_build_object(v_section.item_key,v_prereq_activity_key);
        end if;
      end loop;
      for v_section in
        select s.id,s.dependencies
        from public.track_items s
        where s.track_id=p_track and s.parent_item_id=v_module_id
          and s.item_type in ('section','main_section')
        order by s.position,s.created_at,s.id
      loop
        select a.id into v_first_activity_id
        from public.track_items a
        where a.track_id=p_track and a.parent_item_id=v_section.id
          and a.item_type not in ('module','section','main_section','task_section')
        order by a.position,a.created_at,a.id limit 1;
        if v_first_activity_id is not null then
          v_activity_index:=null;
          select (a.ordinality-1)::integer into v_activity_index
          from jsonb_array_elements(coalesce(v_module->'activities','[]'::jsonb))
            with ordinality as a(value,ordinality)
          where a.value->>'id'=v_first_activity_id::text limit 1;
          if v_activity_index is not null then
            v_activity:=v_module->'activities'->v_activity_index;
            v_deps:=coalesce(v_activity->'dependencies','[]'::jsonb);
            for v_prereq_key in
              select jsonb_array_elements_text(coalesce(v_section.dependencies,'[]'::jsonb))
            loop
              v_prereq_activity_key:=v_section_key_map->>v_prereq_key;
              if v_prereq_activity_key is not null and not (v_deps ? v_prereq_activity_key) then
                v_deps:=v_deps||to_jsonb(v_prereq_activity_key);
              end if;
            end loop;
            v_activity:=jsonb_set(v_activity,'{dependencies}',v_deps,true);
            v_module:=jsonb_set(v_module,ARRAY['activities',v_activity_index::text],v_activity,true);
          end if;
        end if;
      end loop;
      for v_activity_index in 0..jsonb_array_length(coalesce(v_module->'activities','[]'::jsonb))-1 loop
        v_activity:=v_module->'activities'->v_activity_index;
        v_deps:=coalesce(v_activity->'dependencies','[]'::jsonb);
        v_new_deps:='[]'::jsonb;
        for v_dep in select value from jsonb_array_elements(v_deps) loop
          v_prereq_key:=v_dep#>>'{}';
          v_prereq_activity_key:=v_section_key_map->>v_prereq_key;
          if v_prereq_activity_key is not null then
            if not (v_new_deps ? v_prereq_activity_key) then
              v_new_deps:=v_new_deps||to_jsonb(v_prereq_activity_key);
            end if;
          elsif not (v_new_deps ? v_prereq_key) then
            v_new_deps:=v_new_deps||v_dep;
          end if;
        end loop;
        v_activity:=jsonb_set(v_activity,'{dependencies}',v_new_deps,true);
        v_module:=jsonb_set(v_module,ARRAY['activities',v_activity_index::text],v_activity,true);
      end loop;$replacement$);
  d:=replace(d,
    $needle$'summary',s.description,
          'position',s.position,'estimatedMinutes',s.estimated_minutes,'activities',coalesce(v_module->'activities','[]'::jsonb)$needle$,
    $replacement$'summary',coalesce((select string_agg(nullif(s2.description,''),E'\n' order by s2.position) from public.track_items s2 where s2.track_id=p_track and s2.parent_item_id=v_module_id and s2.item_type='section'),s.description),
          'position',0,'estimatedMinutes',(select coalesce(sum(s2.estimated_minutes),0) from public.track_items s2 where s2.track_id=p_track and s2.parent_item_id=v_module_id and s2.item_type='section'),
          'activities',coalesce(v_module->'activities','[]'::jsonb)$replacement$);
  if position('v_section_key_map' in d)=0 or position('v_new_deps' in d)=0 then
    raise exception 'Could not install legacy section dependency translation in export_track_v7.';
  end if;
  execute d;
end;
$$;

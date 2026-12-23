create or replace function public.create_ai_track_v2(p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_track_id uuid;
  v_module jsonb;
  v_item jsonb;
  v_module_id uuid;
  v_owner_name text;
  v_position integer := 0;
  v_special boolean := false;
begin
  if v_user_id is null then raise exception using errcode='42501', message='Authentication required'; end if;
  if not public.is_account_active(v_user_id) then raise exception using errcode='42501', message='Your account is not active'; end if;
  if jsonb_typeof(p_curriculum) <> 'object'
     or p_curriculum->>'format' <> 'follow-track-curriculum'
     or (p_curriculum->>'schemaVersion')::integer <> 2
     or jsonb_typeof(p_curriculum->'modules') <> 'array'
     or jsonb_array_length(p_curriculum->'modules') = 0 then
    raise exception using errcode='22023', message='Invalid v2 curriculum payload';
  end if;
  v_special := public.is_special_user(v_user_id);
  select coalesce(display_name,'Learner') into v_owner_name from public.profiles where id=v_user_id;
  insert into public.learning_tracks (owner_id,name,subtitle,description,owner_display_name,visibility,source,schema_version,content_version,approval_status,submitted_at,reviewed_at,review_note)
  values (v_user_id,left(coalesce(p_curriculum#>>'{track,name}','Learning track'),100),left(coalesce(p_curriculum#>>'{track,subtitle}',''),160),coalesce(p_curriculum#>>'{track,description}',''),coalesce(v_owner_name,'Learner'),'private','ai_generated',2,1,case when v_special then 'approved' else 'pending' end,now(),case when v_special then now() else null end,case when v_special then 'Automatically approved for a Special User.' else null end)
  returning id into v_track_id;
  if v_special then
    insert into public.user_tracks(user_id,track_id,role,enrolled_at) values(v_user_id,v_track_id,'owner',now()) on conflict(user_id,track_id) do nothing;
    insert into public.track_progress(user_id,track_id) values(v_user_id,v_track_id) on conflict(user_id,track_id) do nothing;
  end if;
  for v_module in select value from jsonb_array_elements(p_curriculum->'modules') loop
    v_module_id := (v_module->>'id')::uuid;
    insert into public.track_items (id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
    values (v_module_id,v_track_id,null,v_module->>'key','module',left(coalesce(v_module->>'title','Untitled section'),200),coalesce(v_module->>'summary',''),v_position,greatest(0,coalesce((v_module->>'estimatedMinutes')::integer,0)),true,'[]'::jsonb,'{}'::jsonb,'[]'::jsonb,coalesce(v_module->'prerequisiteModuleKeys','[]'::jsonb));
    v_position := v_position + 1;
    for v_item in select value from jsonb_array_elements(coalesce(v_module->'items','[]'::jsonb)) loop
      insert into public.track_items (id,track_id,parent_item_id,item_key,item_type,title,description,position,estimated_minutes,is_required,completion_criteria,content,resources,dependencies)
      values ((v_item->>'id')::uuid,v_track_id,v_module_id,v_item->>'key',v_item->>'type',left(coalesce(v_item->>'title','Untitled activity'),200),coalesce(v_item->>'description',''),greatest(0,coalesce((v_item->>'position')::integer,0)),greatest(0,coalesce((v_item->>'estimatedMinutes')::integer,0)),coalesce((v_item->>'required')::boolean,true),coalesce(v_item->'completionCriteria','[]'::jsonb),coalesce(v_item->'content','{}'::jsonb),coalesce(v_item->'resources','[]'::jsonb),coalesce(v_item->'dependsOnKeys','[]'::jsonb));
    end loop;
  end loop;
  return v_track_id;
end;
$$;
revoke all on function public.create_ai_track_v2(jsonb) from public, anon;
grant execute on function public.create_ai_track_v2(jsonb) to authenticated;

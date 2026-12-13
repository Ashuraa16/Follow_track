begin;
create or replace function public.admin_import_learningquest_v1(p_pack jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_track uuid; v_after jsonb;
begin
  perform public.assert_super_admin();
  if p_pack is null or p_pack->>'format'<>'learning-quest-content' or coalesce((p_pack->>'schemaVersion')::integer,0)<>1
     or jsonb_typeof(p_pack->'modules')<>'array' or jsonb_array_length(p_pack->'modules')=0 then
    raise exception using errcode='22023',message='A valid learning-quest-content file with at least one module is required.';
  end if;
  v_track:=public.import_learningquest_v1(p_pack);
  if jsonb_typeof(p_pack->'rewards')='array' and jsonb_array_length(p_pack->'rewards')>0 then
    perform public.sync_track_rewards(v_track,p_pack->'rewards');
  end if;
  update public.learning_tracks set approval_status='approved',submitted_at=null,reviewed_at=pg_catalog.now(),reviewed_by=auth.uid(),
    review_note=null,source='admin_import',updated_at=pg_catalog.now() where id=v_track;
  select to_jsonb(lt) into v_after from public.learning_tracks lt where lt.id=v_track;
  insert into public.admin_audit_logs(actor_id,action,target_track_id,target_type,target_id,"after",metadata)
    values(auth.uid(),'track_imported_by_admin',v_track,'track',v_track::text,v_after,
      jsonb_build_object('source','admin_import','reward_count',case when jsonb_typeof(p_pack->'rewards')='array' then jsonb_array_length(p_pack->'rewards') else 0 end));
  return v_track;
end;
$function$;

create or replace function public.admin_list_tracks(p_search text default null,p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_search text:=nullif(pg_catalog.btrim(p_search),''); v_limit integer:=greatest(1,least(coalesce(p_limit,50),100));
  v_offset integer:=greatest(coalesce(p_offset,0),0); v_total bigint; v_items jsonb;
begin
  perform public.assert_super_admin();
  select count(*) into v_total from public.learning_tracks lt
    where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%';
  select coalesce(jsonb_agg(to_jsonb(t) order by t.position,t.created_at desc),'[]'::jsonb) into v_items
  from (
    select lt.id,lt.owner_id,lt.owner_display_name,lt.name,lt.subtitle,lt.description,lt.visibility,lt.source,lt.position,
      lt.archived_at,lt.content_version,lt.created_at,lt.updated_at,lt.approval_status,lt.submitted_at,lt.reviewed_at,lt.review_note,
      (select count(*) from public.user_tracks ut where ut.track_id=lt.id and ut.archived_at is null and ut.admin_removed_at is null) as enrollment_count,
      (select count(*) from public.track_modules m where m.track_id=lt.id) as module_count
    from public.learning_tracks lt
    where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%'
    order by lt.position,lt.created_at desc limit v_limit offset v_offset
  ) t;
  return jsonb_build_object('total',v_total,'items',v_items,'limit',v_limit,'offset',v_offset);
end;
$function$;
notify pgrst,'reload schema';
commit;
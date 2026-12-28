-- Preserve the admin import endpoint while allowing V7 curriculum packs.
create or replace function public.admin_import_ai_track_v4(p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare v_track uuid; v_after jsonb; v_storage_schema integer;
begin
  perform public.assert_super_admin();
  if p_curriculum->>'promptVersion'='7.0' then
    v_track:=public.create_my_ai_track_v7(p_curriculum);
    v_storage_schema:=7;
  else
    v_track:=public.create_ai_track_v4(p_curriculum);
    v_storage_schema:=4;
  end if;
  update public.learning_tracks set schema_version=v_storage_schema,approval_status='approved',
    submitted_at=null,reviewed_at=now(),reviewed_by=auth.uid(),
    review_note=null,source='admin_import',updated_at=now()
  where id=v_track;
  select to_jsonb(lt) into v_after from public.learning_tracks lt where lt.id=v_track;
  insert into public.admin_audit_logs(actor_id,action,target_track_id,target_type,target_id,"after",metadata)
  values(auth.uid(),'track_imported_by_admin',v_track,'track',v_track::text,v_after,
    jsonb_build_object('source','admin_import','storage_schema',v_storage_schema));
  return v_track;
end;
$function$;

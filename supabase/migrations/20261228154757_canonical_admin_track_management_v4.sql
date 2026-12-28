
create or replace function public.admin_get_track_details_v4(p_track uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_track jsonb; v_curriculum jsonb;
begin
  perform public.assert_super_admin();
  select to_jsonb(lt) into v_track from public.learning_tracks lt
  where lt.id=p_track and lt.schema_version=4;
  if v_track is null then raise exception using errcode='P0002',message='Canonical V4 track not found.'; end if;
  v_curriculum:=public.admin_get_ai_track_v3(p_track);
  return jsonb_build_object('track',v_track,'curriculum',v_curriculum);
end;
$function$;

create or replace function public.admin_import_ai_track_v4(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_track uuid; v_after jsonb;
begin
  perform public.assert_super_admin();
  v_track:=public.create_ai_track_v4(p_curriculum);
  update public.learning_tracks set schema_version=4,approval_status='approved',
    submitted_at=null,reviewed_at=now(),reviewed_by=auth.uid(),
    review_note=null,source='admin_import',updated_at=now()
  where id=v_track;
  select to_jsonb(lt) into v_after from public.learning_tracks lt where lt.id=v_track;
  insert into public.admin_audit_logs(actor_id,action,target_track_id,target_type,target_id,"after",metadata)
  values(auth.uid(),'track_imported_by_admin',v_track,'track',v_track::text,v_after,
    jsonb_build_object('source','admin_import','storage_schema',4));
  return v_track;
end;
$function$;

revoke all on function public.admin_get_track_details_v4(uuid) from public,anon;
revoke all on function public.admin_import_ai_track_v4(jsonb) from public,anon;
grant execute on function public.admin_get_track_details_v4(uuid) to authenticated;
grant execute on function public.admin_import_ai_track_v4(jsonb) to authenticated;

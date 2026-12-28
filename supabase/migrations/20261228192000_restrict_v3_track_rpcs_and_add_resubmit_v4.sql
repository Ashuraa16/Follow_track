
create or replace function public.resubmit_ai_track_v4(p_track_id uuid,p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_owner uuid; v_status text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  select owner_id,approval_status into v_owner,v_status
  from public.learning_tracks where id=p_track_id and schema_version=4 for update;
  if not found then raise exception using errcode='P0002',message='Canonical V4 submission not found.'; end if;
  if v_owner is distinct from v_user then raise exception using errcode='42501',message='Track access denied.'; end if;
  if v_status<>'rejected' then raise exception using errcode='55000',message='Only a rejected submission can be resubmitted.'; end if;
  perform public.save_ai_track_v4(p_track_id,p_curriculum);
  update public.learning_tracks set schema_version=4,approval_status='pending',submitted_at=now(),
    reviewed_at=null,reviewed_by=null,review_note=null,updated_at=now()
  where id=p_track_id;
  return p_track_id;
end;
$function$;
revoke all on function public.resubmit_ai_track_v4(uuid,jsonb) from public,anon;
grant execute on function public.resubmit_ai_track_v4(uuid,jsonb) to authenticated;

revoke all on function public.create_my_ai_track_v3(jsonb) from public,anon,authenticated;
revoke all on function public.create_ai_track_v3(jsonb) from public,anon,authenticated;
revoke all on function public.save_ai_track_v3(uuid,jsonb) from public,anon,authenticated;
revoke all on function public.resubmit_ai_track_v3(uuid,jsonb) from public,anon,authenticated;

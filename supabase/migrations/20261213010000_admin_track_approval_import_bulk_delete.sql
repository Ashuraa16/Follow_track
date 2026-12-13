begin;
alter table public.learning_tracks
  add column if not exists approval_status text not null default 'approved',
  add column if not exists submitted_at timestamptz,
  add column if not exists reviewed_at timestamptz,
  add column if not exists reviewed_by uuid references public.profiles(id) on delete set null,
  add column if not exists review_note text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname='learning_tracks_approval_status_check' and conrelid='public.learning_tracks'::regclass) then
    alter table public.learning_tracks add constraint learning_tracks_approval_status_check check (approval_status in ('pending','approved','rejected'));
  end if;
end $$;
create index if not exists learning_tracks_pending_review_idx on public.learning_tracks(submitted_at desc) where approval_status='pending' and archived_at is null;
update public.learning_tracks lt set approval_status='pending', submitted_at=coalesce(lt.submitted_at,lt.created_at)
 where lt.source='ai_import' and lt.archived_at is null
   and not exists(select 1 from public.user_tracks ut where ut.track_id=lt.id and ut.archived_at is null and ut.admin_removed_at is null)
   and not exists(select 1 from public.user_roles ur where ur.user_id=lt.owner_id and ur.role='super_admin');

create or replace function public.submit_learningquest_v1(p_pack jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_track uuid; v_was_member boolean:=false; v_track_key text;
begin
  if v_user is null then raise exception using errcode='42501',message='Sign in before submitting a track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  if p_pack is null or jsonb_typeof(p_pack->'track')<>'object' then raise exception using errcode='22023',message='A valid learning track is required.'; end if;
  v_track_key:=md5(jsonb_build_object('name',btrim(p_pack->'track'->>'name'),'modules',coalesce(p_pack->'modules','[]'::jsonb))::text);
  select exists(select 1 from public.learning_tracks lt join public.user_tracks ut on ut.track_id=lt.id and ut.user_id=v_user
    where lt.owner_id=v_user and lt.import_key=v_track_key and ut.admin_removed_at is null and ut.archived_at is null) into v_was_member;
  v_track:=public.import_learningquest_v1(p_pack);
  if not v_was_member then
    delete from public.track_progress where user_id=v_user and track_id=v_track;
    delete from public.user_tracks where user_id=v_user and track_id=v_track;
    update public.profiles set active_track_id=null,updated_at=pg_catalog.now() where id=v_user and active_track_id=v_track;
    update public.learning_tracks set approval_status='pending',submitted_at=pg_catalog.now(),reviewed_at=null,reviewed_by=null,review_note=null,updated_at=pg_catalog.now()
      where id=v_track and owner_id=v_user;
  end if;
  return v_track;
end;
$function$;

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
  update public.learning_tracks set approval_status='approved',submitted_at=null,reviewed_at=pg_catalog.now(),reviewed_by=auth.uid(),
    review_note=null,source='admin_import',updated_at=pg_catalog.now() where id=v_track;
  select to_jsonb(lt) into v_after from public.learning_tracks lt where lt.id=v_track;
  insert into public.admin_audit_logs(actor_id,action,target_track_id,target_type,target_id,"after",metadata)
    values(auth.uid(),'track_imported_by_admin',v_track,'track',v_track::text,v_after,jsonb_build_object('source','admin_import'));
  return v_track;
end;
$function$;

create or replace function public.admin_list_pending_tracks(p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_limit integer:=greatest(1,least(coalesce(p_limit,50),100)); v_offset integer:=greatest(coalesce(p_offset,0),0); v_total bigint; v_items jsonb;
begin
  perform public.assert_super_admin();
  select count(*) into v_total from public.learning_tracks lt where lt.approval_status='pending' and lt.archived_at is null;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.submitted_at asc nulls first),'[]'::jsonb) into v_items from (
    select lt.id,lt.owner_id,lt.owner_display_name,lt.name,lt.subtitle,lt.description,lt.source,lt.submitted_at,lt.created_at,
      (select count(*) from public.track_modules m where m.track_id=lt.id) as module_count,
      (select count(*) from public.track_topics t where t.track_id=lt.id) as topic_count
    from public.learning_tracks lt where lt.approval_status='pending' and lt.archived_at is null
    order by lt.submitted_at asc nulls first limit v_limit offset v_offset
  ) t;
  return jsonb_build_object('total',v_total,'items',v_items,'limit',v_limit,'offset',v_offset);
end;
$function$;

create or replace function public.admin_review_track(p_track uuid,p_action text,p_reason text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_track public.learning_tracks%rowtype; v_membership jsonb; v_note text:=nullif(pg_catalog.btrim(p_reason),'');
begin
  perform public.assert_super_admin();
  if p_track is null or p_action not in ('approve','reject') then raise exception using errcode='22023',message='Choose a track and approve or reject action.'; end if;
  select * into v_track from public.learning_tracks where id=p_track and archived_at is null for update;
  if not found then raise exception using errcode='P0002',message='Pending track not found.'; end if;
  if v_track.approval_status<>'pending' then raise exception using errcode='55000',message='This track has already been reviewed.'; end if;
  if p_action='approve' then
    update public.learning_tracks set approval_status='approved',reviewed_at=pg_catalog.now(),reviewed_by=auth.uid(),review_note=v_note,updated_at=pg_catalog.now() where id=p_track;
    v_membership:=public.admin_link_user_track(v_track.owner_id,p_track);
  else
    update public.learning_tracks set approval_status='rejected',reviewed_at=pg_catalog.now(),reviewed_by=auth.uid(),review_note=v_note,updated_at=pg_catalog.now() where id=p_track;
    insert into public.user_notifications(user_id,notification_type,title,message,metadata)
    values(v_track.owner_id,'track_rejected','Track submission was not approved',
      'Your track "'||v_track.name||'" was not approved. Review the administrator feedback and submit an updated version if needed.',
      jsonb_build_object('track_id',p_track,'track_name',v_track.name,'reason',v_note));
  end if;
  insert into public.admin_audit_logs(actor_id,action,target_track_id,target_type,target_id,"before","after",metadata)
  values(auth.uid(),case when p_action='approve' then 'track_approved' else 'track_rejected' end,p_track,'track',p_track::text,
    jsonb_build_object('approval_status','pending'),
    jsonb_build_object('approval_status',case when p_action='approve' then 'approved' else 'rejected' end,'review_note',v_note),
    jsonb_build_object('creator_id',v_track.owner_id));
  return jsonb_build_object('track_id',p_track,'approval_status',case when p_action='approve' then 'approved' else 'rejected' end,
    'creator_id',v_track.owner_id,'membership',v_membership);
end;
$function$;

create or replace function public.admin_bulk_delete_tracks(p_tracks uuid[])
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_track uuid; v_name text; v_count integer; v_unique integer; v_results jsonb:='[]'::jsonb;
begin
  perform public.assert_super_admin();
  v_count:=coalesce(cardinality(p_tracks),0);
  if v_count=0 then raise exception using errcode='22023',message='Select at least one track.'; end if;
  if v_count>50 then raise exception using errcode='22023',message='Delete no more than 50 tracks per batch.'; end if;
  select count(distinct x)::integer into v_unique from unnest(p_tracks) as u(x) where x is not null;
  if v_unique<>v_count then raise exception using errcode='22023',message='The selected track list contains an empty or duplicate ID.'; end if;
  for v_track in select x from unnest(p_tracks) as u(x) order by x loop
    select name into v_name from public.learning_tracks where id=v_track for update;
    if not found then raise exception using errcode='P0002',message='One of the selected tracks no longer exists. Refresh and try again.'; end if;
    perform public.admin_delete_track(v_track,v_name);
    v_results:=v_results||jsonb_build_array(jsonb_build_object('track_id',v_track,'name',v_name));
  end loop;
  return jsonb_build_object('deleted_count',v_count,'deleted',v_results);
end;
$function$;

revoke all on function public.admin_import_learningquest_v1(jsonb) from public,anon;
revoke all on function public.admin_list_pending_tracks(integer,integer) from public,anon;
revoke all on function public.admin_review_track(uuid,text,text) from public,anon;
revoke all on function public.admin_bulk_delete_tracks(uuid[]) from public,anon;
grant execute on function public.admin_import_learningquest_v1(jsonb) to authenticated;
grant execute on function public.admin_list_pending_tracks(integer,integer) to authenticated;
grant execute on function public.admin_review_track(uuid,text,text) to authenticated;
grant execute on function public.admin_bulk_delete_tracks(uuid[]) to authenticated;
notify pgrst,'reload schema';
commit;
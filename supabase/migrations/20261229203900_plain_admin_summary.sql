-- Approval policy: first two active owned tracks are free for standard users.
-- The third and subsequent new tracks require Super Admin review.
-- Special Users and Super Admins are exempt. Duplicate retries preserve prior approval state.
create or replace function public.create_my_ai_track_v3(p_curriculum jsonb)
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare
  v_user_id uuid:=auth.uid(); v_track_id uuid; v_owner_name text; v_content_hash text;
  v_admin_removed_at timestamptz; v_is_super_admin boolean:=false; v_is_special_user boolean:=false;
  v_owned_track_count integer:=0; v_approval_status text:='approved';
begin
  if v_user_id is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_account_active(v_user_id) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  if jsonb_typeof(p_curriculum) is distinct from 'object'
     or p_curriculum->>'format' is distinct from 'follow-track-curriculum'
     or p_curriculum->>'schemaVersion' is distinct from '3'
     or jsonb_typeof(p_curriculum->'modules') is distinct from 'array'
     or jsonb_array_length(coalesce(p_curriculum->'modules','[]'::jsonb))=0 then
    raise exception using errcode='22023',message='Invalid V3 curriculum payload.';
  end if;
  perform public.validate_ai_curriculum_v3(p_curriculum);
  v_content_hash:=private.track_import_sha256(p_curriculum);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user_id::text||':'||v_content_hash,0));
  select exists(select 1 from public.user_roles where user_id=v_user_id and role='super_admin') into v_is_super_admin;
  select coalesce((select special_user from public.user_capabilities where user_id=v_user_id),false) into v_is_special_user;
  select count(*)::integer into v_owned_track_count from public.learning_tracks where owner_id=v_user_id and archived_at is null;
  if not v_is_super_admin and not v_is_special_user and v_owned_track_count>=2 then v_approval_status:='pending'; end if;

  select lt.id,ut.admin_removed_at into v_track_id,v_admin_removed_at
    from public.learning_tracks lt left join public.user_tracks ut on ut.track_id=lt.id and ut.user_id=v_user_id
   where lt.owner_id=v_user_id and lt.content_hash=v_content_hash
   order by lt.created_at desc limit 1 for update of lt;
  if v_track_id is not null and v_admin_removed_at is not null then
    raise exception using errcode='42501',message='This track was removed by an administrator and cannot be re-added.';
  end if;

  if v_track_id is null then
    select coalesce(p.display_name,'Learner') into v_owner_name from public.profiles p where p.id=v_user_id;
    insert into public.learning_tracks(owner_id,name,subtitle,description,owner_display_name,visibility,source,schema_version,content_version,approval_status,submitted_at,reviewed_at,reviewed_by,review_note,content_hash)
    values(v_user_id,left(coalesce(p_curriculum#>>'{track,name}','Learning track'),100),left(coalesce(p_curriculum#>>'{track,subtitle}',''),160),coalesce(p_curriculum#>>'{track,description}',''),coalesce(v_owner_name,'Learner'),'private','ai_generated',3,0,v_approval_status,now(),case when v_approval_status='approved' then now() else null end,null,
      case when v_approval_status='approved' then 'Automatically approved: first two tracks, Special User, or Super Admin.' else 'Awaiting Super Admin approval: standard users receive two automatically approved tracks.' end,v_content_hash)
    returning id into v_track_id;
    perform public.save_ai_track_v3(v_track_id,p_curriculum);
  else
    update public.learning_tracks set updated_at=now() where id=v_track_id and owner_id=v_user_id;
  end if;
  insert into public.user_tracks(user_id,track_id,role,enrolled_at) values(v_user_id,v_track_id,'owner',now())
  on conflict(user_id,track_id) do update set role='owner',archived_at=null,admin_removed_at=null,admin_removed_by=null,admin_removed_reason=null;
  insert into public.track_progress(user_id,track_id) values(v_user_id,v_track_id) on conflict(user_id,track_id) do nothing;
  return v_track_id;
end;
$function$;
revoke all on function public.create_my_ai_track_v3(jsonb) from public,anon;
grant execute on function public.create_my_ai_track_v3(jsonb) to authenticated;

create or replace function public.admin_get_plain_summary()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_pending_tracks integer; v_pending_signups integer; v_summary text;
begin
  perform public.assert_super_admin();
  select count(*)::integer into v_pending_tracks from public.learning_tracks where approval_status='pending' and archived_at is null;
  select count(*)::integer into v_pending_signups from public.admin_notifications where event_type='signup_requested' and read_at is null;
  if v_pending_tracks=0 and v_pending_signups=0 then
    v_summary:='You are all caught up. No new account requests or learning tracks are waiting for approval.';
  else
    v_summary:='You have '||
      case when v_pending_signups=1 then '1 new account request' else v_pending_signups||' new account requests' end||
      ' and '||
      case when v_pending_tracks=1 then '1 learning track' else v_pending_tracks||' learning tracks' end||
      ' waiting for your review.';
  end if;
  return jsonb_build_object('pending_signups',v_pending_signups,'pending_tracks',v_pending_tracks,'summary',v_summary,'generated_at',now());
end;
$function$;
revoke all on function public.admin_get_plain_summary() from public,anon;
grant execute on function public.admin_get_plain_summary() to authenticated;

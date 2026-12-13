-- A shared-progress link may be created by any active track member, not only the original owner.
-- The recipient is enrolled against the same learning_tracks row; no duplicate track is created.
create or replace function public.get_shared_track_guest_pack(p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_track uuid; v_track_row public.learning_tracks%rowtype; v_modules jsonb; v_rewards jsonb; v_pack jsonb;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select sl.track_id into v_track from public.track_share_links sl
  join public.user_tracks share_member on share_member.user_id=sl.user_id and share_member.track_id=sl.track_id and share_member.archived_at is null
  join public.learning_tracks lt on lt.id=sl.track_id and lt.archived_at is null and lt.approval_status='approved'
  where sl.code=p_code and sl.is_active and sl.revoked_at is null limit 1;
  if v_track is null then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select * into v_track_row from public.learning_tracks where id=v_track;
  select coalesce(jsonb_agg(jsonb_build_object('number',m.position+1,'title',m.title,
    'topics',coalesce((select jsonb_agg(jsonb_build_object('title',root.title,'subtopics',coalesce((select jsonb_agg(child.title order by child.position,child.created_at,child.id) from public.track_topics child where child.parent_topic_id=root.id and child.track_id=v_track and child.module_id=m.id),'[]'::jsonb)) order by root.position,root.created_at,root.id) from public.track_topics root where root.module_id=m.id and root.track_id=v_track and root.parent_topic_id is null),'[]'::jsonb),
    'questions',coalesce((select jsonb_agg(q.body order by q.position,q.id) from public.interview_questions q where q.module_id=m.id and q.track_id=v_track),'[]'::jsonb),
    'tasks',coalesce((select jsonb_agg(pt.body order by pt.position,pt.id) from public.practice_tasks pt where pt.module_id=m.id and pt.track_id=v_track),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb) into v_modules from public.track_modules m where m.track_id=v_track;
  select coalesce(jsonb_agg(jsonb_build_object('id',r.id::text,'type',r.kind,'title',r.title,'description',r.description,'icon',r.icon,'triggerType',r.trigger_type,
    'triggerIndex',case when r.trigger_id is null then null else (select tm.position from public.track_modules tm where tm.id=r.trigger_id and tm.track_id=v_track) end,'reason',r.reason,'costLabel',r.cost_label) order by r.title,r.id),'[]'::jsonb)
    into v_rewards from public.rewards r where r.track_id=v_track and r.source='custom';
  v_pack:=jsonb_build_object('format','learning-quest-content','schemaVersion',1,'track',jsonb_build_object('ownerName',v_track_row.owner_display_name,'name',v_track_row.name,'subtitle',v_track_row.subtitle,'description',v_track_row.description),'modules',v_modules,'coding','[]'::jsonb,'machine','[]'::jsonb,'rewards',v_rewards);
  return jsonb_build_object('trackId',v_track,'pack',v_pack);
end;
$function$;
revoke all on function public.get_shared_track_guest_pack(text) from public;
grant execute on function public.get_shared_track_guest_pack(text) to anon,authenticated;

create or replace function public.import_track_from_share(p_code text)
returns uuid language plpgsql security definer set search_path = '' as $function$
declare v_user uuid:=auth.uid(); v_track uuid;
begin
  if v_user is null then raise exception using errcode='42501',message='Sign in to import this track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='An active account is required to import this track.'; end if;
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select sl.track_id into v_track from public.track_share_links sl
  join public.user_tracks share_member on share_member.user_id=sl.user_id and share_member.track_id=sl.track_id and share_member.archived_at is null
  join public.learning_tracks lt on lt.id=sl.track_id and lt.archived_at is null and lt.approval_status='approved'
  where sl.code=p_code and sl.is_active and sl.revoked_at is null limit 1 for share of sl;
  if v_track is null then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  insert into public.user_tracks as existing(user_id,track_id,role) values(v_user,v_track,'member')
  on conflict(user_id,track_id) do update set archived_at=null where existing.archived_at is not null;
  insert into public.track_progress(user_id,track_id) values(v_user,v_track) on conflict(user_id,track_id) do nothing;
  update public.profiles set active_track_id=v_track,updated_at=pg_catalog.now() where id=v_user;
  if not found then raise exception using errcode='23503',message='Your Follow Track profile is unavailable.'; end if;
  return v_track;
end;
$function$;
revoke all on function public.import_track_from_share(text) from public;
grant execute on function public.import_track_from_share(text) to authenticated;

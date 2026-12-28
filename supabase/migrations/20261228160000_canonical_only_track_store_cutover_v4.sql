
-- Complete the canonical-only V4 cutover.
-- Track content lives only in track_items; per-user learning progress lives only in track_item_progress.

-- Retire the old topic/module pointers from focus sessions. A session now points
-- to canonical track_items only.
drop function if exists public.start_focus_session(uuid);
drop function if exists public.start_focus_session(uuid,integer,text,uuid,uuid);
drop function if exists public.set_focus_session_context(uuid,uuid,uuid);
drop function if exists public.legacy_cancel_focus_session_20261227(uuid);
drop function if exists public.finish_focus_session(uuid);
drop function if exists public.finish_focus_session(uuid,integer);

update public.focus_sessions
set module_item_id=coalesce(module_item_id,module_id),
    activity_item_id=coalesce(activity_item_id,topic_id)
where (module_item_id is null and module_id is not null)
   or (activity_item_id is null and topic_id is not null);

alter table public.focus_sessions
  drop constraint if exists focus_sessions_topic_track_fkey,
  drop constraint if exists focus_sessions_module_track_fkey;
alter table public.focus_sessions rename column topics_completed to activities_completed;
alter table public.focus_sessions
  drop column if exists topic_id,
  drop column if exists module_id;

create or replace function public.start_focus_session_v4(
  p_track uuid,p_duration_seconds integer default 1800,p_title text default null,
  p_module_item uuid default null,p_activity_item uuid default null
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_row public.focus_sessions%rowtype;
  v_module_type text; v_activity_type text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_track_member(p_track) then raise exception using errcode='42501',message='Track access denied.'; end if;
  if p_duration_seconds is null or p_duration_seconds<1800 or p_duration_seconds>10800 then
    raise exception using errcode='22023',message='Session duration must be between 30 and 180 minutes.';
  end if;
  if p_module_item is not null then
    select item_type into v_module_type from public.track_items where id=p_module_item and track_id=p_track;
    if v_module_type is distinct from 'module' then
      raise exception using errcode='22023',message='Selected module does not belong to this track.';
    end if;
  end if;
  if p_activity_item is not null then
    select item_type into v_activity_type from public.track_items where id=p_activity_item and track_id=p_track;
    if not found or v_activity_type in ('module','section') then
      raise exception using errcode='22023',message='Selected activity does not belong to this track.';
    end if;
  end if;
  select s.* into v_row from public.focus_sessions s
  where s.user_id=v_user and s.track_id=p_track and s.status='active' limit 1;
  if found then return to_jsonb(v_row); end if;
  insert into public.focus_sessions(
    user_id,track_id,started_at,status,title,configured_duration_seconds,
    duration_seconds,module_item_id,activity_item_id,activities_completed
  ) values(v_user,p_track,now(),'active',nullif(btrim(coalesce(p_title,'')),''),
    p_duration_seconds,p_duration_seconds,p_module_item,p_activity_item,0)
  returning * into v_row;
  update public.track_progress set active_session_id=v_row.id,updated_at=now()
  where user_id=v_user and track_id=p_track;
  return to_jsonb(v_row);
end;
$function$;
revoke all on function public.start_focus_session_v4(uuid,integer,text,uuid,uuid) from public,anon;
grant execute on function public.start_focus_session_v4(uuid,integer,text,uuid,uuid) to authenticated;

create function public.finish_focus_session(p_session uuid,p_activities_completed integer default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_row public.focus_sessions%rowtype; v_elapsed integer;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  update public.focus_sessions s set
    ended_at=now(),
    duration_seconds=greatest(0,extract(epoch from(now()-s.started_at))::integer
      - coalesce(s.accumulated_paused_seconds,0)
      - case when s.paused_at is not null then extract(epoch from(now()-s.paused_at))::integer else 0 end),
    activities_completed=greatest(0,coalesce(p_activities_completed,s.activities_completed)),
    status='finished',paused_at=null
  where s.id=p_session and s.user_id=v_user and s.status='active'
  returning s.* into v_row;
  if not found then raise exception using errcode='P0002',message='Active session not found.'; end if;
  v_elapsed:=coalesce(v_row.duration_seconds,0);
  if v_elapsed>=60 then
    perform public.award_xp('session-xp:'||p_session::text,'focus_session_finished',
      least(30,greatest(10,(v_elapsed/1800)*10)),p_session,v_row.track_id);
    insert into public.learning_events(user_id,track_id,event_type,source_id,event_key,metadata)
    values(v_user,v_row.track_id,'focus_session_finished',p_session,'session-event:'||p_session::text,
      jsonb_build_object('activitiesCompleted',v_row.activities_completed))
    on conflict(user_id,event_key) do nothing;
    insert into public.user_activity_daily(user_id,track_id,day,study_seconds)
    values(v_user,v_row.track_id,current_date,v_elapsed)
    on conflict(user_id,track_id,day) do update
      set study_seconds=public.user_activity_daily.study_seconds+excluded.study_seconds;
  end if;
  update public.track_progress set active_session_id=null,updated_at=now()
  where user_id=v_user and track_id=v_row.track_id;
  return to_jsonb(v_row);
end;
$function$;
revoke all on function public.finish_focus_session(uuid,integer) from public,anon;
grant execute on function public.finish_focus_session(uuid,integer) to authenticated;


create or replace function public.ensure_track_rewards_v4(p_track uuid)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_count integer:=0;
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  select count(*)::integer into v_count from public.rewards
  where track_id=p_track and source<>'fallback';
  return v_count;
end;
$function$;
revoke all on function public.ensure_track_rewards_v4(uuid) from public,anon;
grant execute on function public.ensure_track_rewards_v4(uuid) to authenticated;
delete from public.rewards where source='fallback';

create or replace function public.duplicate_track(p_track uuid,p_idempotency_key text default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_source public.learning_tracks%rowtype; v_new uuid;
begin
  if v_user is null or not public.is_track_owner(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  if p_idempotency_key is not null then
    select source_id into v_new from public.learning_events
    where user_id=v_user and event_key='duplicate:'||p_idempotency_key;
    if found then return v_new; end if;
  end if;
  select * into v_source from public.learning_tracks where id=p_track and archived_at is null;
  if not found or v_source.schema_version<4 then
    raise exception using errcode='55000',message='Only canonical V4 tracks can be duplicated.';
  end if;

  insert into public.learning_tracks(
    owner_id,name,subtitle,description,owner_display_name,visibility,source,
    schema_version,content_version,approval_status,submitted_at,reviewed_at,
    review_note,curriculum_metadata
  ) values(
    v_user,v_source.name||' (Copy)',v_source.subtitle,v_source.description,
    v_source.owner_display_name,v_source.visibility,'clone',4,1,'approved',now(),now(),
    'Cloned from a canonical V4 track.',v_source.curriculum_metadata
  ) returning id into v_new;

  insert into public.user_tracks(user_id,track_id,role) values(v_user,v_new,'owner');
  insert into public.track_progress(user_id,track_id) values(v_user,v_new);

  with item_map as materialized (
    select id old_id,gen_random_uuid() new_id
    from public.track_items where track_id=p_track
  )
  insert into public.track_items(
    id,track_id,parent_item_id,item_key,item_type,title,description,position,
    estimated_minutes,is_required,completion_criteria,content,resources,dependencies
  )
  select current_map.new_id,v_new,parent_map.new_id,source.item_key,source.item_type,
    source.title,source.description,source.position,source.estimated_minutes,
    source.is_required,source.completion_criteria,source.content,source.resources,source.dependencies
  from public.track_items source
  join item_map current_map on current_map.old_id=source.id
  left join item_map parent_map on parent_map.old_id=source.parent_item_id
  where source.track_id=p_track;

  with item_map as materialized (
    select old_item.id old_id,new_item.id new_id
    from public.track_items old_item
    join public.track_items new_item
      on new_item.track_id=v_new and new_item.item_key=old_item.item_key
    where old_item.track_id=p_track
  )
  insert into public.rewards(
    track_id,trigger_type,trigger_id,title,description,icon,reason,kind,cost_label,source
  )
  select v_new,r.trigger_type,trigger_map.new_id,r.title,r.description,r.icon,r.reason,
    r.kind,r.cost_label,r.source
  from public.rewards r
  left join item_map trigger_map on trigger_map.old_id=r.trigger_id
  where r.track_id=p_track and r.source<>'fallback'
    and (r.trigger_id is null or trigger_map.new_id is not null);

  if p_idempotency_key is not null then
    insert into public.learning_events(user_id,track_id,event_type,source_id,event_key,metadata)
    values(v_user,v_new,'track_duplicated',v_new,'duplicate:'||p_idempotency_key,
      jsonb_build_object('sourceTrackId',p_track,'storageSchema',4))
    on conflict(user_id,event_key) do nothing;
  end if;
  update public.profiles set active_track_id=v_new,updated_at=now() where id=v_user;
  return v_new;
end;
$function$;
revoke all on function public.duplicate_track(uuid,text) from public,anon;
grant execute on function public.duplicate_track(uuid,text) to authenticated;

create or replace function public.remove_track_from_library(p_track uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_owner uuid; v_role text;
  v_progress integer:=0; v_sessions integer:=0; v_links integer:=0;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501',message='Sign in with an active account to remove a track.';
  end if;
  select owner_id into v_owner from public.learning_tracks
  where id=p_track and archived_at is null for update;
  if not found then raise exception using errcode='P0002',message='This track is not available.'; end if;
  select role into v_role from public.user_tracks
  where user_id=v_user and track_id=p_track and archived_at is null for update;
  if not found then raise exception using errcode='P0002',message='This track is not in your library.'; end if;

  delete from public.track_share_links where user_id=v_user and track_id=p_track;
  get diagnostics v_links=row_count;
  delete from public.track_item_progress p using public.track_items i
  where p.item_id=i.id and i.track_id=p_track and p.user_id=v_user;
  get diagnostics v_progress=row_count;
  delete from public.reward_claims where user_id=v_user and track_id=p_track;
  delete from public.user_activity_daily where user_id=v_user and track_id=p_track;
  delete from public.workspace_item_progress where user_id=v_user and track_id=p_track;
  delete from public.focus_sessions where user_id=v_user and track_id=p_track;
  get diagnostics v_sessions=row_count;
  delete from public.track_progress where user_id=v_user and track_id=p_track;
  update public.profiles set active_track_id=null,updated_at=now()
  where id=v_user and active_track_id=p_track;
  delete from public.user_tracks where user_id=v_user and track_id=p_track;

  return jsonb_build_object(
    'track_id',p_track,'removed',true,
    'is_owner',(v_owner=v_user or v_role='owner'),
    'membership_role',v_role,
    'deleted_progress',jsonb_build_object('canonical_activity_rows',v_progress,'sessions',v_sessions),
    'revoked_share_links',v_links,'shared_track_preserved',true
  );
end;
$function$;
revoke all on function public.remove_track_from_library(uuid) from public,anon;
grant execute on function public.remove_track_from_library(uuid) to authenticated;

create or replace function public.admin_delete_track(p_track uuid,p_confirmation text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_track public.learning_tracks%rowtype; v_members integer; v_rows bigint;
begin
  perform public.assert_super_admin();
  if p_track is null or nullif(btrim(p_confirmation),'') is null then
    raise exception using errcode='22023',message='Track deletion requires the track name.';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.track_membership.'||p_track::text,0)
  );
  select * into v_track from public.learning_tracks where id=p_track for update;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if btrim(p_confirmation) is distinct from btrim(v_track.name) then
    raise exception using errcode='22023',message='The track name confirmation does not match.';
  end if;

  select count(*)::integer into v_members from public.user_tracks where track_id=p_track;
  update public.profiles set active_track_id=null,updated_at=now() where active_track_id=p_track;
  delete from public.user_notifications
  where metadata->>'track_id'=p_track::text or metadata->>'deleted_track_id'=p_track::text;
  delete from public.track_share_links where track_id=p_track;
  delete from public.track_access_restrictions where track_id=p_track;
  delete from public.learning_events where track_id=p_track;
  delete from public.user_activity_daily where track_id=p_track;
  delete from public.track_item_progress where item_id in
    (select id from public.track_items where track_id=p_track);
  delete from public.track_progress where track_id=p_track;
  delete from public.reward_claims where track_id=p_track;
  delete from public.focus_sessions where track_id=p_track;
  delete from public.workspace_item_progress where track_id=p_track;
  delete from public.workspace_items where track_id=p_track;
  delete from public.workspace_sections where track_id=p_track;
  delete from public.rewards where track_id=p_track;
  delete from public.track_items where track_id=p_track;
  delete from public.user_tracks where track_id=p_track;

  perform set_config('follow_track.allow_track_audit_cleanup','on',true);
  delete from public.admin_audit_logs
  where target_track_id=p_track or (target_type='track' and target_id=p_track::text);
  perform set_config('follow_track.allow_track_audit_cleanup','off',true);

  delete from public.learning_tracks where id=p_track;
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception using errcode='P0002',message='Track was not deleted.'; end if;
  return jsonb_build_object('track_id',p_track,'deleted',
    jsonb_build_object('track',1,'memberships',v_members,'mode','permanent'));
end;
$function$;
revoke all on function public.admin_delete_track(uuid,text) from public,anon;
grant execute on function public.admin_delete_track(uuid,text) to authenticated;

create or replace view public.track_progress_summary as
select
  tp.user_id,
  i.track_id,
  tp0.expected_revision,
  count(*) filter(where i.item_type in ('topic','subtopic','lesson','concept') and tp.status='completed') as completed_topics,
  count(*) filter(where i.item_type in ('challenge','interview_question','question') and tp.status='completed') as practised_questions,
  count(*) filter(where i.item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question') and tp.status='completed') as completed_practical_tasks
from public.track_item_progress tp
join public.track_items i on i.id=tp.item_id
join public.track_progress tp0 on tp0.user_id=tp.user_id and tp0.track_id=i.track_id
group by tp.user_id,i.track_id,tp0.expected_revision;

-- Remove RPCs that read or write the old parallel content/progress model.
drop function if exists public.admin_get_track_details(uuid);
drop function if exists public.admin_save_track_content(uuid,jsonb);
drop function if exists public.admin_get_user_progress(uuid,uuid);
drop function if exists public.admin_set_user_progress(uuid,uuid,jsonb);
drop function if exists public.complete_interview_drill(uuid,uuid);
drop function if exists public.get_track_share_task_reviews(text);
drop function if exists public.get_track_share_v1(text);
drop function if exists public.get_shared_progress(text);
drop function if exists public.get_track_content_for_guest(text);
drop function if exists public.import_learningquest_v1(jsonb);
drop function if exists public.merge_guest_track_progress(uuid,jsonb);
drop function if exists public.reset_track_progress(uuid);
drop function if exists public.save_track_content(uuid,jsonb);
drop function if exists public.set_interview_question_progress(uuid,uuid,text);
drop function if exists public.set_practice_task_progress(uuid,uuid,boolean);
drop function if exists public.set_practice_task_progress(uuid,uuid,boolean,boolean);
drop function if exists public.set_topic_progress(uuid,uuid,boolean,text);
drop function if exists public.sync_track_rewards(uuid,jsonb);
drop function if exists private.module_content_payload(uuid);
drop function if exists private.track_content_payload(uuid);

-- The old tables are now redundant. Their content and progress have been migrated into
-- track_items and track_item_progress before this migration is allowed to run.
drop table if exists public.topic_progress_history;
drop table if exists public.topic_resources;
drop table if exists public.practice_task_progress;
drop table if exists public.interview_question_progress;
drop table if exists public.topic_progress;
drop table if exists public.practice_tasks;
drop table if exists public.interview_questions;
drop table if exists public.track_topics;
drop table if exists public.track_modules;

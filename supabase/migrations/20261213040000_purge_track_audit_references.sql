-- Remove every track-scoped notification and audit reference during permanent deletion.
-- Keep general administrative audit history append-only.
begin;

create or replace function public.reject_admin_audit_mutation()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if tg_op='DELETE'
     and current_setting('follow_track.allow_track_audit_cleanup',true)='on'
     and old.target_track_id is not null then
    return old;
  end if;
  raise exception using errcode='42501',message='Administrative audit records are append-only.';
end;
$function$;

select set_config('follow_track.allow_track_audit_cleanup','on',true);
delete from public.admin_audit_logs a
 where a.target_track_id is not null
   and not exists(select 1 from public.learning_tracks lt where lt.id=a.target_track_id);
select set_config('follow_track.allow_track_audit_cleanup','off',true);

create or replace function public.admin_delete_track(p_track uuid,p_confirmation text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_track public.learning_tracks%rowtype; v_members integer; v_rows bigint;
begin
 perform public.assert_super_admin();
 if p_track is null or nullif(pg_catalog.btrim(p_confirmation),'') is null then
  raise exception using errcode='22023',message='Track deletion requires the track name.';
 end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('follow_track.track_membership.'||p_track::text,0));
 select * into v_track from public.learning_tracks where id=p_track for update;
 if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
 if pg_catalog.btrim(p_confirmation) is distinct from pg_catalog.btrim(v_track.name) then
  raise exception using errcode='22023',message='The track name confirmation does not match.';
 end if;
 select count(*)::integer into v_members from public.user_tracks where track_id=p_track;
 update public.profiles set active_track_id=null,updated_at=pg_catalog.now() where active_track_id=p_track;
 delete from public.user_notifications where metadata->>'track_id'=p_track::text or metadata->>'deleted_track_id'=p_track::text;
 delete from public.track_share_links where track_id=p_track;
 delete from public.track_access_restrictions where track_id=p_track;
 delete from public.topic_progress_history where track_id=p_track;
 delete from public.learning_events where track_id=p_track;
 delete from public.user_activity_daily where track_id=p_track;
 delete from public.topic_progress where track_id=p_track;
 delete from public.practice_task_progress where track_id=p_track;
 delete from public.interview_question_progress where track_id=p_track;
 delete from public.track_progress where track_id=p_track;
 delete from public.reward_claims where track_id=p_track;
 delete from public.focus_sessions where track_id=p_track;
 delete from public.workspace_item_progress where track_id=p_track;
 delete from public.workspace_items where track_id=p_track;
 delete from public.workspace_sections where track_id=p_track;
 delete from public.topic_resources where track_id=p_track;
 delete from public.practice_tasks where track_id=p_track;
 delete from public.interview_questions where track_id=p_track;
 delete from public.track_topics where track_id=p_track;
 delete from public.track_modules where track_id=p_track;
 delete from public.rewards where track_id=p_track;
 delete from public.user_tracks where track_id=p_track;
 perform set_config('follow_track.allow_track_audit_cleanup','on',true);
 delete from public.admin_audit_logs where target_track_id=p_track or (target_type='track' and target_id=p_track::text);
 perform set_config('follow_track.allow_track_audit_cleanup','off',true);
 delete from public.learning_tracks where id=p_track;
 get diagnostics v_rows=row_count;
 if v_rows<>1 then raise exception using errcode='P0002',message='Track was not deleted.'; end if;
 return jsonb_build_object('track_id',p_track,'deleted',jsonb_build_object('track',1,'memberships',v_members,'mode','permanent'));
end;
$function$;

notify pgrst,'reload schema';
commit;
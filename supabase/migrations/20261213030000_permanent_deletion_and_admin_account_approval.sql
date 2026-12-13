-- Follow Track: permanent deletion and explicit account approval.
begin;
drop trigger if exists prevent_admin_deleted_track_reimport on public.learning_tracks;
drop function if exists public.prevent_admin_deleted_track_reimport();
drop trigger if exists admin_audit_logs_append_only on public.admin_audit_logs;
delete from public.admin_audit_logs where action='track_deleted';
create trigger admin_audit_logs_append_only before update or delete on public.admin_audit_logs
for each row execute function public.reject_admin_audit_mutation();
delete from public.user_notifications where notification_type='track_deleted';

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
 delete from public.learning_tracks where id=p_track;
 get diagnostics v_rows=row_count;
 if v_rows<>1 then raise exception using errcode='P0002',message='Track was not deleted.'; end if;
 return jsonb_build_object('track_id',p_track,'deleted',jsonb_build_object('track',1,'memberships',v_members,'mode','permanent'));
end;
$function$;

create or replace function public.handle_new_user_profile()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_rank_tier uuid; v_season uuid; v_league_tier uuid;
begin
 if coalesce(new.raw_app_meta_data->>'follow_track_admin_created','false')<>'true' then return new; end if;
 select id into v_rank_tier from public.rank_tiers where minimum_xp<=0 order by minimum_xp desc,position limit 1;
 if v_rank_tier is null then raise exception 'Admin-created account blocked: no starting rank is configured.'; end if;
 select id into v_season from public.league_seasons where is_active order by starts_at desc limit 1;
 if v_season is null then raise exception 'Admin-created account blocked: no active league season is configured.'; end if;
 select id into v_league_tier from public.league_tiers where position=1 order by minimum_points limit 1;
 if v_league_tier is null then raise exception 'Admin-created account blocked: no starting league tier is configured.'; end if;
 insert into public.profiles(id,username,display_name,is_active)
 values(new.id,nullif(lower(trim(new.raw_user_meta_data->>'username')),''),coalesce(nullif(trim(new.raw_user_meta_data->>'display_name'),''),'Learner'),true)
 on conflict(id) do nothing;
 insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
 insert into public.user_stats(user_id,rank_tier_id) values(new.id,v_rank_tier)
 on conflict(user_id) do update set rank_tier_id=coalesce(public.user_stats.rank_tier_id,excluded.rank_tier_id);
 insert into public.league_memberships(user_id,season_id,league_tier_id,points) values(new.id,v_season,v_league_tier,0)
 on conflict(user_id,season_id) do nothing;
 return new;
end;
$function$;

create or replace function public.check_username_available(p_username text)
returns boolean language sql security definer set search_path=''
as $function$
 select p_username is not null and length(btrim(p_username)) between 3 and 30
 and lower(btrim(p_username)) ~ '^[a-z0-9][a-z0-9._-]*$'
 and not exists(select 1 from public.profiles p where lower(p.username)=lower(btrim(p_username)))
 and not exists(select 1 from auth.users au where lower(coalesce(au.raw_user_meta_data->>'username',''))=lower(btrim(p_username))
   and not exists(select 1 from public.profiles p where p.id=au.id));
$function$;

create or replace function public.get_my_access()
returns jsonb language sql stable security definer set search_path=''
as $function$
 select jsonb_build_object(
  'role',(select ur.role from public.user_roles ur where ur.user_id=au.id),
  'account_status',case when p.id is null then 'pending_approval' when not p.is_active then 'deactivated'
   else coalesce((select ar.kind from public.account_restrictions ar where ar.user_id=p.id and ar.lifted_at is null
    and (ar.expires_at is null or ar.expires_at>pg_catalog.now()) order by ar.created_at desc limit 1),'active') end,
  'is_active',public.is_account_active(au.id),
  'reason',case when p.id is null then 'Your account is awaiting administrator approval. You can sign in after a Super Admin approves it.'
   else (select ar.reason from public.account_restrictions ar where ar.user_id=p.id and ar.lifted_at is null
    and (ar.expires_at is null or ar.expires_at>pg_catalog.now()) order by ar.created_at desc limit 1) end
 )
 from auth.users au left join public.profiles p on p.id=au.id where au.id=auth.uid();
$function$;

create or replace function public.admin_approve_user(p_user uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user auth.users%rowtype; v_username text; v_display_name text; v_rank_tier uuid; v_season uuid; v_league_tier uuid;
begin
 perform public.assert_super_admin();
 if p_user is null then raise exception using errcode='22023',message='A user account is required.'; end if;
 select * into v_user from auth.users where id=p_user for update;
 if not found then raise exception using errcode='P0002',message='Auth account not found.'; end if;
 if exists(select 1 from public.profiles where id=p_user) then return jsonb_build_object('user_id',p_user,'already_approved',true); end if;
 v_username:=nullif(lower(pg_catalog.btrim(v_user.raw_user_meta_data->>'username')),'');
 v_display_name:=coalesce(nullif(pg_catalog.btrim(v_user.raw_user_meta_data->>'display_name'),''),'Learner');
 if v_username is null or length(v_username)<3 or length(v_username)>30 or v_username !~ '^[a-z0-9][a-z0-9._-]*$' then
  raise exception using errcode='22023',message='The signup does not contain a valid username. Update the account metadata before approval.';
 end if;
 if exists(select 1 from public.profiles p where lower(p.username)=v_username) then
  raise exception using errcode='23505',message='That username is already assigned to another approved account.';
 end if;
 select id into v_rank_tier from public.rank_tiers where minimum_xp<=0 order by minimum_xp desc,position limit 1;
 select id into v_season from public.league_seasons where is_active order by starts_at desc limit 1;
 select id into v_league_tier from public.league_tiers where position=1 order by minimum_points limit 1;
 if v_rank_tier is null or v_season is null or v_league_tier is null then
  raise exception using errcode='55000',message='Default rank or active league configuration is missing. Account was not approved.';
 end if;
 insert into public.profiles(id,username,display_name,is_active) values(p_user,v_username,v_display_name,true);
 insert into public.user_preferences(user_id) values(p_user) on conflict(user_id) do nothing;
 insert into public.user_stats(user_id,rank_tier_id) values(p_user,v_rank_tier)
  on conflict(user_id) do update set rank_tier_id=coalesce(public.user_stats.rank_tier_id,excluded.rank_tier_id);
 insert into public.league_memberships(user_id,season_id,league_tier_id,points) values(p_user,v_season,v_league_tier,0)
  on conflict(user_id,season_id) do nothing;
 insert into public.admin_audit_logs(actor_id,action,target_user_id,target_type,target_id,metadata)
 values(auth.uid(),'user_approved',p_user,'user',p_user::text,jsonb_build_object('email',v_user.email,'username',v_username));
 return jsonb_build_object('user_id',p_user,'approved',true,'account_status','active');
end;
$function$;
revoke all on function public.admin_approve_user(uuid) from public,anon;
grant execute on function public.admin_approve_user(uuid) to authenticated;

alter policy learning_events_insert_self on public.learning_events with check
 (user_id=auth.uid() and public.is_account_active(auth.uid()) and
  (track_id is null or exists(select 1 from public.user_tracks ut where ut.user_id=auth.uid() and ut.track_id=learning_events.track_id and ut.archived_at is null)));
alter policy profile_update_self on public.profiles using(id=auth.uid() and public.is_account_active(auth.uid()))
 with check(id=auth.uid() and public.is_account_active(auth.uid()));
alter policy reward_claims_insert_self on public.reward_claims with check
 (user_id=auth.uid() and public.is_account_active(auth.uid()) and
  exists(select 1 from public.rewards r where r.id=reward_claims.reward_id and r.track_id is not distinct from reward_claims.track_id) and
  exists(select 1 from public.user_tracks ut where ut.user_id=auth.uid() and ut.track_id=reward_claims.track_id and ut.archived_at is null));
alter policy user_notifications_update_own on public.user_notifications using(user_id=auth.uid() and public.is_account_active(auth.uid()))
 with check(user_id=auth.uid() and public.is_account_active(auth.uid()));
alter policy preferences_self on public.user_preferences using(user_id=auth.uid() and public.is_account_active(auth.uid()))
 with check(user_id=auth.uid() and public.is_account_active(auth.uid()));

alter policy avatars_select_owner on storage.objects using(bucket_id='learning-quest-avatars' and (storage.foldername(name))[1]=auth.uid()::text and public.is_account_active(auth.uid()));
alter policy avatars_insert_owner on storage.objects with check(bucket_id='learning-quest-avatars' and (storage.foldername(name))[1]=auth.uid()::text and public.is_account_active(auth.uid()));
alter policy avatars_update_owner on storage.objects using(bucket_id='learning-quest-avatars' and (storage.foldername(name))[1]=auth.uid()::text and public.is_account_active(auth.uid()))
 with check(bucket_id='learning-quest-avatars' and (storage.foldername(name))[1]=auth.uid()::text and public.is_account_active(auth.uid()));
alter policy avatars_delete_owner on storage.objects using(bucket_id='learning-quest-avatars' and (storage.foldername(name))[1]=auth.uid()::text and public.is_account_active(auth.uid()));
notify pgrst,'reload schema';
commit;
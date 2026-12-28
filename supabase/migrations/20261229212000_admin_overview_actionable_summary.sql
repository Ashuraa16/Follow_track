create or replace function public.admin_get_overview()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  perform public.assert_super_admin();
  return jsonb_build_object(
    'total_users',(select count(*) from auth.users),
    'active_users',(select count(*) from public.profiles p join auth.users au on au.id=p.id where public.is_account_active(p.id)),
    'suspended_users',(select count(distinct ar.user_id) from public.account_restrictions ar where ar.kind='suspended' and ar.lifted_at is null and (ar.expires_at is null or ar.expires_at>pg_catalog.now())),
    'deactivated_users',(select count(*) from public.profiles p where not p.is_active),
    'pending_setup_users',(select count(*) from auth.users au where not exists(select 1 from public.profiles p where p.id=au.id) and not exists(select 1 from public.signup_approval_receipts sr where sr.user_id=au.id and sr.status='disapproved')),
    'total_tracks',(select count(*) from public.learning_tracks),
    'active_tracks',(select count(*) from public.learning_tracks where archived_at is null),
    'archived_tracks',(select count(*) from public.learning_tracks where archived_at is not null),
    'total_enrollments',(select count(*) from public.user_tracks ut where ut.archived_at is null and ut.admin_removed_at is null),
    'completed_tracks',(
      select count(*) from public.user_tracks ut
      where ut.archived_at is null and ut.admin_removed_at is null
        and exists(select 1 from public.track_items ti where ti.track_id=ut.track_id and ti.is_required is true and ti.item_type not in ('main_section','task_section'))
        and not exists(select 1 from public.track_items ti where ti.track_id=ut.track_id and ti.is_required is true and ti.item_type not in ('main_section','task_section')
          and not exists(select 1 from public.track_item_progress tip where tip.user_id=ut.user_id and tip.item_id=ti.id and (tip.completed_at is not null or tip.status='completed' or tip.progress_percent>=100)))
    ),
    'recent_registrations',(
      select coalesce(jsonb_agg(jsonb_build_object('user_id',p.id,'display_name',p.display_name,'username',p.username,'created_at',au.created_at) order by au.created_at desc),'[]'::jsonb)
      from (select id,display_name,username from public.profiles order by created_at desc limit 8) p join auth.users au on au.id=p.id
    ),
    'recent_activity',(
      select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'action',l.action,'actor_id',l.actor_id,'target_user_id',l.target_user_id,'target_track_id',l.target_track_id,'created_at',l.created_at) order by l.created_at desc),'[]'::jsonb)
      from (select * from public.admin_audit_logs order by created_at desc limit 8) l
    )
  );
end;
$function$;

create or replace function public.admin_get_plain_summary()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare
  v_pending_tracks integer; v_pending_signups integer; v_restricted integer;
  v_active_tracks integer; v_enrollments integer; v_summary text;
  v_actions jsonb := '[]'::jsonb;
begin
  perform public.assert_super_admin();
  select count(*)::integer into v_pending_tracks from public.learning_tracks where approval_status='pending' and archived_at is null;
  select count(*)::integer into v_pending_signups from auth.users au
    where not exists(select 1 from public.profiles p where p.id=au.id)
      and not exists(select 1 from public.signup_approval_receipts sr where sr.user_id=au.id and sr.status='disapproved');
  select count(distinct ar.user_id)::integer into v_restricted from public.account_restrictions ar
    where ar.lifted_at is null and (ar.expires_at is null or ar.expires_at>pg_catalog.now());
  select count(*)::integer into v_active_tracks from public.learning_tracks where archived_at is null;
  select count(*)::integer into v_enrollments from public.user_tracks where archived_at is null and admin_removed_at is null;
  if v_pending_signups>0 then v_actions:=v_actions||jsonb_build_array(jsonb_build_object('label',v_pending_signups||' account(s) need profile setup or review.','section','users','priority','warning')); end if;
  if v_pending_tracks>0 then v_actions:=v_actions||jsonb_build_array(jsonb_build_object('label',v_pending_tracks||' learning track submission(s) are waiting for approval.','section','tracks','priority','warning')); end if;
  if v_restricted>0 then v_actions:=v_actions||jsonb_build_array(jsonb_build_object('label',v_restricted||' account(s) currently have access restrictions.','section','access','priority','danger')); end if;
  if v_active_tracks=0 then v_actions:=v_actions||jsonb_build_array(jsonb_build_object('label','No active learning tracks are available in the catalog.','section','tracks','priority','warning')); end if;
  if v_enrollments=0 and v_active_tracks>0 then v_actions:=v_actions||jsonb_build_array(jsonb_build_object('label','There are active tracks but no active learner assignments yet.','section','access','priority','info')); end if;
  if jsonb_array_length(v_actions)=0 then
    v_summary:='All clear. No account setup requests, track approvals or active access restrictions need your attention.';
    v_actions:=jsonb_build_array(jsonb_build_object('label','No urgent action is waiting. Keep an eye on new submissions and account requests.','section','overview','priority','success'));
  else
    v_summary:='There are '||v_pending_signups||' account setup request(s), '||v_pending_tracks||' track approval(s), and '||v_restricted||' restricted account(s). Review the actions below in order.';
  end if;
  return jsonb_build_object('summary',v_summary,'pending_signups',v_pending_signups,'pending_tracks',v_pending_tracks,'restricted_users',v_restricted,'active_tracks',v_active_tracks,'active_enrollments',v_enrollments,'next_actions',v_actions,'generated_at',pg_catalog.now());
end;
$function$;
revoke all on function public.admin_get_overview() from public, anon;
grant execute on function public.admin_get_overview() to authenticated;
revoke all on function public.admin_get_plain_summary() from public, anon;
grant execute on function public.admin_get_plain_summary() to authenticated;
create or replace function public.admin_get_overview()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  perform public.assert_super_admin();
  return jsonb_build_object(
    'total_users', (select count(*) from public.profiles),
    'active_users', (select count(*) from public.profiles p where public.is_account_active(p.id)),
    'suspended_users', (select count(distinct ar.user_id) from public.account_restrictions ar where ar.kind='suspended' and ar.lifted_at is null and (ar.expires_at is null or ar.expires_at > pg_catalog.now())),
    'deactivated_users', (select count(*) from public.profiles p where not p.is_active),
    'total_tracks', (select count(*) from public.learning_tracks),
    'active_tracks', (select count(*) from public.learning_tracks where archived_at is null),
    'archived_tracks', (select count(*) from public.learning_tracks where archived_at is not null),
    'total_enrollments', (select count(*) from public.user_tracks ut where ut.archived_at is null and ut.admin_removed_at is null),
    'completed_tracks', (
      select count(*) from public.user_tracks ut
      where ut.archived_at is null and ut.admin_removed_at is null
        and exists (select 1 from public.track_items ti where ti.track_id=ut.track_id and ti.is_required is true and ti.item_type not in ('main_section','task_section'))
        and not exists (
          select 1 from public.track_items ti
          where ti.track_id=ut.track_id and ti.is_required is true and ti.item_type not in ('main_section','task_section')
            and not exists (select 1 from public.track_item_progress tip where tip.user_id=ut.user_id and tip.item_id=ti.id and (tip.completed_at is not null or tip.status='completed' or tip.progress_percent >= 100))
        )
    ),
    'recent_registrations', (
      select coalesce(jsonb_agg(jsonb_build_object('user_id',p.id,'display_name',p.display_name,'username',p.username,'created_at',au.created_at) order by au.created_at desc),'[]'::jsonb)
      from (select id,display_name,username from public.profiles order by created_at desc limit 8) p
      join auth.users au on au.id=p.id
    ),
    'recent_activity', (
      select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'action',l.action,'actor_id',l.actor_id,'target_user_id',l.target_user_id,'target_track_id',l.target_track_id,'created_at',l.created_at) order by l.created_at desc),'[]'::jsonb)
      from (select * from public.admin_audit_logs order by created_at desc limit 8) l
    )
  );
end;
$function$;
revoke all on function public.admin_get_overview() from public, anon;
grant execute on function public.admin_get_overview() to authenticated;
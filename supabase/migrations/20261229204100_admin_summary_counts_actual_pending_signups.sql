create or replace function public.admin_get_plain_summary()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_pending_tracks integer; v_pending_signups integer; v_summary text;
begin
  perform public.assert_super_admin();
  select count(*)::integer into v_pending_tracks
    from public.learning_tracks where approval_status='pending' and archived_at is null;
  select count(*)::integer into v_pending_signups
    from auth.users au
   where not exists(select 1 from public.profiles p where p.id=au.id)
     and not exists(select 1 from public.signup_approval_receipts sr where sr.user_id=au.id and sr.status='disapproved');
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
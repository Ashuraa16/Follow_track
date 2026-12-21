revoke all on function public.notify_admin_signup_request() from public, anon, authenticated;
revoke all on function public.notify_admin_track_submission() from public, anon, authenticated;
revoke all on function public.notify_user_account_restriction() from public, anon, authenticated;

drop policy if exists admin_notifications_read_super_admin on public.admin_notifications;
create policy admin_notifications_read_super_admin on public.admin_notifications
  for select to authenticated using ((select public.is_super_admin((select auth.uid()))));
drop policy if exists admin_notifications_update_super_admin on public.admin_notifications;
create policy admin_notifications_update_super_admin on public.admin_notifications
  for update to authenticated using ((select public.is_super_admin((select auth.uid()))))
  with check ((select public.is_super_admin((select auth.uid()))));

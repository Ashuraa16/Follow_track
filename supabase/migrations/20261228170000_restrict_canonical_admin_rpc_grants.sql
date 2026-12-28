revoke all on function public.admin_get_ai_track_v3(uuid) from public,anon,authenticated;
revoke all on function public.admin_get_track_deletion_impact(uuid) from public,anon;
grant execute on function public.admin_get_track_deletion_impact(uuid) to authenticated;
create or replace function public.notify_admin_track_review()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if old.approval_status='pending' and new.approval_status in ('approved','rejected') then
    insert into public.admin_notifications(event_type,title,message,target_path,metadata)
    values(
      'track_reviewed',
      case when new.approval_status='approved' then 'Track submission approved' else 'Track submission rejected' end,
      'A pending track submission was ' || new.approval_status || ': "' || coalesce(new.name,'Untitled track') || '".',
      '/pages/admin/index.html?section=tracks',
      jsonb_build_object('track_id',new.id,'owner_id',new.owner_id,'approval_status',new.approval_status)
    );
  end if;
  return new;
end;
$$;
revoke all on function public.notify_admin_track_review() from public, anon, authenticated;
drop trigger if exists learning_track_review_admin_notification on public.learning_tracks;
create trigger learning_track_review_admin_notification
after update of approval_status on public.learning_tracks
for each row execute function public.notify_admin_track_review();

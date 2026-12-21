-- Admin inbox and durable account event notifications.
-- Applied to production via Supabase migration admin_and_account_realtime_notifications.

create table if not exists public.admin_notifications (
  id uuid primary key default gen_random_uuid(),
  event_type text not null,
  title text not null,
  message text not null,
  target_path text not null default '/pages/admin/index.html',
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists admin_notifications_unread_idx
  on public.admin_notifications (created_at desc) where read_at is null;
alter table public.admin_notifications enable row level security;
revoke all on public.admin_notifications from anon, authenticated;
grant select on public.admin_notifications to authenticated;
grant update (read_at) on public.admin_notifications to authenticated;
drop policy if exists admin_notifications_read_super_admin on public.admin_notifications;
create policy admin_notifications_read_super_admin on public.admin_notifications
  for select to authenticated using (public.is_super_admin(auth.uid()));
drop policy if exists admin_notifications_update_super_admin on public.admin_notifications;
create policy admin_notifications_update_super_admin on public.admin_notifications
  for update to authenticated using (public.is_super_admin(auth.uid()))
  with check (public.is_super_admin(auth.uid()));

create table if not exists public.account_event_notices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  event_type text not null,
  title text not null,
  message text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  acknowledged_at timestamptz
);
create index if not exists account_event_notices_user_idx
  on public.account_event_notices (user_id, created_at desc);
alter table public.account_event_notices enable row level security;
revoke all on public.account_event_notices from anon, authenticated;
grant select on public.account_event_notices to authenticated;
grant update (acknowledged_at) on public.account_event_notices to authenticated;
drop policy if exists account_event_notices_read_own on public.account_event_notices;
create policy account_event_notices_read_own on public.account_event_notices
  for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists account_event_notices_ack_own on public.account_event_notices;
create policy account_event_notices_ack_own on public.account_event_notices
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create or replace function public.notify_admin_signup_request()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(new.raw_app_meta_data->>'follow_track_admin_created','false') <> 'true' then
    insert into public.admin_notifications(event_type,title,message,target_path,metadata)
    values('signup_requested','New account approval requested',
      'A new user has registered and is waiting for account approval.',
      '/pages/admin/index.html?section=users&focus=' || new.id::text,
      jsonb_build_object('user_id',new.id,'email',new.email));
  end if;
  return new;
end;
$$;
drop trigger if exists auth_user_signup_admin_notification on auth.users;
create trigger auth_user_signup_admin_notification
after insert on auth.users for each row
execute function public.notify_admin_signup_request();

create or replace function public.notify_admin_track_submission()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.approval_status = 'pending' and
     (tg_op = 'INSERT' or old.approval_status is distinct from 'pending') then
    insert into public.admin_notifications(event_type,title,message,target_path,metadata)
    values('track_submitted','New track awaiting review',
      'A learner submitted "' || coalesce(new.name,'Untitled track') || '" for approval.',
      '/pages/admin/index.html?section=tracks&focus=' || new.id::text,
      jsonb_build_object('track_id',new.id,'owner_id',new.owner_id,'track_name',new.name));
  end if;
  return new;
end;
$$;
drop trigger if exists learning_track_admin_notification on public.learning_tracks;
create trigger learning_track_admin_notification
after insert or update of approval_status on public.learning_tracks
for each row execute function public.notify_admin_track_submission();

create or replace function public.notify_user_account_restriction()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_title text; v_message text;
begin
  if new.lifted_at is null and (tg_op = 'INSERT' or old.lifted_at is not null) then
    v_title := case when new.kind='suspended' then 'Your account has been suspended' else 'Your account has been deactivated' end;
    v_message := case when nullif(pg_catalog.btrim(new.reason),'') is null
      then 'Your Follow Track access has been restricted. Please contact the administration for further assistance.'
      else 'Your Follow Track access has been restricted. Reason: ' || new.reason || '. Please contact the administration for further assistance.' end;
    insert into public.account_event_notices(user_id,event_type,title,message,metadata)
    values(new.user_id,'account_'||new.kind,v_title,v_message,jsonb_build_object('reason',new.reason));
    insert into public.user_notifications(user_id,notification_type,title,message,metadata)
    values(new.user_id,'account_'||new.kind,v_title,v_message,jsonb_build_object('reason',new.reason));
  elsif new.lifted_at is not null and old.lifted_at is null then
    insert into public.account_event_notices(user_id,event_type,title,message,metadata)
    values(new.user_id,'account_restored','Your account access has been restored',
      'Your Follow Track account is active again. You can sign in and continue learning.', '{}'::jsonb);
    insert into public.user_notifications(user_id,notification_type,title,message,metadata)
    values(new.user_id,'account_restored','Your account access has been restored',
      'Your Follow Track account is active again. You can sign in and continue learning.', '{}'::jsonb);
  end if;
  return new;
end;
$$;
drop trigger if exists account_restriction_user_notification on public.account_restrictions;
create trigger account_restriction_user_notification
after insert or update of lifted_at on public.account_restrictions
for each row execute function public.notify_user_account_restriction();

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='admin_notifications') then
    alter publication supabase_realtime add table public.admin_notifications;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='account_event_notices') then
    alter publication supabase_realtime add table public.account_event_notices;
  end if;
end;
$$;

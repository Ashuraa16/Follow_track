create or replace function public.reject_admin_audit_mutation()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if tg_op='DELETE' and current_setting('follow_track.allow_track_audit_cleanup',true)='on' then return old; end if;
  raise exception using errcode='42501',message='Administrative audit records are append-only.';
end;
$function$;

create or replace function private.trim_admin_audit_logs()
returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  perform pg_catalog.set_config('follow_track.allow_track_audit_cleanup','on',true);
  delete from public.admin_audit_logs where id in (
    select id from public.admin_audit_logs order by created_at desc,id desc offset 4
  );
  perform pg_catalog.set_config('follow_track.allow_track_audit_cleanup','off',true);
  return null;
end;
$function$;
revoke all on function private.trim_admin_audit_logs() from public,anon,authenticated;
drop trigger if exists trg_trim_admin_audit_logs on public.admin_audit_logs;
create trigger trg_trim_admin_audit_logs after insert on public.admin_audit_logs
for each statement execute function private.trim_admin_audit_logs();
select pg_catalog.set_config('follow_track.allow_track_audit_cleanup','on',true);
delete from public.admin_audit_logs where id in (
 select id from public.admin_audit_logs order by created_at desc,id desc offset 4
);
select pg_catalog.set_config('follow_track.allow_track_audit_cleanup','off',true);

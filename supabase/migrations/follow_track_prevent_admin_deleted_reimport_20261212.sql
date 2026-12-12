-- Stop a deleted imported track from being recreated with the same owner/content fingerprint.
-- admin_delete_track already stores the complete deleted row in admin_audit_logs.before.
-- This guard is additive and does not alter existing learner data or progress.

begin;

create or replace function public.prevent_admin_deleted_track_reimport()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.source = 'ai_import'
     and new.import_key is not null
     and exists (
       select 1
         from public.admin_audit_logs as audit
        where audit.action = 'track_deleted'
          and audit."before"->>'owner_id' = new.owner_id::text
          and audit."before"->>'import_key' = new.import_key
     )
  then
    raise exception using
      errcode = '55000',
      message = 'This learning track was permanently deleted by an administrator and cannot be imported again.';
  end if;

  return new;
end;
$function$;

drop trigger if exists prevent_admin_deleted_track_reimport
  on public.learning_tracks;

create trigger prevent_admin_deleted_track_reimport
before insert on public.learning_tracks
for each row
execute function public.prevent_admin_deleted_track_reimport();

revoke all on function public.prevent_admin_deleted_track_reimport()
  from public, anon, authenticated;

commit;

-- Prevent an administrator-permanently-deleted imported track from being
-- recreated by importing the same owner/content fingerprint again.
-- Uses the immutable before-snapshot already written to admin_audit_logs.
-- No learner data, progress, or existing track rows are modified.

begin;

do $migration$
declare
  v_definition text;
  v_marker constant text := $marker$  v_key := md5(jsonb_build_object(
    'name', btrim(v_track_obj->>'name'),
    'modules', coalesce(p_pack->'modules', '[]'::jsonb)
  )::text);$marker$;
  v_guard constant text := $guard$
  if exists (
    select 1
      from public.admin_audit_logs as audit
     where audit.action = 'track_deleted'
       and audit."before"->>'owner_id' = v_user::text
       and audit."before"->>'import_key' = v_key
  ) then
    raise exception using
      errcode = '55000',
      message = 'This learning track was permanently deleted by an administrator and cannot be imported again.';
  end if;
$guard$;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.import_learningquest_v1(jsonb)'::pg_catalog.regprocedure
  );

  if pg_catalog.position(v_marker in v_definition) = 0 then
    if pg_catalog.position(
      'This learning track was permanently deleted by an administrator' in v_definition
    ) > 0 then
      return;
    end if;
    raise exception
      'Could not safely patch import_learningquest_v1: expected fingerprint block was not found.';
  end if;

  v_definition := pg_catalog.replace(
    v_definition,
    v_marker,
    v_marker || E'\n\n' || v_guard
  );

  execute v_definition;
end;
$migration$;

commit;

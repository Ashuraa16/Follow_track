-- Run after 20261213110000_guest_progress_migration.sql on an isolated database.
do $test$
begin
  if not exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'guest_migration_receipts'
      and c.relrowsecurity
  ) then
    raise exception 'guest_migration_receipts is missing or RLS is disabled';
  end if;

  if has_table_privilege('anon', 'public.guest_migration_receipts', 'SELECT')
     or has_table_privilege('authenticated', 'public.guest_migration_receipts', 'SELECT')
     or has_table_privilege('authenticated', 'public.guest_migration_receipts', 'INSERT') then
    raise exception 'Browser roles can directly access guest migration receipts';
  end if;

  if has_function_privilege(
       'anon',
       'public.migrate_guest_track_progress(uuid,uuid,jsonb)',
       'EXECUTE'
     )
     or not has_function_privilege(
       'authenticated',
       'public.migrate_guest_track_progress(uuid,uuid,jsonb)',
       'EXECUTE'
     ) then
    raise exception 'Guest migration RPC grants do not match the authenticated-user boundary';
  end if;

  if not exists (
    select 1 from information_schema.columns
     where table_schema = 'public'
       and table_name = 'focus_sessions'
       and column_name = 'origin'
       and column_default like '%native%'
  ) then
    raise exception 'focus_sessions origin provenance column is missing';
  end if;

  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.focus_sessions'::regclass
       and conname = 'focus_sessions_origin_check'
  ) then
    raise exception 'focus_sessions origin constraint is missing';
  end if;

  if (
    select count(*) from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and not t.tgisinternal
      and t.tgname in (
        'track_modules_content_version',
        'track_topics_content_version',
        'interview_questions_content_version',
        'practice_tasks_content_version',
        'rewards_content_version',
        'learning_tracks_metadata_content_version'
      )
  ) <> 6 then
    raise exception 'One or more curriculum content-version triggers are missing';
  end if;
end;
$test$;

select 'guest progress migration privilege smoke test passed' as result;

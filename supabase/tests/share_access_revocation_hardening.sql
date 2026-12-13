-- Run after 20261213130000_share_access_revocation_hardening.sql.
do $test$
declare
  v_name text;
  v_body text;
begin
  foreach v_name in array array[
    'get_track_share',
    'get_track_share_task_reviews',
    'get_shared_progress'
  ]
  loop
    select p.prosrc into v_body
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = v_name;

    if v_body is null or v_body not ilike '%has_track_access(sl.user_id, sl.track_id)%' then
      raise exception '% does not enforce canonical account and track access', v_name;
    end if;
  end loop;

  if has_function_privilege('anon', 'public.get_shared_progress(text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.get_shared_progress(text)', 'EXECUTE') then
    raise exception 'Legacy shared-progress RPC is still exposed';
  end if;

  if has_function_privilege('anon', 'public.check_username_available(text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.check_username_available(text)', 'EXECUTE') then
    raise exception 'Legacy username availability RPC is still exposed';
  end if;

  if has_function_privilege('anon', 'public.rls_auto_enable()', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.rls_auto_enable()', 'EXECUTE') then
    raise exception 'Internal RLS event-trigger function is exposed to browser roles';
  end if;
end;
$test$;

select 'share revocation hardening tests passed' as result;

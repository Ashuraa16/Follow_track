-- Run after 20261213120000_admin_visibility_and_safe_share_resolution.sql.
do $test$
begin
  if not has_function_privilege(
       'authenticated',
       'public.admin_set_track_visibility(uuid,text)',
       'EXECUTE'
     )
     or has_function_privilege(
       'anon',
       'public.admin_set_track_visibility(uuid,text)',
       'EXECUTE'
     ) then
    raise exception 'Track visibility RPC grants are incorrect';
  end if;

  if not has_function_privilege(
       'authenticated',
       'public.resolve_track_share_for_member(text)',
       'EXECUTE'
     )
     or has_function_privilege(
       'anon',
       'public.resolve_track_share_for_member(text)',
       'EXECUTE'
     ) then
    raise exception 'Share resolution RPC grants are incorrect';
  end if;

  if has_function_privilege(
       'authenticated',
       'public.import_track_from_share(text)',
       'EXECUTE'
     )
     or has_function_privilege(
       'anon',
       'public.import_track_from_share(text)',
       'EXECUTE'
     ) then
    raise exception 'Legacy share import still grants access through a share code';
  end if;

  if not exists (
    select 1 from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'admin_set_track_visibility'
      and p.prosecdef
      and p.prosrc ilike '%assert_super_admin%'
  ) then
    raise exception 'Visibility RPC does not enforce Super Admin authorization';
  end if;

  if not exists (
    select 1 from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'resolve_track_share_for_member'
      and p.prosecdef
      and p.prosrc ilike '%has_track_access%'
  ) then
    raise exception 'Share resolution RPC does not check existing track assignment';
  end if;

  if exists (
    select 1 from pg_policies
     where schemaname = 'public'
       and tablename = 'learning_tracks'
       and cmd in ('UPDATE', 'ALL')
       and coalesce(qual, '') not ilike '%is_super_admin%'
  ) then
    raise exception 'A non-admin learning_tracks update policy may allow creator-controlled visibility';
  end if;

  if exists (
    select 1 from pg_policies
     where schemaname = 'public'
       and tablename = 'user_tracks'
       and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
       and coalesce(qual, with_check, '') not ilike '%is_super_admin%'
  ) then
    raise exception 'A non-admin user_tracks mutation policy may bypass Super Admin assignment';
  end if;
end;
$test$;

select 'admin visibility and share access tests passed' as result;

-- Run after 20261213090000_registration_request_foundation.sql using a
-- database role that can inspect catalogs. This is a non-destructive smoke test.
do $test$
begin
  if not exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'registration_requests'
      and c.relkind = 'r'
      and c.relrowsecurity
  ) then
    raise exception 'registration_requests is missing or RLS is disabled';
  end if;

  if not exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'registration_request_rate_limits'
      and c.relkind = 'r'
      and c.relrowsecurity
  ) then
    raise exception 'registration_request_rate_limits is missing or RLS is disabled';
  end if;

  if has_table_privilege('anon', 'public.registration_requests', 'SELECT')
     or has_table_privilege('anon', 'public.registration_requests', 'INSERT')
     or has_table_privilege('authenticated', 'public.registration_requests', 'SELECT')
     or has_table_privilege('authenticated', 'public.registration_requests', 'INSERT') then
    raise exception 'Browser roles have direct registration_requests table access';
  end if;

  if has_table_privilege('anon', 'public.registration_request_rate_limits', 'SELECT')
     or has_table_privilege('authenticated', 'public.registration_request_rate_limits', 'SELECT') then
    raise exception 'Browser roles can read rate-limit fingerprints';
  end if;

  if has_function_privilege(
       'anon',
       'public.submit_registration_request(text,text,text,text)',
       'EXECUTE'
     )
     or has_function_privilege(
       'authenticated',
       'public.submit_registration_request(text,text,text,text)',
       'EXECUTE'
     ) then
    raise exception 'Browser roles can bypass the public Edge Function';
  end if;

  if not has_function_privilege(
       'service_role',
       'public.submit_registration_request(text,text,text,text)',
       'EXECUTE'
     )
     or not has_function_privilege(
       'service_role',
       'public.consume_registration_request_rate_limit(text,integer,integer)',
       'EXECUTE'
     ) then
    raise exception 'Service role cannot call the registration Edge Function RPCs';
  end if;

  if has_function_privilege(
       'anon',
       'public.admin_review_registration_request(uuid,text,text)',
       'EXECUTE'
     )
     or not has_function_privilege(
       'authenticated',
       'public.admin_review_registration_request(uuid,text,text)',
       'EXECUTE'
     ) then
    raise exception 'Admin review RPC grants do not match the intended role boundary';
  end if;

  if exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename in ('registration_requests', 'registration_request_rate_limits')
  ) then
    raise exception 'Unexpected direct RLS policies exist on registration foundation tables';
  end if;

  if has_function_privilege(
       'anon',
       'public.admin_claim_registration_invitation(uuid)',
       'EXECUTE'
     )
     or not has_function_privilege(
       'authenticated',
       'public.admin_claim_registration_invitation(uuid)',
       'EXECUTE'
     ) then
    raise exception 'Invitation claim RPC grants do not match the Super Admin boundary';
  end if;

  if not has_function_privilege('anon', 'public.get_guest_public_tracks()', 'EXECUTE')
     or not has_function_privilege('anon', 'public.get_guest_public_track(uuid)', 'EXECUTE') then
    raise exception 'Guest public catalogue RPCs are not available to anonymous users';
  end if;

  if has_table_privilege('anon', 'public.learning_tracks', 'SELECT')
     or has_table_privilege('anon', 'public.track_modules', 'SELECT')
     or has_table_privilege('anon', 'public.track_topics', 'SELECT') then
    raise exception 'Guest public catalogue implementation granted direct curriculum table access';
  end if;

  if exists (
    select 1
      from public.get_guest_public_tracks() guest_track
      left join public.learning_tracks track on track.id = guest_track.track_id
     where track.id is null
        or track.visibility <> 'public'
        or track.archived_at is not null
  ) then
    raise exception 'Guest catalogue returned a private, archived, or missing track';
  end if;

  if exists (
    select 1 from public.learning_tracks
     where visibility <> 'public' and archived_at is null
     limit 1
  ) then
    begin
      perform public.get_guest_public_track((
        select id from public.learning_tracks
         where visibility <> 'public' and archived_at is null
         limit 1
      ));
      raise exception 'Guest track endpoint returned a private track';
    exception when sqlstate 'P0002' then
      null;
    end;
  end if;
end;
$test$;

select 'registration foundation privilege smoke test passed' as result;

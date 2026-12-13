begin;

-- Public share links are bearer capabilities, but they must never outlive the
-- owner's canonical account/track assignment. This reuses the same policy
-- function used by authenticated dashboard reads and Admin access checks.
do $migration$
declare
  v_definition text;
  v_original text;
  v_replacement text;
  v_signature regprocedure;
begin
  foreach v_signature in array array[
    'public.get_track_share(text)'::regprocedure,
    'public.get_track_share_task_reviews(text)'::regprocedure,
    'public.get_shared_progress(text)'::regprocedure
  ]
  loop
    select pg_catalog.pg_get_functiondef(v_signature) into v_definition;
    v_original := v_definition;
    v_replacement :=
      'and ut.archived_at is null';
    v_definition := pg_catalog.replace(
      v_definition,
      v_replacement,
      v_replacement || ' and public.has_track_access(sl.user_id, sl.track_id)'
    );

    if v_definition = v_original then
      raise exception 'Could not add canonical access validation to %', v_signature;
    end if;

    execute v_definition;
  end loop;
end;
$migration$;

-- These legacy helpers are no longer used by the browser. Username existence
-- checks are handled privately by the registration service, and the old
-- shared-progress RPC is superseded by get_track_share.
revoke all on function public.check_username_available(text)
  from public, anon, authenticated;
revoke all on function public.get_shared_progress(text)
  from public, anon, authenticated;
revoke all on function public.rls_auto_enable()
  from public, anon, authenticated;

-- The event trigger still runs as its owner; revoking API EXECUTE does not
-- disable the registered PostgreSQL event trigger.
notify pgrst, 'reload schema';

commit;

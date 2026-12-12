begin;

-- Members must be able to read private tracks that they have been assigned.
drop policy if exists tracks_member on public.learning_tracks;
create policy tracks_member
  on public.learning_tracks
  for select
  to authenticated
  using (
    owner_id = (select auth.uid())
    or public.has_track_access((select auth.uid()), id)
    or visibility = 'public'
  );

-- Assignment records were being created without any learner-facing notice.
-- Notify only on a new membership or a reactivation, not on every repeated admin save.
create or replace function public.admin_link_user_track(p_user uuid, p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_before jsonb;
  v_after jsonb;
  v_track_name text;
  v_notify boolean := false;
begin
  perform public.assert_super_admin();

  if p_user is null or p_track is null then
    raise exception using errcode = '22023', message = 'A user and track are required.';
  end if;
  if not public.is_account_active(p_user) then
    raise exception using errcode = '42501', message = 'The target account is not active.';
  end if;

  select lt.name
    into v_track_name
    from public.learning_tracks lt
   where lt.id = p_track
     and lt.archived_at is null;
  if not found then
    raise exception using errcode = 'P0002', message = 'Active track not found.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      'follow_track.track_membership.' || p_track::text,
      0
    )
  );

  select to_jsonb(ut)
    into v_before
    from public.user_tracks ut
   where ut.user_id = p_user
     and ut.track_id = p_track;

  v_notify := v_before is null
    or nullif(v_before->>'archived_at', '') is not null
    or nullif(v_before->>'admin_removed_at', '') is not null;

  insert into public.user_tracks(
    user_id, track_id, role, archived_at,
    admin_removed_at, admin_removed_by, admin_removed_reason
  )
  values (p_user, p_track, 'member', null, null, null, null)
  on conflict (user_id, track_id) do update
    set role = case
          when public.user_tracks.role = 'owner' then public.user_tracks.role
          else 'member'
        end,
        archived_at = null,
        admin_removed_at = null,
        admin_removed_by = null,
        admin_removed_reason = null;

  insert into public.track_progress(user_id, track_id)
  values (p_user, p_track)
  on conflict (user_id, track_id) do nothing;

  select to_jsonb(ut)
    into v_after
    from public.user_tracks ut
   where ut.user_id = p_user
     and ut.track_id = p_track;

  if v_notify then
    insert into public.user_notifications(
      user_id, notification_type, title, message, metadata
    )
    values (
      p_user,
      'track_assigned',
      'A new learning track was added',
      'An administrator added "' || v_track_name || '" to your learning library.',
      jsonb_build_object(
        'track_id', p_track,
        'track_name', v_track_name,
        'assigned_by', auth.uid()
      )
    );
  end if;

  insert into public.admin_audit_logs(
    actor_id, action, target_user_id, target_track_id,
    target_type, target_id, "before", "after", metadata
  )
  values (
    auth.uid(), 'track_linked', p_user, p_track,
    'enrollment', p_user::text || ':' || p_track::text,
    v_before, v_after, jsonb_build_object('source', 'admin-auth')
  );

  return v_after;
end;
$function$;

commit;
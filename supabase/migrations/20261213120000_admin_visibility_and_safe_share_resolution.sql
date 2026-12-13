begin;

create or replace function public.admin_set_track_visibility(
  p_track uuid,
  p_visibility text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old_visibility text;
  v_actor uuid := auth.uid();
begin
  perform public.assert_super_admin();

  if p_track is null or p_visibility is null or p_visibility not in ('public', 'private') then
    raise exception using errcode = '22023', message = 'Choose a valid track and visibility.';
  end if;

  select visibility into v_old_visibility
    from public.learning_tracks
   where id = p_track
     and archived_at is null
   for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Track not found or archived.';
  end if;

  if v_old_visibility = p_visibility then
    return pg_catalog.jsonb_build_object(
      'track_id', p_track,
      'visibility', v_old_visibility,
      'changed', false
    );
  end if;

  update public.learning_tracks
     set visibility = p_visibility,
         updated_at = pg_catalog.now()
   where id = p_track;

  insert into public.admin_audit_logs (
    actor_id, action, target_type, target_id, metadata
  )
  values (
    v_actor,
    'track_visibility_updated',
    'learning_track',
    p_track,
    pg_catalog.jsonb_build_object(
      'previous_visibility', v_old_visibility,
      'new_visibility', p_visibility
    )
  );

  return pg_catalog.jsonb_build_object(
    'track_id', p_track,
    'visibility', p_visibility,
    'changed', true
  );
end;
$function$;

create or replace function public.resolve_track_share_for_member(p_code text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track uuid;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to open this shared track.';
  end if;
  if not coalesce(public.is_account_active(v_user), false) then
    raise exception using errcode = '42501', message = 'This account is not active.';
  end if;
  if p_code is null or length(pg_catalog.btrim(p_code)) <> 8 then
    raise exception using errcode = 'P0002', message = 'Share link is invalid or inactive.';
  end if;

  select sl.track_id into v_track
    from public.track_share_links sl
   where sl.code = pg_catalog.upper(pg_catalog.btrim(p_code))
     and sl.is_active
     and sl.revoked_at is null
   limit 1;

  if not found then
    raise exception using errcode = 'P0002', message = 'Share link is invalid or inactive.';
  end if;

  if not coalesce(public.has_track_access(v_user, v_track), false) then
    raise exception using errcode = '42501',
      message = 'This track is not assigned to your account. Ask the Super Admin to grant access; share codes do not grant access.';
  end if;

  if not exists (
    select 1 from public.learning_tracks lt
     where lt.id = v_track and lt.archived_at is null
  ) then
    raise exception using errcode = 'P0002', message = 'Shared track is no longer available.';
  end if;

  return v_track;
end;
$function$;

revoke all on function public.admin_set_track_visibility(uuid, text)
  from public, anon, authenticated;
grant execute on function public.admin_set_track_visibility(uuid, text)
  to authenticated;

revoke all on function public.resolve_track_share_for_member(text)
  from public, anon, authenticated;
grant execute on function public.resolve_track_share_for_member(text)
  to authenticated;

notify pgrst, 'reload schema';

commit;

begin;

-- Make the platform-owned Python path discoverable as a curated catalogue entry.
-- The source and ownership guard prevents learner-created private imports from
-- being exposed by this migration.
update public.learning_tracks lt
   set visibility = 'public',
       updated_at = pg_catalog.now()
 where lt.archived_at is null
   and lt.source = 'ai_import'
   and pg_catalog.lower(lt.name) like '%python%'
   and exists (
     select 1
       from public.user_roles ur
      where ur.user_id = lt.owner_id
        and ur.role = 'super_admin'
   );

create or replace function public.enroll_public_track(p_track uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track_id uuid;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to add a learning track.';
  end if;

  if not public.is_account_active(v_user) then
    raise exception using errcode = '42501', message = 'Your account is not active.';
  end if;

  if p_track is null then
    raise exception using errcode = '22023', message = 'Choose a learning track.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      'follow_track.track_membership.' || p_track::text,
      0
    )
  );

  select lt.id
    into v_track_id
    from public.learning_tracks lt
   where lt.id = p_track
     and lt.visibility = 'public'
     and lt.archived_at is null
   for share;

  if v_track_id is null then
    raise exception using errcode = 'P0002',
      message = 'This track is not available in the public catalogue.';
  end if;

  if not exists (
    select 1 from public.profiles p where p.id = v_user
  ) then
    raise exception using errcode = 'P0002', message = 'Learner profile not found.';
  end if;

  insert into public.user_tracks(
    user_id, track_id, role, archived_at,
    admin_removed_at, admin_removed_by, admin_removed_reason
  )
  values (
    v_user, v_track_id, 'member', null, null, null, null
  )
  on conflict (user_id, track_id) do update
    set role = case
          when public.user_tracks.role = 'owner'
            then public.user_tracks.role
          else 'member'
        end,
        archived_at = null,
        admin_removed_at = null,
        admin_removed_by = null,
        admin_removed_reason = null;

  insert into public.track_progress(user_id, track_id)
  values (v_user, v_track_id)
  on conflict (user_id, track_id) do nothing;

  update public.profiles
     set active_track_id = v_track_id,
         updated_at = pg_catalog.now()
   where id = v_user;

  return v_track_id;
end;
$function$;

revoke all on function public.enroll_public_track(uuid) from public, anon;
grant execute on function public.enroll_public_track(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
begin;

-- The Auth create-user trigger creates the profile as SECURITY DEFINER.
-- The admin-auth function then upserts timezone/is_active using service_role.
-- That role had no table ACL on profiles, which caused create_user to delete
-- the Auth user in its rollback handler after the Auth request had succeeded.
grant select, insert, update on table public.profiles to service_role;

-- Deleting an Auth-only account (no profiles row) must be allowed to proceed.
-- Learner-owned tracks are reassigned and archived before deleting the profile,
-- so deleting a person cannot cascade-delete shared canonical track content.
create or replace function public.admin_prepare_user_deletion(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_actor_name text;
  v_track_count integer := 0;
  v_profile_exists boolean := false;
begin
  perform public.assert_super_admin();

  if p_user is null or p_user = v_actor then
    raise exception using errcode = '22023',
      message = 'Choose another user account to delete.';
  end if;

  if not exists (select 1 from auth.users where id = p_user) then
    raise exception using errcode = 'P0002',
      message = 'Auth account not found.';
  end if;

  select exists(select 1 from public.profiles where id = p_user)
    into v_profile_exists;

  if exists (
    select 1 from public.user_roles
     where user_id = p_user and role = 'super_admin'
  )
  and public.is_account_active(p_user)
  and (
    select count(*)
      from public.user_roles ur
      join public.profiles p on p.id = ur.user_id
     where ur.role = 'super_admin'
       and p.is_active
       and public.is_account_active(ur.user_id)
  ) <= 1 then
    raise exception using errcode = '55000',
      message = 'The last active Super Admin cannot be deleted.';
  end if;

  select display_name into v_actor_name
    from public.profiles
   where id = v_actor;

  if v_profile_exists then
    update public.learning_tracks
       set owner_id = v_actor,
           owner_display_name = coalesce(v_actor_name, 'Follow Track Admin'),
           archived_at = coalesce(archived_at, pg_catalog.now()),
           content_version = content_version + 1,
           updated_at = pg_catalog.now()
     where owner_id = p_user;
    get diagnostics v_track_count = row_count;

    update public.profiles
       set is_active = false,
           updated_at = pg_catalog.now()
     where id = p_user;
  end if;

  insert into public.admin_audit_logs(
    actor_id, action, target_user_id, target_type, target_id, "after", metadata
  )
  values (
    v_actor,
    'user_deletion_prepared',
    p_user,
    'user',
    p_user::text,
    jsonb_build_object(
      'profile_existed', v_profile_exists,
      'owned_tracks_reassigned_and_archived', v_track_count
    ),
    jsonb_build_object('auth_delete_pending', true)
  );

  return jsonb_build_object(
    'user_id', p_user,
    'profile_existed', v_profile_exists,
    'reassigned_tracks', v_track_count,
    'auth_delete_pending', true
  );
end;
$function$;

notify pgrst, 'reload schema';
commit;
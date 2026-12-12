begin;

create or replace function public.guard_last_super_admin()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid;
begin
  if tg_table_name = 'user_roles' then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('follow_track.super_admin.roster', 0)
    );
    if tg_op = 'DELETE' then
      v_user := old.user_id;
    else
      v_user := old.user_id;
      if new.role = old.role and new.user_id = old.user_id then
        return new;
      end if;
    end if;

    if old.role = 'super_admin'
       and public.is_account_active(v_user)
       and (
         select count(*)
           from public.user_roles ur
           join public.profiles p on p.id = ur.user_id
          where ur.role = 'super_admin'
            and p.is_active
            and public.is_account_active(ur.user_id)
       ) <= 1 then
      raise exception using errcode = '55000',
        message = 'The last active Super Admin cannot be removed or demoted.';
    end if;
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  elsif tg_table_name = 'profiles' then
    if tg_op = 'UPDATE' and old.is_active and not new.is_active
       and exists (
         select 1 from public.user_roles ur
          where ur.user_id = old.id and ur.role = 'super_admin'
       ) then
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('follow_track.super_admin.roster', 0)
      );
      if (
        select count(*)
          from public.user_roles ur
          join public.profiles p on p.id = ur.user_id
         where ur.role = 'super_admin'
           and p.is_active
           and public.is_account_active(ur.user_id)
      ) <= 1 then
        raise exception using errcode = '55000',
          message = 'The last active Super Admin cannot be deactivated.';
      end if;
    end if;
    return new;
  else
    if new.lifted_at is null
       and new.kind in ('suspended', 'deactivated')
       and public.is_account_active(new.user_id)
       and exists (
         select 1 from public.user_roles ur
          where ur.user_id = new.user_id and ur.role = 'super_admin'
       ) then
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('follow_track.super_admin.roster', 0)
      );
      if (
        select count(*)
          from public.user_roles ur
          join public.profiles p on p.id = ur.user_id
         where ur.role = 'super_admin'
           and p.is_active
           and public.is_account_active(ur.user_id)
      ) <= 1 then
        raise exception using errcode = '55000',
          message = 'The last active Super Admin cannot be suspended or deactivated.';
      end if;
    end if;
    return new;
  end if;
end;
$function$;

create or replace function public.admin_promote_super_admin(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_before jsonb;
  v_after jsonb;
begin
  perform public.assert_super_admin();
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.super_admin.roster', 0)
  );

  if p_user is null or not exists (
    select 1 from public.profiles p where p.id = p_user
  ) then
    raise exception using errcode = 'P0002', message = 'User profile not found.';
  end if;
  if not public.is_account_active(p_user) then
    raise exception using errcode = '42501',
      message = 'The target account is not active.';
  end if;

  select to_jsonb(ur) into v_before
    from public.user_roles ur
   where ur.user_id = p_user;

  insert into public.user_roles(user_id, role, granted_by)
  values (p_user, 'super_admin', auth.uid())
  on conflict (user_id) do update
    set role = 'super_admin',
        granted_by = auth.uid(),
        granted_at = pg_catalog.now();

  select to_jsonb(ur) into v_after
    from public.user_roles ur
   where ur.user_id = p_user;

  insert into public.admin_audit_logs(
    actor_id, action, target_user_id, target_type, target_id,
    "before", "after", metadata
  )
  values (
    auth.uid(), 'super_admin_granted', p_user, 'user', p_user::text,
    v_before, v_after, jsonb_build_object('role', 'super_admin')
  );
  return v_after;
end;
$function$;

create or replace function public.admin_transfer_super_admin(p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
begin
  perform public.assert_super_admin();

  if p_target is null or p_target = v_actor then
    raise exception using errcode = '22023',
      message = 'Choose another active user to receive Super Admin access.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.super_admin.roster', 0)
  );

  perform 1
    from public.profiles p
   where p.id = p_target
     and p.is_active
   for update;
  if not found or not public.is_account_active(p_target) then
    raise exception using errcode = '42501',
      message = 'The successor account must exist and be active.';
  end if;

  if exists (
    select 1 from public.user_roles ur
     where ur.user_id = p_target and ur.role = 'super_admin'
  ) then
    raise exception using errcode = '22023',
      message = 'The selected user is already a Super Admin.';
  end if;

  select to_jsonb(ur) into v_before
    from public.user_roles ur
   where ur.user_id = v_actor
     and ur.role = 'super_admin';
  if v_before is null then
    raise exception using errcode = '42501',
      message = 'The current account no longer has Super Admin access.';
  end if;

  insert into public.user_roles(user_id, role, granted_by)
  values (p_target, 'super_admin', v_actor);

  delete from public.user_roles ur
   where ur.user_id = v_actor
     and ur.role = 'super_admin';
  if not found then
    raise exception using errcode = '55000',
      message = 'The Super Admin handover could not be completed.';
  end if;

  select to_jsonb(ur) into v_after
    from public.user_roles ur
   where ur.user_id = p_target
     and ur.role = 'super_admin';

  insert into public.admin_audit_logs(
    actor_id, action, target_user_id, target_type, target_id,
    "before", "after", metadata
  )
  values (
    v_actor,
    'super_admin_transferred',
    p_target,
    'user',
    p_target::text,
    v_before,
    v_after,
    jsonb_build_object('from_user_id', v_actor, 'to_user_id', p_target)
  );

  return jsonb_build_object(
    'from_user_id', v_actor,
    'to_user_id', p_target,
    'role', 'super_admin',
    'transferred', true
  );
end;
$function$;

revoke all on function public.admin_transfer_super_admin(uuid) from public, anon;
grant execute on function public.admin_transfer_super_admin(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;

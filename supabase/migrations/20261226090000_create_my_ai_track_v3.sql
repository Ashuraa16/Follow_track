-- Direct owner creation for AI V3 tracks.
-- Only the authenticated owner can create/claim their own track. The RPC validates
-- the full curriculum, persists it, marks it approved, and creates membership atomically.
create or replace function public.create_my_ai_track_v3(p_curriculum jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_track_id uuid;
  v_owner_name text;
  v_content_hash text;
  v_admin_removed_at timestamptz;
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'Authentication required.';
  end if;

  if not public.is_account_active(v_user_id) then
    raise exception using errcode = '42501', message = 'Your account is not active.';
  end if;

  if jsonb_typeof(p_curriculum) is distinct from 'object'
     or p_curriculum->>'format' is distinct from 'follow-track-curriculum'
     or p_curriculum->>'schemaVersion' is distinct from '3'
     or jsonb_typeof(p_curriculum->'modules') is distinct from 'array'
     or jsonb_array_length(coalesce(p_curriculum->'modules', '[]'::jsonb)) = 0 then
    raise exception using errcode = '22023', message = 'Invalid V3 curriculum payload.';
  end if;

  perform public.validate_ai_curriculum_v3(p_curriculum);
  v_content_hash := private.track_import_sha256(p_curriculum);

  -- Serialize repeated clicks/retries for the same owner and curriculum.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user_id::text || ':' || v_content_hash, 0)
  );

  select lt.id, ut.admin_removed_at
    into v_track_id, v_admin_removed_at
    from public.learning_tracks lt
    left join public.user_tracks ut
      on ut.track_id = lt.id and ut.user_id = v_user_id
   where lt.owner_id = v_user_id
     and lt.content_hash = v_content_hash
   order by lt.created_at desc
   limit 1
   for update of lt;

  if v_track_id is not null and v_admin_removed_at is not null then
    raise exception using errcode = '42501',
      message = 'This track was removed by an administrator and cannot be re-added.';
  end if;

  if v_track_id is null then
    select coalesce(p.display_name, 'Learner')
      into v_owner_name
      from public.profiles p
     where p.id = v_user_id;

    insert into public.learning_tracks (
      owner_id, name, subtitle, description, owner_display_name,
      visibility, source, schema_version, content_version,
      approval_status, submitted_at, reviewed_at, reviewed_by,
      review_note, content_hash
    )
    values (
      v_user_id,
      left(coalesce(p_curriculum#>>'{track,name}', 'Learning track'), 100),
      left(coalesce(p_curriculum#>>'{track,subtitle}', ''), 160),
      coalesce(p_curriculum#>>'{track,description}', ''),
      coalesce(v_owner_name, 'Learner'),
      'private', 'ai_generated', 3, 0,
      'approved', now(), now(), null,
      'Automatically approved: created directly by the track owner.',
      v_content_hash
    )
    returning id into v_track_id;

    perform public.save_ai_track_v3(v_track_id, p_curriculum);
  else
    -- A prior pending V3 record from the older flow is promoted for its owner.
    update public.learning_tracks
       set approval_status = 'approved',
           submitted_at = coalesce(submitted_at, now()),
           reviewed_at = coalesce(reviewed_at, now()),
           reviewed_by = null,
           review_note = 'Automatically approved: created directly by the track owner.',
           updated_at = now()
     where id = v_track_id
       and owner_id = v_user_id;
  end if;

  insert into public.user_tracks (user_id, track_id, role, enrolled_at)
  values (v_user_id, v_track_id, 'owner', now())
  on conflict (user_id, track_id) do update
    set role = 'owner',
        archived_at = null,
        admin_removed_at = null,
        admin_removed_by = null,
        admin_removed_reason = null;

  insert into public.track_progress (user_id, track_id)
  values (v_user_id, v_track_id)
  on conflict (user_id, track_id) do nothing;

  return v_track_id;
end;
$function$;

revoke all on function public.create_my_ai_track_v3(jsonb) from public;
revoke all on function public.create_my_ai_track_v3(jsonb) from anon;
grant execute on function public.create_my_ai_track_v3(jsonb) to authenticated;

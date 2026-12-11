-- Add an authenticated member to a track through an active share link.
-- Progress is scoped to the importing user and is never copied from the owner.

begin;

create or replace function public.import_track_from_share(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track uuid;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to import this track.';
  end if;
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    raise exception using errcode = 'P0002', message = 'This shared track is no longer available.';
  end if;

  select sl.track_id
    into v_track
    from public.track_share_links as sl
    join public.user_tracks as owner_track
      on owner_track.user_id = sl.user_id
     and owner_track.track_id = sl.track_id
     and owner_track.role = 'owner'
     and owner_track.archived_at is null
    join public.learning_tracks as lt
      on lt.id = sl.track_id
     and lt.archived_at is null
   where sl.code = p_code
     and sl.is_active
     and sl.revoked_at is null
   limit 1
   for share of sl;

  if v_track is null then
    raise exception using errcode = 'P0002', message = 'This shared track is no longer available.';
  end if;

  insert into public.user_tracks as existing (user_id, track_id, role)
  values (v_user, v_track, 'member')
  on conflict (user_id, track_id) do update
    set archived_at = null
    where existing.archived_at is not null;

  insert into public.track_progress (user_id, track_id)
  values (v_user, v_track)
  on conflict (user_id, track_id) do nothing;

  update public.profiles
     set active_track_id = v_track,
         updated_at = pg_catalog.now()
   where id = v_user;

  if not found then
    raise exception using errcode = '23503', message = 'Your Follow Track profile is unavailable.';
  end if;

  return v_track;
end;
$function$;

revoke all on function public.import_track_from_share(text) from public, anon, authenticated;
grant execute on function public.import_track_from_share(text) to authenticated;

commit;

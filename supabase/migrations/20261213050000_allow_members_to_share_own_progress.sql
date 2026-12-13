-- Any active member can share their own progress for tracks assigned to them.
-- Share links remain scoped to the authenticated user and track.

create or replace function public.create_or_get_share_link(p_track uuid)
returns text language plpgsql security definer set search_path to ''
as $function$
declare v_user uuid := auth.uid(); v_code text; v_attempt integer;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501', message='An active account is required to share progress.';
  end if;
  perform 1 from public.user_tracks ut
    join public.learning_tracks lt on lt.id=ut.track_id
    where ut.user_id=v_user and ut.track_id=p_track
      and ut.archived_at is null and lt.archived_at is null
    for update of ut;
  if not found then
    raise exception using errcode='42501', message='You can only share progress for a track assigned to your account.';
  end if;
  select sl.code into v_code from public.track_share_links sl
    where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
  if found then return v_code; end if;
  for v_attempt in 1..5 loop
    v_code := private.generate_track_share_code();
    begin
      insert into public.track_share_links(user_id,track_id,code) values(v_user,p_track,v_code);
      return v_code;
    exception when unique_violation then
      select sl.code into v_code from public.track_share_links sl
        where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
      if found then return v_code; end if;
    end;
  end loop;
  raise exception using errcode='23505', message='Could not create a share link. Try again.';
end;
$function$;

create or replace function public.get_my_share_links()
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_user uuid := auth.uid(); v_links jsonb;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501', message='An active account is required to view share links.';
  end if;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'track_id',sl.track_id,'track_name',lt.name,'code',sl.code,
    'show_global_stats',sl.show_global_stats,'show_activity',sl.show_activity,
    'show_current_focus',sl.show_current_focus
  ) order by sl.created_at desc),'[]'::jsonb)
  into v_links
  from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.user_id=v_user and sl.is_active and sl.revoked_at is null
    and ut.archived_at is null and lt.archived_at is null;
  return v_links;
end;
$function$;

create or replace function public.regenerate_share_link(p_track uuid)
returns text language plpgsql security definer set search_path to ''
as $function$
declare
  v_user uuid := auth.uid(); v_code text; v_attempt integer;
  v_show_global boolean; v_show_activity boolean; v_show_focus boolean;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501', message='An active account is required to regenerate a share link.';
  end if;
  perform 1 from public.user_tracks ut join public.learning_tracks lt on lt.id=ut.track_id
    where ut.user_id=v_user and ut.track_id=p_track and ut.archived_at is null and lt.archived_at is null
    for update of ut;
  if not found then
    raise exception using errcode='42501', message='You can only share progress for a track assigned to your account.';
  end if;
  select sl.show_global_stats,sl.show_activity,sl.show_current_focus
    into v_show_global,v_show_activity,v_show_focus
    from public.track_share_links sl
    where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null
    for update;
  if not found then v_show_global:=true; v_show_activity:=true; v_show_focus:=false; end if;
  update public.track_share_links set is_active=false,revoked_at=pg_catalog.now()
    where user_id=v_user and track_id=p_track and is_active and revoked_at is null;
  for v_attempt in 1..5 loop
    v_code:=private.generate_track_share_code();
    begin
      insert into public.track_share_links(user_id,track_id,code,show_global_stats,show_activity,show_current_focus)
      values(v_user,p_track,v_code,v_show_global,v_show_activity,v_show_focus);
      return v_code;
    exception when unique_violation then null;
    end;
  end loop;
  raise exception using errcode='23505', message='Could not create a new share link. Try again.';
end;
$function$;

create or replace function public.revoke_share_link(p_track uuid)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_user uuid := auth.uid();
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501', message='An active account is required to stop sharing.';
  end if;
  perform 1 from public.user_tracks ut join public.learning_tracks lt on lt.id=ut.track_id
    where ut.user_id=v_user and ut.track_id=p_track and ut.archived_at is null and lt.archived_at is null
    for update of ut;
  if not found then
    raise exception using errcode='42501', message='You can only manage sharing for a track assigned to your account.';
  end if;
  update public.track_share_links sl set is_active=false,revoked_at=coalesce(sl.revoked_at,pg_catalog.now())
    where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
  return found;
end;
$function$;

create or replace function public.update_share_link_settings(
  p_track uuid,p_show_global boolean,p_show_activity boolean,p_show_focus boolean
)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_user uuid := auth.uid();
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501', message='An active account is required to update sharing settings.';
  end if;
  if p_show_global is null or p_show_activity is null or p_show_focus is null then
    raise exception using errcode='22023', message='All privacy settings are required.';
  end if;
  perform 1 from public.user_tracks ut join public.learning_tracks lt on lt.id=ut.track_id
    where ut.user_id=v_user and ut.track_id=p_track and ut.archived_at is null and lt.archived_at is null
    for update of ut;
  if not found then
    raise exception using errcode='42501', message='You can only manage sharing for a track assigned to your account.';
  end if;
  update public.track_share_links sl
    set show_global_stats=p_show_global,show_activity=p_show_activity,show_current_focus=p_show_focus
    where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
  if not found then
    raise exception using errcode='P0002', message='Active share link not found.';
  end if;
  return true;
end;
$function$;

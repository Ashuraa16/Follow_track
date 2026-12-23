-- Prevent a user who has been explicitly removed from an assigned track
-- from creating a new public share link for that track.
create or replace function public.create_or_get_share_link(p_track uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_code text;
  v_attempt integer;
begin
  if v_user is null or not public.is_account_active(v_user) then
    raise exception using errcode='42501',message='An active account is required to share progress.';
  end if;
  perform 1
  from public.user_tracks ut
  join public.learning_tracks lt on lt.id=ut.track_id
  where ut.user_id=v_user and ut.track_id=p_track
    and ut.archived_at is null and ut.admin_removed_at is null and lt.archived_at is null
  for update of ut;
  if not found then
    raise exception using errcode='42501',message='You can only share progress for a track assigned to your account.';
  end if;
  select sl.code into v_code from public.track_share_links sl
  where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
  if found then return v_code; end if;
  for v_attempt in 1..5 loop
    v_code:=private.generate_track_share_code();
    begin
      insert into public.track_share_links(user_id,track_id,code) values(v_user,p_track,v_code);
      return v_code;
    exception when unique_violation then
      select sl.code into v_code from public.track_share_links sl
      where sl.user_id=v_user and sl.track_id=p_track and sl.is_active and sl.revoked_at is null;
      if found then return v_code; end if;
    end;
  end loop;
  raise exception using errcode='23505',message='Could not create a share link. Try again.';
end;
$$;
revoke all on function public.create_or_get_share_link(uuid) from public;
grant execute on function public.create_or_get_share_link(uuid) to authenticated;

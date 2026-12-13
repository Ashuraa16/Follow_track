begin;

-- Canonical tracks are controlled only by Super Admin. owner_id is provenance, not authority.
drop policy if exists tracks_member on public.learning_tracks;
drop policy if exists super_admin_read on public.learning_tracks;
drop policy if exists super_admin_access_guard on public.learning_tracks;
create policy learning_tracks_read_admin_or_assigned
  on public.learning_tracks for select to authenticated
  using (public.is_super_admin() or public.has_track_access((select auth.uid()), id));
create policy learning_tracks_admin_insert
  on public.learning_tracks for insert to authenticated with check (public.is_super_admin());
create policy learning_tracks_admin_update
  on public.learning_tracks for update to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy learning_tracks_admin_delete
  on public.learning_tracks for delete to authenticated using (public.is_super_admin());

-- Membership is an admin-managed entitlement. Learners can only read their own membership.
drop policy if exists super_admin_access_guard on public.user_tracks;
drop policy if exists super_admin_read on public.user_tracks;
drop policy if exists user_tracks_self on public.user_tracks;
create policy user_tracks_read_self_or_admin
  on public.user_tracks for select to authenticated
  using (user_id = (select auth.uid()) or public.is_super_admin());
create policy user_tracks_admin_insert
  on public.user_tracks for insert to authenticated with check (public.is_super_admin());
create policy user_tracks_admin_update
  on public.user_tracks for update to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy user_tracks_admin_delete
  on public.user_tracks for delete to authenticated using (public.is_super_admin());

-- Only admins may mutate canonical curriculum content; assigned learners retain read access.
do $$
declare t text;
begin
  foreach t in array array['track_modules','track_topics','interview_questions','practice_tasks','topic_resources','workspace_items','workspace_sections'] loop
    execute format('drop policy if exists super_admin_access_guard on public.%I', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.is_super_admin()) with check (public.is_super_admin())', t || '_admin_manage_only', t);
  end loop;
end $$;

-- Restriction records are admin-controlled.
alter table public.track_access_restrictions enable row level security;
do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname='public' and tablename='track_access_restrictions' loop
    execute format('drop policy %I on public.track_access_restrictions', p.policyname);
  end loop;
end $$;
create policy track_access_restrictions_admin_only
  on public.track_access_restrictions for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());

-- Remove direct learner self-enrolment, self-removal, and the legacy import endpoint.
revoke all on function public.enroll_public_track(uuid) from public, anon, authenticated;
revoke all on function public.remove_track_from_library(uuid) from public, anon, authenticated;
revoke all on function public.import_learningquest_v1(jsonb) from public, anon, authenticated;

-- Submit validated content as a canonical track, without granting creator membership.
create or replace function public.is_track_owner(p_track uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select p_track is not null and public.is_super_admin((select auth.uid()))
$function$;

update public.user_tracks set role='member' where role='owner';
revoke all on function public.import_track_from_share(text) from public, anon, authenticated;

create or replace function public.submit_learningquest_v1(p_pack jsonb)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track uuid;
  v_was_member boolean := false;
  v_track_key text;
begin
  if v_user is null then raise exception using errcode='42501', message='Sign in before submitting a track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501', message='Your account is not active.'; end if;
  if p_pack is null or jsonb_typeof(p_pack->'track') <> 'object' then
    raise exception using errcode='22023', message='A valid learning track is required.';
  end if;
  v_track_key := md5(jsonb_build_object('name', btrim(p_pack->'track'->>'name'),
    'modules', coalesce(p_pack->'modules', '[]'::jsonb))::text);
  select exists(
    select 1 from public.learning_tracks lt
    join public.user_tracks ut on ut.track_id=lt.id and ut.user_id=v_user
    where lt.owner_id=v_user and lt.import_key=v_track_key
      and ut.admin_removed_at is null and ut.archived_at is null
  ) into v_was_member;
  v_track := public.import_learningquest_v1(p_pack);
  if not v_was_member then
    delete from public.track_progress where user_id=v_user and track_id=v_track;
    delete from public.user_tracks where user_id=v_user and track_id=v_track;
    update public.profiles set active_track_id=null, updated_at=pg_catalog.now()
      where id=v_user and active_track_id=v_track;
  end if;
  return v_track;
end;
$function$;
revoke all on function public.submit_learningquest_v1(jsonb) from public, anon;
grant execute on function public.submit_learningquest_v1(jsonb) to authenticated;

drop policy if exists workspace_items_owner_delete on public.workspace_items;
drop policy if exists workspace_items_owner_update on public.workspace_items;
drop policy if exists workspace_sections_owner_delete on public.workspace_sections;
drop policy if exists workspace_sections_owner_update on public.workspace_sections;

drop policy if exists super_admin_access_guard on public.track_share_links;
drop policy if exists track_share_links_owner_insert on public.track_share_links;
drop policy if exists track_share_links_owner_update on public.track_share_links;
drop policy if exists track_share_links_owner_select on public.track_share_links;
create policy track_share_links_admin_manage
  on public.track_share_links for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy track_share_links_read_self
  on public.track_share_links for select to authenticated
  using (user_id=(select auth.uid()) and public.has_track_access((select auth.uid()),track_id));

notify pgrst, 'reload schema';
commit;

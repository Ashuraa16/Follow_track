begin;

create unique index if not exists workspace_items_id_track_uidx
  on public.workspace_items(id, track_id);

create table if not exists public.workspace_item_progress (
  user_id uuid not null,
  track_id uuid not null,
  item_id uuid not null,
  status text not null default 'todo'
    check (status in ('todo', 'in_progress', 'done')),
  completed_at timestamptz,
  updated_at timestamptz not null default pg_catalog.now(),
  primary key (user_id, item_id),
  constraint workspace_item_progress_user_track_fkey
    foreign key (user_id, track_id)
    references public.user_tracks(user_id, track_id)
    on delete cascade,
  constraint workspace_item_progress_item_track_fkey
    foreign key (item_id, track_id)
    references public.workspace_items(id, track_id)
    on delete cascade
);

create index if not exists workspace_item_progress_track_user_idx
  on public.workspace_item_progress(track_id, user_id);

alter table public.workspace_item_progress enable row level security;

revoke all on table public.workspace_item_progress from public, anon, authenticated;
grant select on table public.workspace_item_progress to authenticated;

drop policy if exists workspace_item_progress_select_self
  on public.workspace_item_progress;
create policy workspace_item_progress_select_self
  on public.workspace_item_progress
  for select to authenticated
  using (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.user_tracks as ut
      where ut.user_id = (select auth.uid())
        and ut.track_id = workspace_item_progress.track_id
        and ut.archived_at is null
    )
  );

create or replace function public.set_workspace_item_progress(
  p_item uuid,
  p_status text
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track uuid;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to update workspace progress.';
  end if;
  if p_item is null or p_status is null or p_status not in ('todo', 'in_progress', 'done') then
    raise exception using errcode = '22023', message = 'A valid workspace item and status are required.';
  end if;

  select wi.track_id
    into v_track
    from public.workspace_items as wi
   where wi.id = p_item;
  if not found then
    raise exception using errcode = 'P0002', message = 'Workspace item not found.';
  end if;

  perform 1
    from public.user_tracks as ut
   where ut.user_id = v_user
     and ut.track_id = v_track
     and ut.archived_at is null
   for update;
  if not found then
    raise exception using errcode = '42501', message = 'Track access denied.';
  end if;

  insert into public.workspace_item_progress(user_id, track_id, item_id, status, completed_at)
  values (
    v_user,
    v_track,
    p_item,
    p_status,
    case when p_status = 'done' then pg_catalog.now() else null end
  )
  on conflict (user_id, item_id) do update
    set status = excluded.status,
        completed_at = excluded.completed_at,
        updated_at = pg_catalog.now();

  return true;
end;
$function$;

revoke all on function public.set_workspace_item_progress(uuid, text)
  from public, anon, authenticated;
grant execute on function public.set_workspace_item_progress(uuid, text)
  to authenticated;

create or replace function public.reset_track_progress(p_track uuid)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode = '42501', message = 'Track access denied.';
  end if;

  delete from public.topic_progress
   where user_id = v_user and track_id = p_track;
  delete from public.practice_task_progress
   where user_id = v_user and track_id = p_track;
  delete from public.interview_question_progress
   where user_id = v_user and track_id = p_track;
  delete from public.reward_claims
   where user_id = v_user and track_id = p_track;
  delete from public.workspace_item_progress
   where user_id = v_user and track_id = p_track;

  update public.track_progress
     set expected_revision = expected_revision + 1,
         updated_at = pg_catalog.now()
   where user_id = v_user and track_id = p_track;

  return true;
end;
$function$;

create or replace function public.remove_track_from_library(p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_membership_role text;
  v_other_members integer;
  v_revoked_links integer;
  v_deleted_activity_days integer;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Sign in to remove a track.';
  end if;
  if p_track is null then
    raise exception using errcode = '22023', message = 'A track ID is required.';
  end if;

  select lt.owner_id
    into v_owner
    from public.learning_tracks as lt
   where lt.id = p_track
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not available.';
  end if;

  select ut.role
    into v_membership_role
    from public.user_tracks as ut
   where ut.user_id = v_user
     and ut.track_id = p_track
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'This track is not in your library.';
  end if;

  if v_owner = v_user or v_membership_role = 'owner' then
    perform 1
      from public.user_tracks as ut
     where ut.track_id = p_track
       and ut.user_id <> v_user
     for update;

    select count(*)::integer
      into v_other_members
      from public.user_tracks as ut
     where ut.track_id = p_track
       and ut.user_id <> v_user
       and ut.archived_at is null;
    if v_other_members > 0 then
      raise exception using
        errcode = '55000',
        message = 'Transfer ownership or remove active members before removing this track from your library.';
    end if;
  end if;

  update public.profiles
     set active_track_id = null,
         updated_at = pg_catalog.now()
   where id = v_user
     and active_track_id = p_track;

  update public.track_share_links as sl
     set is_active = false,
         revoked_at = coalesce(sl.revoked_at, pg_catalog.now())
   where sl.user_id = v_user
     and sl.track_id = p_track
     and sl.is_active
     and sl.revoked_at is null;
  get diagnostics v_revoked_links = row_count;

  delete from public.user_activity_daily
   where user_id = v_user
     and track_id = p_track;
  get diagnostics v_deleted_activity_days = row_count;

  delete from public.user_tracks
   where user_id = v_user
     and track_id = p_track;
  if not found then
    raise exception using errcode = 'P0002', message = 'The track membership was not removed.';
  end if;

  return pg_catalog.jsonb_build_object(
    'track_id', p_track,
    'removed', true,
    'is_owner', v_owner = v_user or v_membership_role = 'owner',
    'membership_role', v_membership_role,
    'revoked_share_links', v_revoked_links,
    'deleted_activity_days', v_deleted_activity_days
  );
end;
$function$;

revoke all on function public.remove_track_from_library(uuid)
  from public, anon, authenticated;
grant execute on function public.remove_track_from_library(uuid)
  to authenticated;

notify pgrst, 'reload schema';

commit;

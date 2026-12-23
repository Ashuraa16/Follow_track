-- Keep the existing v1 progress-share contract intact while adding v2 AI curriculum support.
-- The wrapper dispatches by learning_tracks.schema_version and returns the same legacy
-- payload for v1 tracks. Public callers only execute the wrapper.

alter function public.get_track_share(text) rename to get_track_share_v1;

create or replace function public.get_track_share(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '3s'
as $$
declare
  v_link public.track_share_links%rowtype;
  v_track public.learning_tracks%rowtype;
  v_profile public.profiles%rowtype;
  v_enrolled timestamptz;
  v_modules jsonb;
  v_activity jsonb := '[]'::jsonb;
  v_updated timestamptz;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then return null; end if;
  select sl.* into v_link from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and ut.archived_at is null and ut.admin_removed_at is null and lt.archived_at is null limit 1;
  if not found then return null; end if;
  select * into v_track from public.learning_tracks where id=v_link.track_id and archived_at is null;
  if not found then return null; end if;
  if coalesce(v_track.schema_version,1) <> 2 then return public.get_track_share_v1(p_code); end if;
  select * into v_profile from public.profiles where id=v_link.user_id;
  if not found then return null; end if;
  select enrolled_at into v_enrolled from public.user_tracks
  where user_id=v_link.user_id and track_id=v_link.track_id and archived_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'position',m.position,'title',m.title,'summary',m.description,'studySeconds',null,
    'topics',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',ti.id,'title',ti.title,'parentId',ti.parent_item_id,'position',ti.position,
        'itemType',ti.item_type,'description',ti.description,'progressPercent',coalesce(tp.progress_percent,0),
        'status',coalesce(tp.status,'not_started'),
        'state',case when tp.status='completed' then 'completed' else coalesce(tp.status,'not_started') end,
        'completedAt',tp.completed_at,'mastery','learning'
      ) order by ti.position,ti.created_at,ti.id)
      from public.track_items ti
      left join public.track_item_progress tp on tp.item_id=ti.id and tp.user_id=v_link.user_id
      where ti.track_id=v_link.track_id and ti.parent_item_id=m.id
    ),'[]'::jsonb),'tasks','[]'::jsonb,'challenges','[]'::jsonb
  ) order by m.position,m.id),'[]'::jsonb)
  into v_modules from public.track_items m
  where m.track_id=v_link.track_id and m.parent_item_id is null and m.item_type='module';

  if v_link.show_activity then
    select coalesce(jsonb_agg(jsonb_build_object('day',d.day,'topicsCompleted',d.completed_count,
      'practiceCompleted',0,'interviewCompleted',0,'studySeconds',0,'xpEarned',0) order by d.day),'[]'::jsonb)
    into v_activity from (
      select (tp.completed_at at time zone coalesce(nullif(v_profile.timezone,''),'UTC'))::date::text as day,
             count(*)::integer as completed_count
      from public.track_item_progress tp join public.track_items ti on ti.id=tp.item_id
      where ti.track_id=v_link.track_id and tp.user_id=v_link.user_id
        and tp.status='completed' and tp.completed_at is not null group by 1
    ) d;
  end if;
  select max(tp.updated_at) into v_updated from public.track_item_progress tp
  join public.track_items ti on ti.id=tp.item_id where ti.track_id=v_link.track_id and tp.user_id=v_link.user_id;

  return jsonb_build_object('schemaVersion',2,
    'owner',jsonb_build_object('displayName',coalesce(v_profile.display_name,'Learner'),'username',v_profile.username,
      'avatarUrl',v_profile.avatar_url,'timezone',coalesce(nullif(v_profile.timezone,''),'UTC')),
    'track',jsonb_build_object('id',v_track.id,'name',v_track.name,'subtitle',v_track.subtitle,'enrolledAt',v_enrolled),
    'flags',jsonb_build_object('showGlobalStats',false,'showActivity',v_link.show_activity,'showCurrentFocus',v_link.show_current_focus),
    'modules',v_modules,'activity',v_activity,'sessions',jsonb_build_object('count',0,'totalSeconds',0),
    'global',null,'achievementsCount',0,'updatedAt',coalesce(v_updated,v_enrolled,now()));
end;
$$;

revoke all on function public.get_track_share_v1(text) from public, anon, authenticated;
revoke all on function public.get_track_share(text) from public;
grant execute on function public.get_track_share(text) to anon, authenticated;

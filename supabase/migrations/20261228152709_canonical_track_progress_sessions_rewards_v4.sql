
-- Canonical progress read/write, sessions and reward lifecycle for track storage V4.

alter table public.focus_sessions
  add column if not exists module_item_id uuid references public.track_items(id) on delete set null,
  add column if not exists activity_item_id uuid references public.track_items(id) on delete set null;

create index if not exists focus_sessions_module_item_idx on public.focus_sessions(module_item_id);
create index if not exists focus_sessions_activity_item_idx on public.focus_sessions(activity_item_id);

create or replace function public.get_track_item_progress(p_track uuid)
returns setof public.track_item_progress
language sql stable security definer set search_path=''
as $function$
  select p.* from public.track_item_progress p
  join public.track_items i on i.id=p.item_id
  where p.user_id=auth.uid() and i.track_id=p_track and public.is_track_member(p_track);
$function$;
revoke all on function public.get_track_item_progress(uuid) from public,anon;
grant execute on function public.get_track_item_progress(uuid) to authenticated;

create or replace function public.reset_track_item_progress_v4(p_track uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_deleted integer:=0;
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  delete from public.track_item_progress p using public.track_items i
  where p.item_id=i.id and i.track_id=p_track and p.user_id=v_user;
  get diagnostics v_deleted=row_count;
  update public.focus_sessions set status='abandoned',ended_at=now()
  where user_id=v_user and track_id=p_track and status='active';
  update public.track_progress set active_session_id=null,expected_revision=expected_revision+1,updated_at=now()
  where user_id=v_user and track_id=p_track;
  return jsonb_build_object('track_id',p_track,'deleted_progress_rows',v_deleted);
end;
$function$;
revoke all on function public.reset_track_item_progress_v4(uuid) from public,anon;
grant execute on function public.reset_track_item_progress_v4(uuid) to authenticated;

create or replace function public.start_focus_session_v4(
  p_track uuid,p_duration_seconds integer default 1800,p_title text default null,
  p_module_item uuid default null,p_activity_item uuid default null
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_row public.focus_sessions%rowtype;
  v_module_type text; v_activity_type text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required.'; end if;
  if not public.is_track_member(p_track) then raise exception using errcode='42501',message='Track access denied.'; end if;
  if p_duration_seconds is null or p_duration_seconds<1800 or p_duration_seconds>10800 then
    raise exception using errcode='22023',message='Session duration must be between 30 and 180 minutes.';
  end if;
  if p_module_item is not null then
    select item_type into v_module_type from public.track_items where id=p_module_item and track_id=p_track;
    if v_module_type is distinct from 'module' then
      raise exception using errcode='22023',message='Selected module does not belong to this track.';
    end if;
  end if;
  if p_activity_item is not null then
    select item_type into v_activity_type from public.track_items where id=p_activity_item and track_id=p_track;
    if not found or v_activity_type in ('module','section') then
      raise exception using errcode='22023',message='Selected activity does not belong to this track.';
    end if;
  end if;

  select s.* into v_row from public.focus_sessions s
  where s.user_id=v_user and s.track_id=p_track and s.status='active' limit 1;
  if found then return to_jsonb(v_row); end if;

  insert into public.focus_sessions(
    user_id,track_id,started_at,status,title,configured_duration_seconds,
    duration_seconds,module_item_id,activity_item_id,topics_completed
  )
  values(v_user,p_track,now(),'active',nullif(btrim(coalesce(p_title,'')),''),
    p_duration_seconds,p_duration_seconds,p_module_item,p_activity_item,0)
  returning * into v_row;

  update public.track_progress set active_session_id=v_row.id,updated_at=now()
  where user_id=v_user and track_id=p_track;
  return to_jsonb(v_row);
end;
$function$;
revoke all on function public.start_focus_session_v4(uuid,integer,text,uuid,uuid) from public,anon;
grant execute on function public.start_focus_session_v4(uuid,integer,text,uuid,uuid) to authenticated;

create or replace function public.set_focus_session_context_v4(
  p_session uuid,p_module_item uuid default null,p_activity_item uuid default null
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_track uuid; v_row public.focus_sessions%rowtype; v_type text;
begin
  select track_id into v_track from public.focus_sessions
  where id=p_session and user_id=v_user and status='active';
  if not found then raise exception using errcode='P0002',message='Active session not found.'; end if;
  if p_module_item is not null then
    select item_type into v_type from public.track_items where id=p_module_item and track_id=v_track;
    if v_type is distinct from 'module' then
      raise exception using errcode='22023',message='Selected module does not belong to this track.';
    end if;
  end if;
  if p_activity_item is not null then
    select item_type into v_type from public.track_items where id=p_activity_item and track_id=v_track;
    if not found or v_type in ('module','section') then
      raise exception using errcode='22023',message='Selected activity does not belong to this track.';
    end if;
  end if;
  update public.focus_sessions set module_item_id=p_module_item,activity_item_id=p_activity_item
  where id=p_session and user_id=v_user and status='active' returning * into v_row;
  return to_jsonb(v_row);
end;
$function$;
revoke all on function public.set_focus_session_context_v4(uuid,uuid,uuid) from public,anon;
grant execute on function public.set_focus_session_context_v4(uuid,uuid,uuid) to authenticated;

-- Attach old AI-imported module rewards to canonical module IDs.
with ranked_rewards as (
  select r.id,r.track_id,row_number() over(partition by r.track_id order by r.id)-1 rn
  from public.rewards r where r.trigger_type='module' and r.trigger_id is null
),
ranked_modules as (
  select i.id,i.track_id,row_number() over(partition by i.track_id order by i.position,i.id)-1 rn
  from public.track_items i where i.item_type='module'
),
mapping as (
  select rr.id,rm.id module_id from ranked_rewards rr
  join ranked_modules rm on rm.track_id=rr.track_id and rm.rn=rr.rn
)
update public.rewards r set trigger_id=m.module_id from mapping m where r.id=m.id;

create or replace function public.ensure_track_rewards_v4(p_track uuid)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_inserted integer:=0; v_rows integer:=0;
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  insert into public.rewards(track_id,trigger_type,trigger_id,title,description,icon,reason,kind,cost_label,source)
  select p_track,'module',m.id,'A little something for you',
    'Take a guilt-free 20–30 minute break after completing '||m.title||'. Choose something relaxing you genuinely enjoy.',
    (array['☕','🎧','🌿','🎮','✨'])[(m.position%5)+1],
    'You completed this module.','surprise',null,'fallback'
  from public.track_items m
  where m.track_id=p_track and m.item_type='module'
    and not exists(select 1 from public.rewards r where r.track_id=p_track and r.trigger_type='module' and r.trigger_id=m.id);
  get diagnostics v_rows=row_count; v_inserted:=v_inserted+v_rows;

  insert into public.rewards(track_id,trigger_type,trigger_id,title,description,icon,reason,kind,cost_label,source)
  select p_track,'track',null,'Your finish-line surprise',
    'Celebrate completing the entire learning track with a meaningful reward that fits your preferences and budget.',
    '🏆','You completed the full learning track.','grand',null,'fallback'
  where not exists(select 1 from public.rewards r where r.track_id=p_track and r.trigger_type='track');
  get diagnostics v_rows=row_count; v_inserted:=v_inserted+v_rows;
  return v_inserted;
end;
$function$;
revoke all on function public.ensure_track_rewards_v4(uuid) from public,anon;
grant execute on function public.ensure_track_rewards_v4(uuid) to authenticated;

create or replace function public.claim_track_reward_v4(p_track uuid,p_reward uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_reward public.rewards%rowtype;
  v_required integer:=0; v_done integer:=0; v_claimed_at timestamptz;
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  select * into v_reward from public.rewards where id=p_reward and track_id=p_track;
  if not found then raise exception using errcode='P0002',message='Reward not found.'; end if;

  if v_reward.trigger_type='module' then
    if v_reward.trigger_id is null then raise exception using errcode='55000',message='This reward has not been linked to a module.'; end if;
    with recursive descendants as (
      select id,parent_item_id,item_type,is_required from public.track_items where id=v_reward.trigger_id and track_id=p_track
      union all
      select c.id,c.parent_item_id,c.item_type,c.is_required from public.track_items c
      join descendants d on c.parent_item_id=d.id where c.track_id=p_track
    )
    select count(*) filter(where d.item_type not in ('module','section') and d.is_required),
      count(*) filter(where d.item_type not in ('module','section') and d.is_required and p.status='completed')
    into v_required,v_done from descendants d
    left join public.track_item_progress p on p.item_id=d.id and p.user_id=v_user;
  elsif v_reward.trigger_type='track' then
    with recursive descendants as (
      select i.id,i.parent_item_id,i.item_type,i.is_required from public.track_items i
      where i.track_id=p_track and i.item_type='module'
      union all
      select c.id,c.parent_item_id,c.item_type,c.is_required from public.track_items c
      join descendants d on c.parent_item_id=d.id where c.track_id=p_track
    )
    select count(*) filter(where d.item_type not in ('module','section') and d.is_required),
      count(*) filter(where d.item_type not in ('module','section') and d.is_required and p.status='completed')
    into v_required,v_done from descendants d
    left join public.track_item_progress p on p.item_id=d.id and p.user_id=v_user;
  else
    raise exception using errcode='55000',message='This reward type is not part of the canonical track route.';
  end if;

  if v_required=0 or v_done<v_required then raise exception using errcode='55000',message='This reward is still locked.'; end if;
  insert into public.reward_claims(user_id,reward_id,track_id,claimed_at)
  values(v_user,p_reward,p_track,now()) on conflict(user_id,reward_id) do nothing;
  select claimed_at into v_claimed_at from public.reward_claims where user_id=v_user and reward_id=p_reward;
  insert into public.learning_events(user_id,track_id,event_type,source_id,event_key,metadata)
  values(v_user,p_track,'reward_claimed',p_reward,'reward-claimed:'||p_reward::text,
    jsonb_build_object('rewardTitle',v_reward.title))
  on conflict(user_id,event_key) do nothing;
  return jsonb_build_object('reward_id',p_reward,'track_id',p_track,'claimed_at',v_claimed_at);
end;
$function$;
revoke all on function public.claim_track_reward_v4(uuid,uuid) from public,anon;
grant execute on function public.claim_track_reward_v4(uuid,uuid) to authenticated;

create or replace function public.export_track_v4(p_track uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_track public.learning_tracks%rowtype; v_modules jsonb; v_rewards jsonb;
begin
  if not public.is_track_member(p_track) then raise exception using errcode='42501',message='Track access denied.'; end if;
  select * into v_track from public.learning_tracks where id=p_track and archived_at is null;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  if v_track.schema_version<4 then raise exception using errcode='55000',message='Track content has not been migrated to canonical storage V4.'; end if;

  select coalesce(jsonb_agg(module_json order by module_position),'[]'::jsonb) into v_modules
  from (
    select m.position as module_position,
      jsonb_build_object('id',m.id::text,'number',m.position+1,'title',m.title,'summary',m.description,
        'topics',coalesce(a.topics,'[]'::jsonb),'questions',coalesce(a.questions,'[]'::jsonb),
        'tasks',coalesce(a.tasks,'[]'::jsonb),'activities',coalesce(a.activities,'[]'::jsonb)) module_json
    from public.track_items m
    left join lateral (
      with recursive descendants as (
        select ti.id,ti.parent_item_id,ti.item_key,ti.item_type,ti.title,ti.description,ti.position,
          ti.estimated_minutes,ti.is_required,ti.completion_criteria,ti.content,ti.resources,ti.dependencies,
          array[ti.position]::integer[] sort_path,
          case when ti.item_type='section' then ti.id else null::uuid end section_id,
          case when ti.item_type='section' then ti.title else null::text end section_title
        from public.track_items ti where ti.track_id=p_track and ti.parent_item_id=m.id
        union all
        select child.id,child.parent_item_id,child.item_key,child.item_type,child.title,child.description,child.position,
          child.estimated_minutes,child.is_required,child.completion_criteria,child.content,child.resources,child.dependencies,
          parent.sort_path||child.position,
          case when parent.item_type='section' then parent.id else parent.section_id end,
          case when parent.item_type='section' then parent.title else parent.section_title end
        from public.track_items child join descendants parent on child.parent_item_id=parent.id
        where child.track_id=p_track
      )
      select
        coalesce(jsonb_agg(jsonb_build_object('id',id::text,'parentId',parent_item_id::text,'key',item_key,'type',item_type,
          'title',title,'description',description,'position',position,'estimatedMinutes',estimated_minutes,'required',is_required,
          'completionCriteria',completion_criteria,'content',content,'resources',resources,'dependencies',dependencies,
          'sectionId',section_id::text,'sectionTitle',section_title) order by sort_path,id)
          filter(where item_type<>'section'),'[]'::jsonb) activities,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type in ('topic','subtopic','lesson','concept')),'[]'::jsonb) topics,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type in ('challenge','interview_question','question')),'[]'::jsonb) questions,
        coalesce(jsonb_agg(title order by sort_path,id) filter(where item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question')),'[]'::jsonb) tasks
      from descendants
    ) a on true
    where m.track_id=p_track and m.parent_item_id is null and m.item_type='module'
  ) modules;

  select coalesce(jsonb_agg(jsonb_build_object('id',r.id::text,'type',r.kind,'title',r.title,
    'description',r.description,'icon',r.icon,'triggerType',r.trigger_type,
    'triggerIndex',(select m.position from public.track_items m where m.id=r.trigger_id and m.track_id=p_track and m.item_type='module'),
    'reason',r.reason,'costLabel',r.cost_label,'source',r.source)
    order by r.trigger_type,r.title,r.id),'[]'::jsonb)
  into v_rewards from public.rewards r where r.track_id=p_track and r.trigger_type in ('module','track');

  return jsonb_build_object('format','learning-quest-content','schemaVersion',4,
    'track',jsonb_build_object('ownerName',v_track.owner_display_name,'name',v_track.name,
      'subtitle',v_track.subtitle,'description',v_track.description),
    'modules',v_modules,'coding','[]'::jsonb,'machine','[]'::jsonb,'rewards',v_rewards);
end;
$function$;

create or replace function public.export_track(p_track uuid)
returns jsonb language sql security definer set search_path=''
as $function$
  select public.export_track_v4(p_track);
$function$;

revoke all on function public.export_track_v4(uuid) from public,anon;
grant execute on function public.export_track_v4(uuid) to authenticated;
revoke all on function public.export_track(uuid) from public,anon;
grant execute on function public.export_track(uuid) to authenticated;

-- Public, read-only guest import for active shared links, plus authenticated merge of guest progress.
-- Track definitions remain shared; progress rows remain scoped to auth.uid().

create or replace function public.get_shared_track_guest_pack(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_track uuid;
  v_track_row public.learning_tracks%rowtype;
  v_modules jsonb;
  v_rewards jsonb;
  v_pack jsonb;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    raise exception using errcode='P0002', message='This shared track is no longer available.';
  end if;
  select sl.track_id into v_track
  from public.track_share_links sl
  join public.user_tracks owner_track on owner_track.user_id=sl.user_id and owner_track.track_id=sl.track_id
    and owner_track.role='owner' and owner_track.archived_at is null
  join public.learning_tracks lt on lt.id=sl.track_id and lt.archived_at is null and lt.approval_status='approved'
  where sl.code=p_code and sl.is_active and sl.revoked_at is null limit 1;
  if v_track is null then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select * into v_track_row from public.learning_tracks where id=v_track;
  select coalesce(jsonb_agg(jsonb_build_object(
    'number',m.position+1,'title',m.title,
    'topics',coalesce((select jsonb_agg(jsonb_build_object('title',root.title,'subtopics',coalesce((
      select jsonb_agg(child.title order by child.position,child.created_at,child.id)
      from public.track_topics child where child.parent_topic_id=root.id and child.track_id=v_track and child.module_id=m.id
    ),'[]'::jsonb)) order by root.position,root.created_at,root.id)
      from public.track_topics root where root.module_id=m.id and root.track_id=v_track and root.parent_topic_id is null),'[]'::jsonb),
    'questions',coalesce((select jsonb_agg(q.body order by q.position,q.id) from public.interview_questions q where q.module_id=m.id and q.track_id=v_track),'[]'::jsonb),
    'tasks',coalesce((select jsonb_agg(pt.body order by pt.position,pt.id) from public.practice_tasks pt where pt.module_id=m.id and pt.track_id=v_track),'[]'::jsonb)
  ) order by m.position,m.created_at,m.id),'[]'::jsonb) into v_modules from public.track_modules m where m.track_id=v_track;
  select coalesce(jsonb_agg(jsonb_build_object('id',r.id::text,'type',r.kind,'title',r.title,'description',r.description,'icon',r.icon,
    'triggerType',r.trigger_type,'triggerIndex',case when r.trigger_id is null then null else (select tm.position from public.track_modules tm where tm.id=r.trigger_id and tm.track_id=v_track) end,
    'reason',r.reason,'costLabel',r.cost_label) order by r.title,r.id),'[]'::jsonb)
    into v_rewards from public.rewards r where r.track_id=v_track and r.source='custom';
  v_pack:=jsonb_build_object('format','learning-quest-content','schemaVersion',1,
    'track',jsonb_build_object('ownerName',v_track_row.owner_display_name,'name',v_track_row.name,'subtitle',v_track_row.subtitle,'description',v_track_row.description),
    'modules',v_modules,'coding','[]'::jsonb,'machine','[]'::jsonb,'rewards',v_rewards);
  return jsonb_build_object('trackId',v_track,'pack',v_pack);
end;
$function$;
revoke all on function public.get_shared_track_guest_pack(text) from public;
grant execute on function public.get_shared_track_guest_pack(text) to anon, authenticated;

create or replace function public.merge_guest_track_progress(p_track uuid,p_progress jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_user uuid:=auth.uid(); v_item record; v_index integer; v_completed boolean; v_mastery text; v_state text; v_reviewed boolean; v_count integer:=0;
begin
  if v_user is null or not public.is_account_active(v_user) then raise exception using errcode='42501',message='An active signed-in account is required to sync guest progress.'; end if;
  if not exists(select 1 from public.user_tracks ut join public.learning_tracks lt on lt.id=ut.track_id and lt.archived_at is null where ut.user_id=v_user and ut.track_id=p_track and ut.archived_at is null) then
    raise exception using errcode='42501',message='Import or get this track assigned to your account before syncing guest progress.';
  end if;
  if jsonb_typeof(p_progress)<>'object' then raise exception using errcode='22023',message='Guest progress payload is invalid.'; end if;
  for v_item in with roots as (
    select t.id,t.module_id,m.position module_position,t.position topic_position,0 item_order,t.created_at,t.id sort_id from public.track_topics t join public.track_modules m on m.id=t.module_id and m.track_id=t.track_id where t.track_id=p_track and t.parent_topic_id is null
    union all select c.id,c.module_id,m.position,c.position,1,c.created_at,c.id from public.track_topics c join public.track_modules m on m.id=c.module_id and m.track_id=c.track_id where c.track_id=p_track and c.parent_topic_id is not null
  ) select id,row_number() over(order by module_position,topic_position,item_order,created_at,sort_id)-1 idx from roots loop
    v_index:=v_item.idx;
    select exists(select 1 from jsonb_array_elements_text(coalesce(p_progress->'topics','[]'::jsonb)) e where e::integer=v_index) into v_completed;
    v_mastery:=coalesce(p_progress->'topicMastery'->>v_index::text,'learning');
    if v_completed or v_mastery<>'learning' then
      insert into public.topic_progress(user_id,topic_id,track_id,completed_at,mastery,updated_at) values(v_user,v_item.id,p_track,case when v_completed then pg_catalog.now() else null end,v_mastery,pg_catalog.now())
      on conflict(user_id,topic_id) do update set completed_at=coalesce(public.topic_progress.completed_at,excluded.completed_at),mastery=case when excluded.mastery<>'learning' then excluded.mastery else public.topic_progress.mastery end,updated_at=pg_catalog.now(); v_count:=v_count+1;
    end if;
  end loop;
  for v_item in select q.id,row_number() over(order by m.position,q.position,q.id)-1 idx from public.interview_questions q join public.track_modules m on m.id=q.module_id and m.track_id=q.track_id where q.track_id=p_track loop
    v_state:=coalesce(p_progress->'questionStates'->>v_item.idx::text,'new');
    if v_state in ('practised','review') then insert into public.interview_question_progress(user_id,question_id,track_id,state,updated_at) values(v_user,v_item.id,p_track,v_state,pg_catalog.now())
      on conflict(user_id,question_id) do update set state=case when excluded.state='practised' then 'practised' else public.interview_question_progress.state end,updated_at=pg_catalog.now(); v_count:=v_count+1; end if;
  end loop;
  for v_item in select t.id,row_number() over(order by m.position,t.position,t.id)-1 idx from public.practice_tasks t join public.track_modules m on m.id=t.module_id and m.track_id=t.track_id where t.track_id=p_track loop
    select exists(select 1 from jsonb_array_elements_text(coalesce(p_progress->'completedTasks','[]'::jsonb)) e where e::integer=v_item.idx) into v_completed;
    v_reviewed:=coalesce(p_progress->'taskReviews'->>v_item.idx::text,'false')='true';
    if v_completed or v_reviewed then insert into public.practice_task_progress(user_id,task_id,track_id,completed_at,reviewed_at,updated_at) values(v_user,v_item.id,p_track,case when v_completed then pg_catalog.now() else null end,case when v_reviewed then pg_catalog.now() else null end,pg_catalog.now())
      on conflict(user_id,task_id) do update set completed_at=coalesce(public.practice_task_progress.completed_at,excluded.completed_at),reviewed_at=coalesce(public.practice_task_progress.reviewed_at,excluded.reviewed_at),updated_at=pg_catalog.now(); v_count:=v_count+1; end if;
  end loop;
  return jsonb_build_object('trackId',p_track,'rowsMerged',v_count);
end;
$function$;
revoke all on function public.merge_guest_track_progress(uuid,jsonb) from public;
grant execute on function public.merge_guest_track_progress(uuid,jsonb) to authenticated;
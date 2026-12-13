-- Preserve the strongest interview-question progress when guest data is reconciled.
create or replace function public.merge_guest_track_progress(p_track uuid,p_progress jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_user uuid:=auth.uid(); v_item record; v_index integer; v_completed boolean; v_mastery text; v_state text; v_reviewed boolean; v_count integer:=0;
begin
  if v_user is null or not public.is_account_active(v_user) then raise exception using errcode='42501',message='An active signed-in account is required to sync guest progress.'; end if;
  if not exists(select 1 from public.user_tracks ut join public.learning_tracks lt on lt.id=ut.track_id and lt.archived_at is null where ut.user_id=v_user and ut.track_id=p_track and ut.archived_at is null) then raise exception using errcode='42501',message='Import or get this track assigned to your account before syncing guest progress.'; end if;
  if jsonb_typeof(p_progress)<>'object' then raise exception using errcode='22023',message='Guest progress payload is invalid.'; end if;
  for v_item in with ordered_topics as (
    select root.id,root.module_id,m.position module_position,root.position root_position,0 item_order,root.created_at,root.id sort_id from public.track_topics root join public.track_modules m on m.id=root.module_id and m.track_id=root.track_id
    where root.track_id=p_track and root.parent_topic_id is null and not exists(select 1 from public.track_topics child where child.parent_topic_id=root.id and child.track_id=p_track and child.module_id=root.module_id)
    union all select child.id,child.module_id,m.position,root.position,1,child.created_at,child.id from public.track_topics root join public.track_topics child on child.parent_topic_id=root.id and child.track_id=root.track_id and child.module_id=root.module_id
    join public.track_modules m on m.id=root.module_id and m.track_id=root.track_id where root.track_id=p_track and root.parent_topic_id is null
  ) select id,row_number() over(order by module_position,root_position,item_order,created_at,sort_id)-1 idx from ordered_topics loop
    v_index:=v_item.idx;
    select exists(select 1 from jsonb_array_elements_text(coalesce(p_progress->'topics','[]'::jsonb)) e where e::integer=v_index) into v_completed;
    v_mastery:=coalesce(p_progress->'topicMastery'->>v_index::text,'learning');
    if v_completed or v_mastery<>'learning' then
      insert into public.topic_progress(user_id,topic_id,track_id,completed_at,mastery,updated_at) values(v_user,v_item.id,p_track,case when v_completed then pg_catalog.now() else null end,v_mastery,pg_catalog.now())
      on conflict(user_id,topic_id) do update set completed_at=coalesce(public.topic_progress.completed_at,excluded.completed_at),
        mastery=case when public.topic_progress.mastery='confident' or excluded.mastery='learning' then public.topic_progress.mastery when excluded.mastery='confident' then 'confident' else 'review' end,updated_at=pg_catalog.now();
      v_count:=v_count+1;
    end if;
  end loop;
  for v_item in select q.id,row_number() over(order by m.position,q.position,q.id)-1 idx from public.interview_questions q join public.track_modules m on m.id=q.module_id and m.track_id=q.track_id where q.track_id=p_track loop
    v_state:=coalesce(p_progress->'questionStates'->>v_item.idx::text,'new');
    if v_state in ('practised','review') then
      insert into public.interview_question_progress(user_id,question_id,track_id,state,updated_at) values(v_user,v_item.id,p_track,v_state,pg_catalog.now())
      on conflict(user_id,question_id) do update set state=case when public.interview_question_progress.state='practised' or excluded.state='new' then public.interview_question_progress.state when excluded.state='practised' then 'practised' else 'review' end,updated_at=pg_catalog.now();
      v_count:=v_count+1;
    end if;
  end loop;
  for v_item in select t.id,row_number() over(order by m.position,t.position,t.id)-1 idx from public.practice_tasks t join public.track_modules m on m.id=t.module_id and m.track_id=t.track_id where t.track_id=p_track loop
    select exists(select 1 from jsonb_array_elements_text(coalesce(p_progress->'completedTasks','[]'::jsonb)) e where e::integer=v_item.idx) into v_completed;
    v_reviewed:=coalesce(p_progress->'taskReviews'->>v_item.idx::text,'false')='true';
    if v_completed or v_reviewed then
      insert into public.practice_task_progress(user_id,task_id,track_id,completed_at,reviewed_at,updated_at) values(v_user,v_item.id,p_track,case when v_completed then pg_catalog.now() else null end,case when v_reviewed then pg_catalog.now() else null end,pg_catalog.now())
      on conflict(user_id,task_id) do update set completed_at=coalesce(public.practice_task_progress.completed_at,excluded.completed_at),reviewed_at=coalesce(public.practice_task_progress.reviewed_at,excluded.reviewed_at),updated_at=pg_catalog.now();
      v_count:=v_count+1;
    end if;
  end loop;
  return jsonb_build_object('trackId',p_track,'rowsMerged',v_count);
end;
$function$;
revoke all on function public.merge_guest_track_progress(uuid,jsonb) from public;
grant execute on function public.merge_guest_track_progress(uuid,jsonb) to authenticated;

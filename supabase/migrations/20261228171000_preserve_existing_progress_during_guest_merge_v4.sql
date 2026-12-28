
create or replace function public.merge_guest_track_progress_v4(p_track uuid,p_progress jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_pack jsonb; v_module jsonb; v_activity jsonb; v_type text;
  v_topics uuid[]:=array[]::uuid[]; v_questions uuid[]:=array[]::uuid[]; v_tasks uuid[]:=array[]::uuid[];
  v_index integer; v_id uuid; v_completed boolean; v_reviewed boolean;
  v_mastery text; v_question_state text; v_activity_status text; v_status text; v_merged integer:=0;
begin
  if v_user is null or not public.is_track_member(p_track) then
    raise exception using errcode='42501',message='Track access denied.';
  end if;
  if jsonb_typeof(p_progress) is distinct from 'object' then
    raise exception using errcode='22023',message='Guest progress payload is invalid.';
  end if;

  v_pack:=public.export_track_v4(p_track);
  for v_module in select value from jsonb_array_elements(coalesce(v_pack->'modules','[]'::jsonb)) loop
    for v_activity in select value from jsonb_array_elements(coalesce(v_module->'activities','[]'::jsonb)) loop
      v_id:=(v_activity->>'id')::uuid;
      v_type:=lower(coalesce(v_activity->>'type',''));
      if v_type in ('topic','subtopic','lesson','concept') then
        v_topics:=array_append(v_topics,v_id);
      elsif v_type in ('challenge','interview_question','question') then
        v_questions:=array_append(v_questions,v_id);
      else
        v_tasks:=array_append(v_tasks,v_id);
      end if;
    end loop;
  end loop;

  for v_index in 1..coalesce(array_length(v_topics,1),0) loop
    v_id:=v_topics[v_index];
    v_activity_status:=p_progress->'activityStatuses'->>v_id::text;
    v_completed:=coalesce((p_progress->'topics') @> to_jsonb(array[v_index-1]),false);
    v_mastery:=coalesce(
      case when jsonb_typeof(p_progress->'topicMastery')='array'
        then p_progress->'topicMastery'->>(v_index-1)
        else p_progress->'topicMastery'->>(v_index-1)::text end,
      'learning');
    v_status:=case
      when v_activity_status='review' then 'in_progress'
      when v_activity_status is not null then v_activity_status
      when v_completed or v_mastery='confident' then 'completed'
      when v_mastery in ('review','in_progress') then 'in_progress'
      else 'not_started' end;
    if v_status='not_started' then continue; end if;
    perform public.set_track_item_progress(p_track,v_id,v_status,
      case when v_status='completed' then 100 when v_status in ('in_progress','skipped','blocked') then 25 else 0 end,
      null,jsonb_build_object('category','topic','mastery',
        case when v_activity_status='review' or v_mastery='review' then 'review'
             when v_status='completed' then 'confident' else 'learning' end));
    v_merged:=v_merged+1;
  end loop;

  for v_index in 1..coalesce(array_length(v_questions,1),0) loop
    v_id:=v_questions[v_index];
    v_activity_status:=p_progress->'activityStatuses'->>v_id::text;
    v_question_state:=coalesce(
      case when jsonb_typeof(p_progress->'questionStates')='array'
        then p_progress->'questionStates'->>(v_index-1)
        else p_progress->'questionStates'->>(v_index-1)::text end,
      'new');
    v_status:=case
      when v_activity_status='review' then 'in_progress'
      when v_activity_status is not null then v_activity_status
      when v_question_state='practised' then 'completed'
      when v_question_state in ('review','in_progress') then 'in_progress'
      else 'not_started' end;
    if v_status='not_started' then continue; end if;
    perform public.set_track_item_progress(p_track,v_id,v_status,
      case when v_status='completed' then 100 when v_status in ('in_progress','skipped','blocked') then 25 else 0 end,
      null,jsonb_build_object('category','challenge','questionState',
        case when v_status='completed' then 'practised'
             when v_activity_status='review' or v_question_state='review' then 'review'
             when v_status='in_progress' then 'in_progress' else 'new' end));
    v_merged:=v_merged+1;
  end loop;

  for v_index in 1..coalesce(array_length(v_tasks,1),0) loop
    v_id:=v_tasks[v_index];
    v_activity_status:=p_progress->'activityStatuses'->>v_id::text;
    v_completed:=coalesce((p_progress->'completedTasks') @> to_jsonb(array[v_index-1]),false);
    v_reviewed:=coalesce(
      case when jsonb_typeof(p_progress->'taskReviews')='array'
        then p_progress->'taskReviews'->>(v_index-1)
        else p_progress->'taskReviews'->>(v_index-1)::text end,
      'false')='true';
    v_status:=case
      when v_activity_status='review' then 'in_progress'
      when v_activity_status is not null then v_activity_status
      when v_completed then 'completed'
      when v_reviewed then 'in_progress'
      else 'not_started' end;
    if v_status='not_started' then continue; end if;
    perform public.set_track_item_progress(p_track,v_id,v_status,
      case when v_status='completed' then 100 when v_status in ('in_progress','skipped','blocked') then 25 else 0 end,
      null,jsonb_build_object('category','practical','reviewed',
        (v_activity_status='review' or v_reviewed)));
    v_merged:=v_merged+1;
  end loop;

  return jsonb_build_object('track_id',p_track,'merged_items',v_merged);
end;
$function$;
revoke all on function public.merge_guest_track_progress_v4(uuid,jsonb) from public,anon;
grant execute on function public.merge_guest_track_progress_v4(uuid,jsonb) to authenticated;

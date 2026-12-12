begin;

-- Export the complete supported learning-track schema. Topics are represented
-- as objects with nested subtopics so import/export is lossless for the
-- currently persisted syllabus, questions, practice tasks, and custom rewards.
create or replace function public.export_track(p_track uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_track public.learning_tracks%rowtype;
  v_modules jsonb;
  v_rewards jsonb;
begin
  if not public.is_track_member(p_track) then
    raise exception using errcode='42501', message='Track access denied.';
  end if;
  select * into v_track from public.learning_tracks where id=p_track and archived_at is null;
  if not found then
    raise exception using errcode='P0002', message='Track not found.';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'number',m.position+1,
      'title',m.title,
      'topics',coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'title',root.title,
            'subtopics',coalesce((
              select jsonb_agg(child.title order by child.position,child.created_at,child.id)
              from public.track_topics child
              where child.parent_topic_id=root.id
                and child.track_id=p_track
                and child.module_id=m.id
            ),'[]'::jsonb)
          ) order by root.position,root.created_at,root.id
        )
        from public.track_topics root
        where root.module_id=m.id and root.track_id=p_track and root.parent_topic_id is null
      ),'[]'::jsonb),
      'questions',coalesce((
        select jsonb_agg(q.body order by q.position,q.id)
        from public.interview_questions q where q.module_id=m.id and q.track_id=p_track
      ),'[]'::jsonb),
      'tasks',coalesce((
        select jsonb_agg(pt.body order by pt.position,pt.id)
        from public.practice_tasks pt where pt.module_id=m.id and pt.track_id=p_track
      ),'[]'::jsonb)
    ) order by m.position,m.created_at,m.id
  ),'[]'::jsonb)
  into v_modules
  from public.track_modules m where m.track_id=p_track;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id',r.id::text,
      'type',r.kind,
      'title',r.title,
      'description',r.description,
      'icon',r.icon,
      'triggerType',r.trigger_type,
      'triggerIndex',case when r.trigger_id is null then null else (
        select tm.position from public.track_modules tm where tm.id=r.trigger_id and tm.track_id=p_track
      ) end,
      'reason',r.reason,
      'costLabel',r.cost_label
    ) order by r.title,r.id
  ),'[]'::jsonb)
  into v_rewards
  from public.rewards r
  where r.track_id=p_track and r.source='custom';

  return jsonb_build_object(
    'format','learning-quest-content',
    'schemaVersion',1,
    'track',jsonb_build_object(
      'ownerName',v_track.owner_display_name,
      'name',v_track.name,
      'subtitle',v_track.subtitle,
      'description',v_track.description
    ),
    'modules',v_modules,
    'coding','[]'::jsonb,
    'machine','[]'::jsonb,
    'rewards',v_rewards
  );
end;
$function$;

revoke all on function public.export_track(uuid) from public,anon;
grant execute on function public.export_track(uuid) to authenticated;

commit;

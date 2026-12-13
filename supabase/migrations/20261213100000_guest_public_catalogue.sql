begin;

-- Public guests can discover only tracks that the Super Admin has published.
-- This does not grant direct SELECT access to learning_tracks or curriculum tables.
create or replace function public.get_guest_public_tracks()
returns table (
  track_id uuid,
  name text,
  subtitle text,
  description text,
  owner_display_name text,
  content_version integer,
  created_at timestamptz,
  position integer
)
language sql
stable
security definer
set search_path = ''
as $function$
  select lt.id, lt.name, lt.subtitle, lt.description, lt.owner_display_name,
         lt.content_version, lt.created_at, lt.position
    from public.learning_tracks lt
   where lt.visibility = 'public'
     and lt.archived_at is null
   order by lt.position, lt.created_at desc, lt.id;
$function$;

create or replace function public.get_guest_public_track(p_track uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_track public.learning_tracks%rowtype;
  v_modules jsonb;
  v_rewards jsonb;
begin
  if p_track is null then
    raise exception using errcode = '22023', message = 'A track is required.';
  end if;

  select * into v_track
    from public.learning_tracks
   where id = p_track
     and visibility = 'public'
     and archived_at is null;

  if not found then
    raise exception using errcode = 'P0002', message = 'Public track not found.';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'number', m.position + 1,
      'title', m.title,
      'topics', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'title', root.title,
            'subtopics', coalesce((
              select jsonb_agg(child.title order by child.position, child.created_at, child.id)
                from public.track_topics child
               where child.parent_topic_id = root.id
                 and child.track_id = p_track
                 and child.module_id = m.id
            ), '[]'::jsonb)
          ) order by root.position, root.created_at, root.id
        )
          from public.track_topics root
         where root.module_id = m.id
           and root.track_id = p_track
           and root.parent_topic_id is null
      ), '[]'::jsonb),
      'questions', coalesce((
        select jsonb_agg(q.body order by q.position, q.id)
          from public.interview_questions q
         where q.module_id = m.id and q.track_id = p_track
      ), '[]'::jsonb),
      'tasks', coalesce((
        select jsonb_agg(pt.body order by pt.position, pt.id)
          from public.practice_tasks pt
         where pt.module_id = m.id and pt.track_id = p_track
      ), '[]'::jsonb)
    ) order by m.position, m.created_at, m.id
  ), '[]'::jsonb)
    into v_modules
    from public.track_modules m
   where m.track_id = p_track;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', r.id::text,
      'type', r.kind,
      'title', r.title,
      'description', r.description,
      'icon', r.icon,
      'triggerType', r.trigger_type,
      'triggerIndex', case when r.trigger_id is null then null else (
        select tm.position from public.track_modules tm
         where tm.id = r.trigger_id and tm.track_id = p_track
      ) end,
      'reason', r.reason,
      'costLabel', r.cost_label
    ) order by r.title, r.id
  ), '[]'::jsonb)
    into v_rewards
    from public.rewards r
   where r.track_id = p_track and r.source = 'custom';

  select jsonb_build_object(
    'modules', coalesce((
      select jsonb_agg(m.id order by m.position, m.created_at, m.id)
        from public.track_modules m
       where m.track_id = p_track
    ), '[]'::jsonb),
    'topics', coalesce((
      select jsonb_agg(t.topic_id order by t.module_position, t.module_created_at, t.module_id, t.root_position, t.root_created_at, t.root_id, t.child_position, t.child_created_at, t.child_id)
        from (
          select m.position as module_position,
                 m.created_at as module_created_at,
                 m.id as module_id,
                 root.position as root_position,
                 root.created_at as root_created_at,
                 root.id as root_id,
                 coalesce(child.position, 0) as child_position,
                 child.created_at as child_created_at,
                 coalesce(child.id, root.id) as child_id,
                 case when child.id is null then root.id else child.id end as topic_id
            from public.track_topics root
            join public.track_modules m
              on m.id = root.module_id and m.track_id = p_track
            left join public.track_topics child
              on child.parent_topic_id = root.id
             and child.track_id = p_track
             and child.module_id = m.id
           where root.track_id = p_track
             and root.parent_topic_id is null
        ) t
    ), '[]'::jsonb),
    'questions', coalesce((
      select jsonb_agg(q.id order by m.position, m.created_at, m.id, q.position, q.id)
        from public.interview_questions q
        join public.track_modules m on m.id = q.module_id and m.track_id = p_track
       where q.track_id = p_track
    ), '[]'::jsonb),
    'tasks', coalesce((
      select jsonb_agg(pt.id order by m.position, m.created_at, m.id, pt.position, pt.id)
        from public.practice_tasks pt
        join public.track_modules m on m.id = pt.module_id and m.track_id = p_track
       where pt.track_id = p_track
    ), '[]'::jsonb),
    'rewards', coalesce((
      select jsonb_agg(r.id order by r.title, r.id)
        from public.rewards r
       where r.track_id = p_track and r.source = 'custom'
    ), '[]'::jsonb)
  ) into v_entity_map;

  return jsonb_build_object(
    'format', 'learning-quest-content',
    'schemaVersion', 1,
    'contentVersion', v_track.content_version,
    'entityMap', v_entity_map,
    'track', jsonb_build_object(
      'ownerName', v_track.owner_display_name,
      'name', v_track.name,
      'subtitle', v_track.subtitle,
      'description', v_track.description
    ),
    'modules', v_modules,
    'coding', '[]'::jsonb,
    'machine', '[]'::jsonb,
    'rewards', v_rewards
  );
end;
$function$;

revoke all on function public.get_guest_public_tracks()
  from public, anon, authenticated;
revoke all on function public.get_guest_public_track(uuid)
  from public, anon, authenticated;
grant execute on function public.get_guest_public_tracks()
  to anon, authenticated;
grant execute on function public.get_guest_public_track(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;

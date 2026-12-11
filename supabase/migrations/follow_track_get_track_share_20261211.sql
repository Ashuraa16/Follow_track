begin;

create or replace function public.get_track_share(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  l public.track_share_links%rowtype;
  t public.learning_tracks%rowtype;
  p public.profiles%rowtype;
  v_enrolled timestamptz;
  v_updated timestamptz;
  v_modules jsonb;
  v_activity jsonb := '[]'::jsonb;
  v_global jsonb := null;
  v_sessions jsonb;
  v_achievements integer;
begin
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    return null;
  end if;

  select sl.*
    into l
    from public.track_share_links sl
    join public.user_tracks ut
      on ut.user_id = sl.user_id and ut.track_id = sl.track_id
    join public.learning_tracks lt
      on lt.id = sl.track_id
   where sl.code = p_code
     and sl.is_active
     and sl.revoked_at is null
     and ut.archived_at is null
     and lt.archived_at is null
   limit 1;
  if not found then
    return null;
  end if;

  select *
    into t
    from public.learning_tracks
   where id = l.track_id and archived_at is null;
  if not found then
    return null;
  end if;

  select *
    into p
    from public.profiles
   where id = l.user_id;
  if not found then
    return null;
  end if;

  select enrolled_at
    into v_enrolled
    from public.user_tracks
   where user_id = l.user_id
     and track_id = l.track_id
     and archived_at is null;

  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'id', m.id,
               'position', m.position,
               'title', m.title,
               'studySeconds', case
                 when l.show_activity then (
                   select coalesce(sum(fs.duration_seconds), 0)
                     from public.focus_sessions fs
                    where fs.user_id = l.user_id
                      and fs.track_id = l.track_id
                      and fs.module_id = m.id
                      and fs.status = 'finished'
                      and fs.ended_at is not null
                      and fs.duration_seconds >= 60
                 )
                 else null
               end,
               'topics', (
                 select coalesce(
                          jsonb_agg(
                            jsonb_build_object(
                              'id', tt.id,
                              'title', tt.title,
                              'parentId', tt.parent_topic_id,
                              'position', tt.position,
                              'completedAt', tp.completed_at,
                              'mastery', coalesce(tp.mastery, 'learning')
                            )
                            order by tt.position, tt.created_at, tt.id
                          ),
                          '[]'::jsonb
                        )
                   from public.track_topics tt
                   left join public.topic_progress tp
                     on tp.topic_id = tt.id
                    and tp.track_id = l.track_id
                    and tp.user_id = l.user_id
                  where tt.track_id = l.track_id
                    and tt.module_id = m.id
                    and tt.parent_topic_id is null
               ),
               'tasks', (
                 select coalesce(
                          jsonb_agg(
                            jsonb_build_object(
                              'id', pt.id,
                              'title', pt.body,
                              'completedAt', pp.completed_at
                            )
                            order by pt.position, pt.id
                          ),
                          '[]'::jsonb
                        )
                   from public.practice_tasks pt
                   left join public.practice_task_progress pp
                     on pp.task_id = pt.id
                    and pp.track_id = l.track_id
                    and pp.user_id = l.user_id
                  where pt.track_id = l.track_id
                    and pt.module_id = m.id
               ),
               'challenges', (
                 select coalesce(
                          jsonb_agg(
                            jsonb_build_object(
                              'id', q.id,
                              'title', q.body,
                              'state', coalesce(qp.state, 'new'),
                              'updatedAt', qp.updated_at
                            )
                            order by q.position, q.id
                          ),
                          '[]'::jsonb
                        )
                   from public.interview_questions q
                   left join public.interview_question_progress qp
                     on qp.question_id = q.id
                    and qp.track_id = l.track_id
                    and qp.user_id = l.user_id
                  where q.track_id = l.track_id
                    and q.module_id = m.id
               )
             )
             order by m.position, m.created_at, m.id
           ),
           '[]'::jsonb
         )
    into v_modules
    from public.track_modules m
   where m.track_id = l.track_id;

  if l.show_activity then
    select coalesce(
             jsonb_agg(
               jsonb_build_object(
                 'day', to_char(a.day, 'YYYY-MM-DD'),
                 'topicsCompleted', a.topics_completed,
                 'practiceCompleted', a.practice_completed,
                 'interviewCompleted', a.interview_completed,
                 'studySeconds', a.study_seconds,
                 'xpEarned', a.xp_earned
               )
               order by a.day
             ),
             '[]'::jsonb
           )
      into v_activity
      from public.user_activity_daily a
     where a.user_id = l.user_id
       and a.track_id = l.track_id;
  end if;

  if l.show_activity then
    select jsonb_build_object(
             'count', count(*),
             'totalSeconds', coalesce(sum(fs.duration_seconds), 0)
           )
      into v_sessions
      from public.focus_sessions fs
     where fs.user_id = l.user_id
       and fs.track_id = l.track_id
       and fs.status = 'finished'
       and fs.ended_at is not null
       and fs.duration_seconds >= 60;
  end if;

  if l.show_global_stats then
    select jsonb_build_object(
             'lifetimeXp', coalesce(s.lifetime_xp, 0),
             'currentStreak', coalesce(s.current_streak, 0),
             'longestStreak', coalesce(s.longest_streak, 0)
           )
      into v_global
      from public.user_stats s
     where s.user_id = l.user_id;
    v_global := coalesce(
      v_global,
      jsonb_build_object(
        'lifetimeXp', 0,
        'currentStreak', 0,
        'longestStreak', 0
      )
    );

    select count(*)::integer
      into v_achievements
      from public.user_achievements
     where user_id = l.user_id;
  end if;

  select greatest(
           coalesce((
             select max(tp.updated_at)
               from public.topic_progress tp
              where tp.user_id = l.user_id and tp.track_id = l.track_id
           ), l.created_at),
           coalesce((
             select max(pp.updated_at)
               from public.practice_task_progress pp
              where pp.user_id = l.user_id and pp.track_id = l.track_id
           ), l.created_at),
           coalesce((
             select max(qp.updated_at)
               from public.interview_question_progress qp
              where qp.user_id = l.user_id and qp.track_id = l.track_id
           ), l.created_at),
           coalesce((
             select max(fs.ended_at)
               from public.focus_sessions fs
              where fs.user_id = l.user_id
                and fs.track_id = l.track_id
                and fs.status = 'finished'
                and fs.ended_at is not null
           ), l.created_at),
           coalesce(v_enrolled, l.created_at),
           l.created_at
         )
    into v_updated;

  v_sessions := coalesce(
    v_sessions,
    jsonb_build_object('count', 0, 'totalSeconds', 0)
  );

  return jsonb_build_object(
    'owner', jsonb_build_object(
      'displayName', p.display_name,
      'username', p.username,
      'avatarUrl', case
        when p.avatar_removed_at is null then p.avatar_url
        else null
      end,
      'timezone', p.timezone
    ),
    'track', jsonb_build_object(
      'id', t.id,
      'name', t.name,
      'subtitle', t.subtitle,
      'enrolledAt', coalesce(v_enrolled, l.created_at)
    ),
    'flags', jsonb_build_object(
      'showGlobalStats', l.show_global_stats,
      'showActivity', l.show_activity,
      'showCurrentFocus', l.show_current_focus
    ),
    'modules', v_modules,
    'activity', v_activity,
    'sessions', case when l.show_activity then v_sessions else null end,
    'global', v_global,
    'achievementsCount', v_achievements,
    'updatedAt', v_updated
  );
end;
$function$;

revoke all on function public.get_track_share(text) from public, anon, authenticated;
grant execute on function public.get_track_share(text) to anon, authenticated;
alter function public.get_track_share(text) set statement_timeout = '3s';

notify pgrst, 'reload schema';

commit;

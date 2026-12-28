
create or replace function public.evaluate_achievements(p_user uuid default auth.uid())
returns integer language plpgsql security definer set search_path=''
as $function$
declare
  v_topics integer:=0; v_challenges integer:=0; v_practical integer:=0;
  v_activities integer:=0; v_modules integer:=0; v_tracks integer:=0;
  v_sessions integer:=0; v_streak integer:=0; v_xp integer:=0; v_new integer:=0;
begin
  if auth.uid() is null then raise exception using errcode='42501',message='Sign in.'; end if;
  if p_user is distinct from auth.uid() then raise exception using errcode='42501',message='Not authorized.'; end if;

  select count(*) into v_topics
  from public.track_item_progress p join public.track_items i on i.id=p.item_id
  where p.user_id=p_user and p.status='completed'
    and i.item_type in ('topic','subtopic','lesson','concept');
  select count(*) into v_challenges
  from public.track_item_progress p join public.track_items i on i.id=p.item_id
  where p.user_id=p_user and p.status='completed'
    and i.item_type in ('challenge','interview_question','question');
  select count(*) into v_practical
  from public.track_item_progress p join public.track_items i on i.id=p.item_id
  where p.user_id=p_user and p.status='completed'
    and i.item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question');
  v_activities:=v_topics+v_challenges+v_practical;

  select count(*) into v_sessions from public.focus_sessions
  where user_id=p_user and status='finished';
  select coalesce(current_streak,0),coalesce(lifetime_xp,0)
  into v_streak,v_xp from public.user_stats where user_id=p_user;

  select count(*) into v_modules
  from public.track_items m
  where m.item_type='module' and m.parent_item_id is null
    and exists(select 1 from public.track_items a
      where a.track_id=m.track_id and a.parent_item_id is not null
        and a.item_type not in ('module','section') and a.is_required)
    and not exists(
      with recursive descendants as (
        select id,parent_item_id,item_type,is_required from public.track_items where id=m.id
        union all
        select c.id,c.parent_item_id,c.item_type,c.is_required
        from public.track_items c join descendants d on c.parent_item_id=d.id
      )
      select 1 from descendants a
      where a.item_type not in ('module','section') and a.is_required
        and not exists(select 1 from public.track_item_progress p
          where p.user_id=p_user and p.item_id=a.id and p.status='completed')
    )
    and exists(select 1 from public.user_tracks ut
      where ut.user_id=p_user and ut.track_id=m.track_id
        and ut.archived_at is null and ut.admin_removed_at is null);

  select count(*) into v_tracks
  from public.user_tracks ut
  where ut.user_id=p_user and ut.archived_at is null and ut.admin_removed_at is null
    and exists(select 1 from public.track_items a
      where a.track_id=ut.track_id and a.item_type not in ('module','section') and a.is_required)
    and not exists(
      select 1 from public.track_items a
      where a.track_id=ut.track_id and a.item_type not in ('module','section') and a.is_required
        and not exists(select 1 from public.track_item_progress p
          where p.user_id=p_user and p.item_id=a.id and p.status='completed')
    );

  insert into public.user_achievements(user_id,achievement_id)
  select p_user,a.id from public.achievement_definitions a
  where case
    when a.kind in ('topics','topic_count') then v_topics>=a.target_value
    when a.kind in ('challenges','challenge_count') then v_challenges>=a.target_value
    when a.kind in ('practical','practical_count') then v_practical>=a.target_value
    when a.kind in ('activities','activity_count') then v_activities>=a.target_value
    when a.kind in ('sessions','session_count') then v_sessions>=a.target_value
    when a.kind in ('streak','day_streak') then v_streak>=a.target_value
    when a.kind in ('xp','experience_points') then v_xp>=a.target_value
    when a.kind in ('modules','module_count') then v_modules>=a.target_value
    when a.kind in ('tracks','track_count','track_complete') then v_tracks>=a.target_value
    when a.code='first_topic' then v_topics>=1
    when a.code='ten_topics' then v_topics>=10
    when a.code='first_session' then v_sessions>=1
    when a.code='seven_day_streak' then v_streak>=7
    else false end
  on conflict(user_id,achievement_id) do nothing;
  get diagnostics v_new=row_count;
  return v_new;
end;
$function$;

create or replace function public.admin_get_track_deletion_impact(p_track uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_track public.learning_tracks%rowtype;
begin
  perform public.assert_super_admin();
  if p_track is null then raise exception using errcode='22023',message='A track ID is required.'; end if;
  select * into v_track from public.learning_tracks where id=p_track;
  if not found then raise exception using errcode='P0002',message='Track not found.'; end if;
  return jsonb_build_object(
    'track_id',v_track.id,'track_name',v_track.name,'owner_id',v_track.owner_id,'owner_name',v_track.owner_display_name,
    'enrolled_users',(select count(*)::integer from public.user_tracks where track_id=p_track),
    'modules',(select count(*)::integer from public.track_items where track_id=p_track and item_type='module'),
    'topics',(select count(*)::integer from public.track_items where track_id=p_track and item_type in ('topic','subtopic','lesson','concept')),
    'tasks',(select count(*)::integer from public.track_items where track_id=p_track and item_type not in ('module','section','topic','subtopic','lesson','concept','challenge','interview_question','question')),
    'questions',(select count(*)::integer from public.track_items where track_id=p_track and item_type in ('challenge','interview_question','question')),
    'activities',(select count(*)::integer from public.track_items where track_id=p_track and item_type not in ('module','section')),
    'progress_records',(
      (select count(*) from public.track_progress where track_id=p_track)
      +(select count(*) from public.track_item_progress p join public.track_items i on i.id=p.item_id where i.track_id=p_track)
      +(select count(*) from public.workspace_item_progress where track_id=p_track)
      +(select count(*) from public.user_activity_daily where track_id=p_track)
    ),
    'focus_sessions',(select count(*)::integer from public.focus_sessions where track_id=p_track),
    'share_links',(select count(*)::integer from public.track_share_links where track_id=p_track)
  );
end;
$function$;

revoke all on function public.evaluate_achievements(uuid) from public,anon;
revoke all on function public.admin_get_track_deletion_impact(uuid) from public,anon;
grant execute on function public.evaluate_achievements(uuid) to authenticated;
grant execute on function public.admin_get_track_deletion_impact(uuid) to authenticated;

begin;

insert into public.league_seasons(name,starts_at,ends_at,is_active)
select 'December 2026 League', now() - interval '1 day', now() + interval '29 days', true
where not exists (
  select 1 from public.league_seasons where is_active=true
);

insert into public.league_memberships(user_id,season_id,league_tier_id,points)
select p.id,
       s.id,
       (select id from public.league_tiers where position=1),
       0
from public.profiles p
cross join public.league_seasons s
where s.is_active=true
on conflict(user_id,season_id) do nothing;

create or replace function public.evaluate_achievements(p_user uuid default auth.uid())
returns integer
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_topic_count integer;
  v_session_count integer;
  v_streak integer;
  v_new_count integer := 0;
begin
  if p_user is null then
    raise exception using errcode='42501', message='Sign in.';
  end if;

  select count(*) into v_topic_count
  from public.topic_progress
  where user_id=p_user and completed_at is not null;

  select count(*) into v_session_count
  from public.focus_sessions
  where user_id=p_user and status='finished';

  select coalesce(current_streak,0) into v_streak
  from public.user_stats
  where user_id=p_user;

  insert into public.user_achievements(user_id,achievement_id)
  select p_user,a.id
  from public.achievement_definitions a
  where
    (a.code='first_topic' and v_topic_count>=1)
    or (a.code='ten_topics' and v_topic_count>=10)
    or (a.code='first_session' and v_session_count>=1)
    or (a.code='seven_day_streak' and v_streak>=7)
  on conflict(user_id,achievement_id) do nothing;

  get diagnostics v_new_count=row_count;
  return v_new_count;
end;
$$;

grant execute on function public.evaluate_achievements(uuid) to authenticated;

commit;

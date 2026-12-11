begin;

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'profiles','user_preferences','learning_tracks','user_tracks','track_modules','track_topics','topic_resources',
    'practice_tasks','interview_questions','track_progress','topic_progress','topic_progress_history',
    'practice_task_progress','interview_question_progress','workspace_sections','workspace_items','focus_sessions',
    'learning_events','user_activity_daily','user_stats','rank_tiers','xp_transactions','league_seasons',
    'league_tiers','league_memberships','league_points_transactions','achievement_definitions','user_achievements',
    'achievement_claims','rewards','reward_claims','track_share_links'
  ]
  loop
    execute format('revoke all on table public.%I from anon, public', v_table);
  end loop;
end $$;

revoke all on function public.get_shared_progress(text) from public;
grant execute on function public.get_shared_progress(text) to anon;

notify pgrst, 'reload schema';

commit;

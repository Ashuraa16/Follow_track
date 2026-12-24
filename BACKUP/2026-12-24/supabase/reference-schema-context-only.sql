-- WARNING: This schema is for context only and is not meant to be run.
-- Table order and constraints may not be valid for execution.

CREATE TABLE public.profiles (
  id uuid NOT NULL,
  username text,
  display_name text NOT NULL DEFAULT 'Learner'::text,
  avatar_url text,
  timezone text NOT NULL DEFAULT 'UTC'::text,
  locale text NOT NULL DEFAULT 'en-US'::text,
  reward_preferences text,
  default_level text,
  default_goal text,
  active_track_id uuid,
  settings jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  avatar_removed_at timestamp with time zone,
  is_active boolean NOT NULL DEFAULT true,
  CONSTRAINT profiles_pkey PRIMARY KEY (id),
  CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id),
  CONSTRAINT profiles_active_track_fkey FOREIGN KEY (active_track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.user_preferences (
  user_id uuid NOT NULL,
  theme text NOT NULL DEFAULT 'dark'::text,
  language text NOT NULL DEFAULT 'en'::text,
  notifications jsonb NOT NULL DEFAULT '{}'::jsonb,
  settings jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT user_preferences_pkey PRIMARY KEY (user_id),
  CONSTRAINT user_preferences_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.learning_tracks (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL,
  name text NOT NULL,
  subtitle text NOT NULL DEFAULT ''::text,
  description text NOT NULL DEFAULT ''::text,
  owner_display_name text NOT NULL DEFAULT 'Learner'::text,
  visibility text NOT NULL DEFAULT 'private'::text,
  source text NOT NULL DEFAULT 'manual'::text,
  schema_version integer NOT NULL DEFAULT 1,
  content_version integer NOT NULL DEFAULT 1,
  position integer NOT NULL DEFAULT 0,
  archived_at timestamp with time zone,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  import_key text,
  approval_status text NOT NULL DEFAULT 'approved'::text CHECK (approval_status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])),
  submitted_at timestamp with time zone,
  reviewed_at timestamp with time zone,
  reviewed_by uuid,
  review_note text,
  content_hash text,
  curriculum_metadata jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(curriculum_metadata) = 'object'::text),
  CONSTRAINT learning_tracks_pkey PRIMARY KEY (id),
  CONSTRAINT learning_tracks_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id),
  CONSTRAINT learning_tracks_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id)
);
CREATE TABLE public.user_tracks (
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  role text NOT NULL DEFAULT 'owner'::text,
  enrolled_at timestamp with time zone NOT NULL DEFAULT now(),
  archived_at timestamp with time zone,
  admin_removed_at timestamp with time zone,
  admin_removed_by uuid,
  admin_removed_reason text,
  CONSTRAINT user_tracks_pkey PRIMARY KEY (user_id, track_id),
  CONSTRAINT user_tracks_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT user_tracks_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.track_modules (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  position integer NOT NULL DEFAULT 0,
  title text NOT NULL,
  summary text NOT NULL DEFAULT ''::text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  content_hash text,
  CONSTRAINT track_modules_pkey PRIMARY KEY (id),
  CONSTRAINT track_modules_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.track_topics (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  module_id uuid NOT NULL,
  parent_topic_id uuid,
  position integer NOT NULL DEFAULT 0,
  title text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  content_hash text,
  CONSTRAINT track_topics_pkey PRIMARY KEY (id),
  CONSTRAINT track_topics_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT track_topics_module_id_track_id_fkey FOREIGN KEY (module_id) REFERENCES public.track_modules(id),
  CONSTRAINT track_topics_module_id_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track_modules(track_id),
  CONSTRAINT track_topics_parent_topic_track_fkey FOREIGN KEY (parent_topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT track_topics_parent_topic_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id)
);
CREATE TABLE public.topic_resources (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  topic_id uuid NOT NULL,
  resource_type text NOT NULL DEFAULT 'link'::text,
  title text NOT NULL,
  url text,
  content text,
  position integer NOT NULL DEFAULT 0,
  CONSTRAINT topic_resources_pkey PRIMARY KEY (id),
  CONSTRAINT topic_resources_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT topic_resources_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_resources_topic_track_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_resources_topic_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id)
);
CREATE TABLE public.practice_tasks (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  module_id uuid NOT NULL,
  position integer NOT NULL DEFAULT 0,
  body text NOT NULL,
  CONSTRAINT practice_tasks_pkey PRIMARY KEY (id),
  CONSTRAINT practice_tasks_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT practice_tasks_module_id_track_id_fkey FOREIGN KEY (module_id) REFERENCES public.track_modules(id),
  CONSTRAINT practice_tasks_module_id_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track_modules(track_id)
);
CREATE TABLE public.interview_questions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  module_id uuid NOT NULL,
  position integer NOT NULL DEFAULT 0,
  body text NOT NULL,
  CONSTRAINT interview_questions_pkey PRIMARY KEY (id),
  CONSTRAINT interview_questions_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT interview_questions_module_id_track_id_fkey FOREIGN KEY (module_id) REFERENCES public.track_modules(id),
  CONSTRAINT interview_questions_module_id_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track_modules(track_id)
);
CREATE TABLE public.track_progress (
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  expected_revision integer NOT NULL DEFAULT 1,
  active_session_id uuid,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT track_progress_pkey PRIMARY KEY (user_id, track_id),
  CONSTRAINT track_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT track_progress_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT track_progress_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT track_progress_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id),
  CONSTRAINT track_progress_active_session_fkey FOREIGN KEY (active_session_id) REFERENCES public.focus_sessions(id),
  CONSTRAINT track_progress_active_session_fkey FOREIGN KEY (user_id) REFERENCES public.focus_sessions(user_id),
  CONSTRAINT track_progress_active_session_fkey FOREIGN KEY (track_id) REFERENCES public.focus_sessions(track_id)
);
CREATE TABLE public.topic_progress (
  user_id uuid NOT NULL,
  topic_id uuid NOT NULL,
  track_id uuid NOT NULL,
  completed_at timestamp with time zone,
  mastery text NOT NULL DEFAULT 'learning'::text CHECK (mastery = ANY (ARRAY['confident'::text, 'learning'::text, 'review'::text])),
  completed_by_topic_id uuid,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT topic_progress_pkey PRIMARY KEY (user_id, topic_id),
  CONSTRAINT topic_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT topic_progress_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_progress_track_topic_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_progress_track_topic_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id),
  CONSTRAINT topic_progress_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT topic_progress_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id),
  CONSTRAINT topic_progress_completed_by_topic_track_fkey FOREIGN KEY (completed_by_topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_progress_completed_by_topic_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id)
);
CREATE TABLE public.topic_progress_history (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  topic_id uuid NOT NULL,
  previous_completed_at timestamp with time zone,
  completed_at timestamp with time zone,
  previous_mastery text,
  mastery text,
  event_key text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT topic_progress_history_pkey PRIMARY KEY (id),
  CONSTRAINT topic_progress_history_user_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT topic_progress_history_track_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT topic_progress_history_topic_track_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT topic_progress_history_topic_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id)
);
CREATE TABLE public.practice_task_progress (
  user_id uuid NOT NULL,
  task_id uuid NOT NULL,
  track_id uuid NOT NULL,
  completed_at timestamp with time zone,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  reviewed_at timestamp with time zone,
  CONSTRAINT practice_task_progress_pkey PRIMARY KEY (user_id, task_id),
  CONSTRAINT practice_task_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT practice_task_progress_task_id_fkey FOREIGN KEY (task_id) REFERENCES public.practice_tasks(id),
  CONSTRAINT practice_task_progress_task_track_fkey FOREIGN KEY (task_id) REFERENCES public.practice_tasks(id),
  CONSTRAINT practice_task_progress_task_track_fkey FOREIGN KEY (track_id) REFERENCES public.practice_tasks(track_id),
  CONSTRAINT practice_task_progress_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT practice_task_progress_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id)
);
CREATE TABLE public.interview_question_progress (
  user_id uuid NOT NULL,
  question_id uuid NOT NULL,
  track_id uuid NOT NULL,
  state text NOT NULL DEFAULT 'new'::text CHECK (state = ANY (ARRAY['new'::text, 'practised'::text, 'review'::text])),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT interview_question_progress_pkey PRIMARY KEY (user_id, question_id),
  CONSTRAINT interview_question_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT interview_question_progress_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.interview_questions(id),
  CONSTRAINT interview_question_progress_question_track_fkey FOREIGN KEY (question_id) REFERENCES public.interview_questions(id),
  CONSTRAINT interview_question_progress_question_track_fkey FOREIGN KEY (track_id) REFERENCES public.interview_questions(track_id),
  CONSTRAINT interview_question_progress_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT interview_question_progress_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id)
);
CREATE TABLE public.workspace_sections (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  position integer NOT NULL DEFAULT 0,
  title text NOT NULL,
  kind text NOT NULL DEFAULT 'general'::text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT workspace_sections_pkey PRIMARY KEY (id),
  CONSTRAINT workspace_sections_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.workspace_items (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  section_id uuid NOT NULL,
  position integer NOT NULL DEFAULT 0,
  title text NOT NULL,
  status text NOT NULL DEFAULT 'todo'::text,
  body text,
  completed_at timestamp with time zone,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT workspace_items_pkey PRIMARY KEY (id),
  CONSTRAINT workspace_items_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT workspace_items_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.workspace_sections(id),
  CONSTRAINT workspace_items_section_track_fkey FOREIGN KEY (section_id) REFERENCES public.workspace_sections(id),
  CONSTRAINT workspace_items_section_track_fkey FOREIGN KEY (track_id) REFERENCES public.workspace_sections(track_id)
);
CREATE TABLE public.focus_sessions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  started_at timestamp with time zone NOT NULL DEFAULT now(),
  ended_at timestamp with time zone,
  duration_seconds integer,
  topics_completed integer NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'active'::text,
  paused_at timestamp with time zone,
  accumulated_paused_seconds integer NOT NULL DEFAULT 0,
  topic_id uuid,
  title text,
  configured_duration_seconds integer CHECK (configured_duration_seconds IS NULL OR configured_duration_seconds >= 1800 AND configured_duration_seconds <= 10800),
  module_id uuid,
  CONSTRAINT focus_sessions_pkey PRIMARY KEY (id),
  CONSTRAINT focus_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT focus_sessions_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT focus_sessions_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT focus_sessions_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id),
  CONSTRAINT focus_sessions_topic_track_fkey FOREIGN KEY (topic_id) REFERENCES public.track_topics(id),
  CONSTRAINT focus_sessions_topic_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_topics(track_id),
  CONSTRAINT focus_sessions_module_track_fkey FOREIGN KEY (module_id) REFERENCES public.track_modules(id),
  CONSTRAINT focus_sessions_module_track_fkey FOREIGN KEY (track_id) REFERENCES public.track_modules(track_id)
);
CREATE TABLE public.learning_events (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  track_id uuid,
  event_type text NOT NULL,
  source_id uuid,
  event_key text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT learning_events_pkey PRIMARY KEY (id),
  CONSTRAINT learning_events_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT learning_events_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT learning_events_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT learning_events_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id)
);
CREATE TABLE public.user_activity_daily (
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  day date NOT NULL,
  topics_completed integer NOT NULL DEFAULT 0,
  practice_completed integer NOT NULL DEFAULT 0,
  interview_completed integer NOT NULL DEFAULT 0,
  study_seconds integer NOT NULL DEFAULT 0,
  xp_earned integer NOT NULL DEFAULT 0,
  streak integer NOT NULL DEFAULT 0,
  CONSTRAINT user_activity_daily_pkey PRIMARY KEY (user_id, track_id, day),
  CONSTRAINT user_activity_daily_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT user_activity_daily_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.user_stats (
  user_id uuid NOT NULL,
  lifetime_xp integer NOT NULL DEFAULT 0,
  current_streak integer NOT NULL DEFAULT 0,
  longest_streak integer NOT NULL DEFAULT 0,
  active_days integer NOT NULL DEFAULT 0,
  last_activity_date date,
  rank_tier_id uuid,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT user_stats_pkey PRIMARY KEY (user_id),
  CONSTRAINT user_stats_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.rank_tiers (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE,
  minimum_xp integer NOT NULL UNIQUE,
  position integer NOT NULL UNIQUE,
  icon text,
  color text,
  CONSTRAINT rank_tiers_pkey PRIMARY KEY (id)
);
CREATE TABLE public.xp_transactions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  event_key text NOT NULL,
  event_type text NOT NULL,
  xp integer NOT NULL,
  source_id uuid,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT xp_transactions_pkey PRIMARY KEY (id),
  CONSTRAINT xp_transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.league_seasons (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name text NOT NULL,
  starts_at timestamp with time zone NOT NULL,
  ends_at timestamp with time zone NOT NULL,
  is_active boolean NOT NULL DEFAULT false,
  CONSTRAINT league_seasons_pkey PRIMARY KEY (id)
);
CREATE TABLE public.league_tiers (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name text NOT NULL,
  position integer NOT NULL UNIQUE,
  minimum_points integer NOT NULL UNIQUE,
  CONSTRAINT league_tiers_pkey PRIMARY KEY (id)
);
CREATE TABLE public.league_memberships (
  user_id uuid NOT NULL,
  season_id uuid NOT NULL,
  league_tier_id uuid NOT NULL,
  points integer NOT NULL DEFAULT 0,
  CONSTRAINT league_memberships_pkey PRIMARY KEY (user_id, season_id),
  CONSTRAINT league_memberships_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT league_memberships_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.league_seasons(id),
  CONSTRAINT league_memberships_league_tier_id_fkey FOREIGN KEY (league_tier_id) REFERENCES public.league_tiers(id)
);
CREATE TABLE public.league_points_transactions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  season_id uuid NOT NULL,
  event_key text NOT NULL,
  points integer NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT league_points_transactions_pkey PRIMARY KEY (id),
  CONSTRAINT league_points_transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT league_points_transactions_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.league_seasons(id)
);
CREATE TABLE public.achievement_definitions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  name text NOT NULL,
  description text NOT NULL,
  icon text,
  kind text NOT NULL DEFAULT 'milestone'::text,
  target_value integer NOT NULL DEFAULT 1,
  CONSTRAINT achievement_definitions_pkey PRIMARY KEY (id)
);
CREATE TABLE public.user_achievements (
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  earned_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT user_achievements_pkey PRIMARY KEY (user_id, achievement_id),
  CONSTRAINT user_achievements_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT user_achievements_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES public.achievement_definitions(id)
);
CREATE TABLE public.achievement_claims (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  event_key text NOT NULL,
  claimed_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT achievement_claims_pkey PRIMARY KEY (id),
  CONSTRAINT achievement_claims_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT achievement_claims_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES public.achievement_definitions(id)
);
CREATE TABLE public.rewards (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid,
  trigger_type text NOT NULL,
  trigger_id uuid,
  title text NOT NULL,
  description text NOT NULL,
  icon text,
  reason text,
  kind text NOT NULL DEFAULT 'milestone'::text,
  cost_label text,
  source text NOT NULL DEFAULT 'fallback'::text,
  CONSTRAINT rewards_pkey PRIMARY KEY (id),
  CONSTRAINT rewards_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.reward_claims (
  user_id uuid NOT NULL,
  reward_id uuid NOT NULL,
  track_id uuid,
  claimed_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT reward_claims_pkey PRIMARY KEY (user_id, reward_id),
  CONSTRAINT reward_claims_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT reward_claims_reward_id_fkey FOREIGN KEY (reward_id) REFERENCES public.rewards(id),
  CONSTRAINT reward_claims_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT reward_claims_reward_track_fkey FOREIGN KEY (reward_id) REFERENCES public.rewards(id),
  CONSTRAINT reward_claims_reward_track_fkey FOREIGN KEY (track_id) REFERENCES public.rewards(track_id),
  CONSTRAINT reward_claims_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT reward_claims_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id)
);
CREATE TABLE public.track_share_links (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  code text NOT NULL CHECK (code ~ '^[0-9A-Za-z]{8}$'::text),
  is_active boolean NOT NULL DEFAULT true,
  show_global_stats boolean NOT NULL DEFAULT true,
  show_activity boolean NOT NULL DEFAULT true,
  show_current_focus boolean NOT NULL DEFAULT false,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  revoked_at timestamp with time zone,
  CONSTRAINT track_share_links_pkey PRIMARY KEY (id),
  CONSTRAINT track_share_links_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT track_share_links_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id)
);
CREATE TABLE public.workspace_item_progress (
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  item_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'todo'::text CHECK (status = ANY (ARRAY['todo'::text, 'in_progress'::text, 'done'::text])),
  completed_at timestamp with time zone,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT workspace_item_progress_pkey PRIMARY KEY (user_id, item_id),
  CONSTRAINT workspace_item_progress_user_track_fkey FOREIGN KEY (user_id) REFERENCES public.user_tracks(user_id),
  CONSTRAINT workspace_item_progress_user_track_fkey FOREIGN KEY (track_id) REFERENCES public.user_tracks(track_id),
  CONSTRAINT workspace_item_progress_item_track_fkey FOREIGN KEY (item_id) REFERENCES public.workspace_items(id),
  CONSTRAINT workspace_item_progress_item_track_fkey FOREIGN KEY (track_id) REFERENCES public.workspace_items(track_id)
);
CREATE TABLE public.user_roles (
  user_id uuid NOT NULL,
  role text NOT NULL CHECK (role = 'super_admin'::text),
  granted_at timestamp with time zone NOT NULL DEFAULT now(),
  granted_by uuid,
  CONSTRAINT user_roles_pkey PRIMARY KEY (user_id),
  CONSTRAINT user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.account_restrictions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind = ANY (ARRAY['suspended'::text, 'deactivated'::text])),
  reason text,
  expires_at timestamp with time zone,
  created_by uuid NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  lifted_at timestamp with time zone,
  lifted_by uuid,
  CONSTRAINT account_restrictions_pkey PRIMARY KEY (id),
  CONSTRAINT account_restrictions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.track_access_restrictions (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  track_id uuid NOT NULL,
  reason text,
  expires_at timestamp with time zone,
  created_by uuid NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  lifted_at timestamp with time zone,
  lifted_by uuid,
  CONSTRAINT track_access_restrictions_pkey PRIMARY KEY (id),
  CONSTRAINT track_access_restrictions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  CONSTRAINT track_access_restrictions_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id)
);
CREATE TABLE public.admin_audit_logs (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  actor_id uuid NOT NULL,
  action text NOT NULL,
  target_user_id uuid,
  target_track_id uuid,
  target_type text,
  target_id text,
  before jsonb,
  after jsonb,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT admin_audit_logs_pkey PRIMARY KEY (id)
);
CREATE TABLE public.user_notifications (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  notification_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  read_at timestamp with time zone,
  archived_at timestamp with time zone,
  CONSTRAINT user_notifications_pkey PRIMARY KEY (id),
  CONSTRAINT user_notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id)
);
CREATE TABLE public.signup_approval_receipts (
  user_id uuid NOT NULL,
  receipt_hash text NOT NULL UNIQUE CHECK (receipt_hash ~ '^[0-9a-f]{64}$'::text),
  status text NOT NULL DEFAULT 'pending'::text CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'disapproved'::text])),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  approved_at timestamp with time zone,
  CONSTRAINT signup_approval_receipts_pkey PRIMARY KEY (user_id),
  CONSTRAINT signup_approval_receipts_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id)
);
CREATE TABLE public.user_capabilities (
  user_id uuid NOT NULL,
  special_user boolean NOT NULL DEFAULT false,
  granted_by uuid,
  granted_at timestamp with time zone,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT user_capabilities_pkey PRIMARY KEY (user_id),
  CONSTRAINT user_capabilities_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id),
  CONSTRAINT user_capabilities_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES auth.users(id)
);
CREATE TABLE public.admin_notifications (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  event_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  target_path text NOT NULL DEFAULT '/pages/admin/index.html'::text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  read_at timestamp with time zone,
  CONSTRAINT admin_notifications_pkey PRIMARY KEY (id)
);
CREATE TABLE public.account_event_notices (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  event_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  acknowledged_at timestamp with time zone,
  CONSTRAINT account_event_notices_pkey PRIMARY KEY (id)
);
CREATE TABLE public.track_items (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  track_id uuid NOT NULL,
  parent_item_id uuid,
  item_key text NOT NULL,
  item_type text NOT NULL,
  title text NOT NULL,
  description text NOT NULL DEFAULT ''::text,
  position integer NOT NULL DEFAULT 0 CHECK ("position" >= 0),
  estimated_minutes integer NOT NULL DEFAULT 0 CHECK (estimated_minutes >= 0),
  is_required boolean NOT NULL DEFAULT true,
  completion_criteria jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(completion_criteria) = 'array'::text),
  content jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(content) = 'object'::text),
  resources jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(resources) = 'array'::text),
  dependencies jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(dependencies) = 'array'::text),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT track_items_pkey PRIMARY KEY (id),
  CONSTRAINT track_items_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.learning_tracks(id),
  CONSTRAINT track_items_parent_fk FOREIGN KEY (parent_item_id) REFERENCES public.track_items(id),
  CONSTRAINT track_items_parent_fk FOREIGN KEY (track_id) REFERENCES public.track_items(track_id)
);
CREATE TABLE public.track_item_progress (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  item_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'not_started'::text CHECK (status = ANY (ARRAY['not_started'::text, 'in_progress'::text, 'completed'::text, 'skipped'::text, 'blocked'::text])),
  progress_percent integer NOT NULL DEFAULT 0 CHECK (progress_percent >= 0 AND progress_percent <= 100),
  notes text NOT NULL DEFAULT ''::text,
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(evidence) = 'object'::text),
  started_at timestamp with time zone,
  completed_at timestamp with time zone,
  revision integer NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT track_item_progress_pkey PRIMARY KEY (id),
  CONSTRAINT track_item_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id),
  CONSTRAINT track_item_progress_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.track_items(id)
);

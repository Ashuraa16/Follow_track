-- Follow Track hosted schema mirror
-- Existing legacy table: public.learning_quest_data
-- Approved final legacy name: public.follow_track_data

begin;

do $$
begin
  if to_regclass('public.follow_track_data') is null
     and to_regclass('public.learning_quest_data') is not null then
    alter table public.learning_quest_data rename to follow_track_data;
  end if;
end $$;

create schema if not exists private;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Learner',
  username text unique,
  avatar_url text,
  timezone text not null default 'UTC',
  locale text not null default 'en-US',
  reward_preferences text,
  default_level text,
  default_goal text,
  active_track_id uuid,
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.learning_tracks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null,
  subtitle text not null default '',
  description text not null default '',
  owner_display_name text not null default 'Learner',
  visibility text not null default 'private',
  source text not null default 'manual',
  schema_version integer not null default 1,
  content_version integer not null default 1,
  position integer not null default 0,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.user_tracks (
  user_id uuid not null references public.profiles(id) on delete cascade,
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  role text not null default 'owner',
  enrolled_at timestamptz not null default now(),
  archived_at timestamptz,
  primary key (user_id, track_id)
);

create table if not exists public.track_modules (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  position integer not null default 0,
  title text not null,
  summary text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, track_id)
);

create table if not exists public.track_topics (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  module_id uuid not null,
  parent_topic_id uuid,
  position integer not null default 0,
  title text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (module_id, track_id) references public.track_modules(id, track_id) on delete cascade
);

create table if not exists public.topic_resources (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  topic_id uuid not null,
  type text not null default 'link',
  title text not null,
  url text,
  content text,
  position integer not null default 0
);

create table if not exists public.practice_tasks (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  module_id uuid not null,
  position integer not null default 0,
  body text not null,
  foreign key (module_id, track_id) references public.track_modules(id, track_id) on delete cascade
);

create table if not exists public.interview_questions (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  module_id uuid not null,
  position integer not null default 0,
  body text not null,
  foreign key (module_id, track_id) references public.track_modules(id, track_id) on delete cascade
);

create table if not exists public.track_progress (
  user_id uuid not null references public.profiles(id) on delete cascade,
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  expected_revision integer not null default 1,
  active_session_id uuid,
  updated_at timestamptz not null default now(),
  primary key (user_id, track_id)
);

create table if not exists public.topic_progress (
  user_id uuid not null references public.profiles(id) on delete cascade,
  topic_id uuid not null,
  track_id uuid not null,
  completed_at timestamptz,
  mastery text not null default 'learning',
  updated_at timestamptz not null default now(),
  primary key (user_id, topic_id)
);

create table if not exists public.interview_question_progress (
  user_id uuid not null references public.profiles(id) on delete cascade,
  question_id uuid not null,
  track_id uuid not null,
  state text not null default 'new',
  updated_at timestamptz not null default now(),
  primary key (user_id, question_id)
);

create table if not exists public.practice_task_progress (
  user_id uuid not null references public.profiles(id) on delete cascade,
  task_id uuid not null,
  track_id uuid not null,
  completed_at timestamptz,
  reviewed_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (user_id, task_id)
);

create table if not exists public.focus_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  track_id uuid not null,
  started_at timestamptz not null,
  ended_at timestamptz,
  duration_seconds integer,
  topics_completed integer not null default 0,
  status text not null default 'active',
  foreign key (user_id, track_id) references public.user_tracks(user_id, track_id) on delete cascade
);

create table if not exists public.rewards (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  trigger_type text not null,
  trigger_id uuid,
  title text not null,
  description text not null,
  icon text,
  reason text,
  kind text not null default 'milestone',
  cost_label text,
  source text not null default 'fallback'
);

create table if not exists public.reward_claims (
  user_id uuid not null references public.profiles(id) on delete cascade,
  reward_id uuid not null references public.rewards(id) on delete cascade,
  track_id uuid not null,
  claimed_at timestamptz not null default now(),
  primary key (user_id, reward_id)
);

create table if not exists public.user_stats (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  lifetime_xp integer not null default 0,
  current_streak integer not null default 0,
  longest_streak integer not null default 0,
  last_activity_date date,
  updated_at timestamptz not null default now()
);

create table if not exists private.topic_progress_history (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  track_id uuid not null,
  topic_id uuid not null,
  previous_completed_at timestamptz,
  completed_at timestamptz,
  previous_mastery text,
  mastery text,
  event_key text not null,
  created_at timestamptz not null default now(),
  unique (user_id, event_key)
);

create table if not exists private.learning_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  track_id uuid,
  event_type text not null,
  source_id uuid,
  event_key text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (user_id, event_key)
);

create table if not exists private.xp_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  event_key text not null,
  event_type text not null,
  xp integer not null default 0,
  source_id uuid,
  created_at timestamptz not null default now(),
  unique (user_id, event_key)
);

create table if not exists private.user_activity_daily (
  user_id uuid not null,
  track_id uuid,
  day date not null,
  topics_completed integer not null default 0,
  practice_completed integer not null default 0,
  interview_completed integer not null default 0,
  study_seconds integer not null default 0,
  primary key (user_id, track_id, day)
);

create table if not exists private.league_points_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  event_key text not null,
  points integer not null default 0,
  created_at timestamptz not null default now(),
  unique (user_id, event_key)
);

create table if not exists private.achievement_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  achievement_id uuid not null,
  event_key text not null,
  claimed_at timestamptz not null default now(),
  unique (user_id, event_key)
);

alter table public.follow_track_data enable row level security;

revoke all on public.follow_track_data from public, anon, authenticated;

commit;

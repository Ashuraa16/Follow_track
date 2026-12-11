-- Idempotent database-integrity migration for project fhgnnmaftduhmojcehfc.
-- Keeps track content constraints while allowing a user's historical events to outlive membership.

begin;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.track_modules'::regclass and conname='track_modules_id_track_unique') then
    alter table public.track_modules add constraint track_modules_id_track_unique unique (id, track_id);
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.rewards'::regclass and conname='rewards_id_track_unique') then
    alter table public.rewards add constraint rewards_id_track_unique unique (id, track_id);
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.focus_sessions'::regclass and conname='focus_sessions_id_user_track_unique') then
    alter table public.focus_sessions add constraint focus_sessions_id_user_track_unique unique (id, user_id, track_id);
  end if;
end $$;

alter table public.focus_sessions
  add column if not exists topic_id uuid;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.focus_sessions'::regclass and conname='focus_sessions_topic_track_fkey') then
    alter table public.focus_sessions add constraint focus_sessions_topic_track_fkey
      foreign key (topic_id, track_id)
      references public.track_topics(id, track_id)
      on delete set null;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.profiles'::regclass and conname='profiles_active_track_fkey') then
    alter table public.profiles add constraint profiles_active_track_fkey
      foreign key (id, active_track_id)
      references public.user_tracks(user_id, track_id)
      on delete set null;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.track_progress'::regclass and conname='track_progress_active_session_fkey') then
    alter table public.track_progress add constraint track_progress_active_session_fkey
      foreign key (active_session_id, user_id, track_id)
      references public.focus_sessions(id, user_id, track_id)
      on delete set null;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.reward_claims'::regclass and conname='reward_claims_reward_track_fkey') then
    alter table public.reward_claims add constraint reward_claims_reward_track_fkey
      foreign key (reward_id, track_id)
      references public.rewards(id, track_id)
      on delete cascade;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.reward_claims'::regclass and conname='reward_claims_user_track_fkey') then
    alter table public.reward_claims add constraint reward_claims_user_track_fkey
      foreign key (user_id, track_id)
      references public.user_tracks(user_id, track_id)
      on delete cascade;
  end if;
end $$;

-- Historical events outlive a user's membership in a track.
alter table public.learning_events
  drop constraint if exists learning_events_user_track_fkey;

commit;

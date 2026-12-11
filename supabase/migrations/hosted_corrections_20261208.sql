-- Hosted follow track corrections, project fhgnnmaftduhmojcehfc.
-- Additive only: no tables or existing rows are dropped.

begin;

alter table public.track_topics drop constraint if exists track_topics_id_track_unique;
alter table public.track_topics add constraint track_topics_id_track_unique unique (id, track_id);

alter table public.practice_tasks drop constraint if exists practice_tasks_id_track_unique;
alter table public.practice_tasks add constraint practice_tasks_id_track_unique unique (id, track_id);

alter table public.interview_questions drop constraint if exists interview_questions_id_track_unique;
alter table public.interview_questions add constraint interview_questions_id_track_unique unique (id, track_id);

alter table public.workspace_sections drop constraint if exists workspace_sections_id_track_unique;
alter table public.workspace_sections add constraint workspace_sections_id_track_unique unique (id, track_id);

alter table public.topic_resources drop constraint if exists topic_resources_topic_track_fkey;
alter table public.topic_resources add constraint topic_resources_topic_track_fkey
  foreign key (topic_id, track_id)
  references public.track_topics(id, track_id)
  on delete cascade;

alter table public.track_progress drop constraint if exists track_progress_user_track_fkey;
alter table public.track_progress add constraint track_progress_user_track_fkey
  foreign key (user_id, track_id)
  references public.user_tracks(user_id, track_id)
  on delete cascade;

alter table public.topic_progress drop constraint if exists topic_progress_track_topic_fkey;
alter table public.topic_progress add constraint topic_progress_track_topic_fkey
  foreign key (topic_id, track_id)
  references public.track_topics(id, track_id)
  on delete cascade;

alter table public.topic_progress drop constraint if exists topic_progress_user_track_fkey;
alter table public.topic_progress add constraint topic_progress_user_track_fkey
  foreign key (user_id, track_id)
  references public.user_tracks(user_id, track_id)
  on delete cascade;

alter table public.practice_task_progress drop constraint if exists practice_task_progress_task_track_fkey;
alter table public.practice_task_progress add constraint practice_task_progress_task_track_fkey
  foreign key (task_id, track_id)
  references public.practice_tasks(id, track_id)
  on delete cascade;

alter table public.practice_task_progress drop constraint if exists practice_task_progress_user_track_fkey;
alter table public.practice_task_progress add constraint practice_task_progress_user_track_fkey
  foreign key (user_id, track_id)
  references public.user_tracks(user_id, track_id)
  on delete cascade;

alter table public.interview_question_progress drop constraint if exists interview_question_progress_question_track_fkey;
alter table public.interview_question_progress add constraint interview_question_progress_question_track_fkey
  foreign key (question_id, track_id)
  references public.interview_questions(id, track_id)
  on delete cascade;

alter table public.interview_question_progress drop constraint if exists interview_question_progress_user_track_fkey;
alter table public.interview_question_progress add constraint interview_question_progress_user_track_fkey
  foreign key (user_id, track_id)
  references public.user_tracks(user_id, track_id)
  on delete cascade;

alter table public.workspace_items drop constraint if exists workspace_items_section_track_fkey;
alter table public.workspace_items add constraint workspace_items_section_track_fkey
  foreign key (section_id, track_id)
  references public.workspace_sections(id, track_id)
  on delete cascade;

alter table public.focus_sessions drop constraint if exists focus_sessions_user_track_fkey;
alter table public.focus_sessions add constraint focus_sessions_user_track_fkey
  foreign key (user_id, track_id)
  references public.user_tracks(user_id, track_id)
  on delete cascade;

create index if not exists topic_progress_track_user_idx
  on public.topic_progress(track_id, user_id);
create index if not exists interview_question_progress_track_user_idx
  on public.interview_question_progress(track_id, user_id);
create index if not exists practice_task_progress_track_user_idx
  on public.practice_task_progress(track_id, user_id);
create index if not exists focus_sessions_track_user_started_idx
  on public.focus_sessions(track_id, user_id, started_at desc);
create index if not exists learning_events_track_user_created_idx
  on public.learning_events(track_id, user_id, created_at desc);
create index if not exists user_activity_daily_user_day_idx
  on public.user_activity_daily(user_id, day desc);

commit;

begin;

-- The guest migration compares a content version before applying index-based
-- progress. Keep that version authoritative for every exported curriculum row.
create or replace function public.bump_learning_track_content_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' then
    update public.learning_tracks
       set content_version = coalesce(content_version, 0) + 1,
           updated_at = pg_catalog.now()
     where id = old.track_id;
    return old;
  elsif tg_op = 'UPDATE' and old.track_id is distinct from new.track_id then
    update public.learning_tracks
       set content_version = coalesce(content_version, 0) + 1,
           updated_at = pg_catalog.now()
     where id = old.track_id;
    update public.learning_tracks
       set content_version = coalesce(content_version, 0) + 1,
           updated_at = pg_catalog.now()
     where id = new.track_id;
    return new;
  else
    update public.learning_tracks
       set content_version = coalesce(content_version, 0) + 1,
           updated_at = pg_catalog.now()
     where id = new.track_id;
    return new;
  end if;
end;
$function$;

create or replace function public.bump_learning_track_metadata_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.name is distinct from new.name
     or old.subtitle is distinct from new.subtitle
     or old.description is distinct from new.description
     or old.owner_display_name is distinct from new.owner_display_name
     or old.position is distinct from new.position then
    new.content_version := coalesce(old.content_version, 0) + 1;
  end if;
  return new;
end;
$function$;

drop trigger if exists learning_tracks_metadata_content_version on public.learning_tracks;
create trigger learning_tracks_metadata_content_version
before update of name, subtitle, description, owner_display_name, position
on public.learning_tracks
for each row execute function public.bump_learning_track_metadata_version();

drop trigger if exists track_modules_content_version on public.track_modules;
create trigger track_modules_content_version
after insert or update or delete on public.track_modules
for each row execute function public.bump_learning_track_content_version();

drop trigger if exists track_topics_content_version on public.track_topics;
create trigger track_topics_content_version
after insert or update or delete on public.track_topics
for each row execute function public.bump_learning_track_content_version();

drop trigger if exists interview_questions_content_version on public.interview_questions;
create trigger interview_questions_content_version
after insert or update or delete on public.interview_questions
for each row execute function public.bump_learning_track_content_version();

drop trigger if exists practice_tasks_content_version on public.practice_tasks;
create trigger practice_tasks_content_version
after insert or update or delete on public.practice_tasks
for each row execute function public.bump_learning_track_content_version();

drop trigger if exists rewards_content_version on public.rewards;
create trigger rewards_content_version
after insert or update or delete on public.rewards
for each row execute function public.bump_learning_track_content_version();

-- Preserve provenance so analytics can distinguish sessions imported from
-- browser-only guest state from sessions recorded in an authenticated session.
alter table public.focus_sessions
  add column if not exists origin text not null default 'native';

do $migration$
begin
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.focus_sessions'::regclass
       and conname = 'focus_sessions_origin_check'
  ) then
    alter table public.focus_sessions
      add constraint focus_sessions_origin_check
      check (origin in ('native', 'guest_import'));
  end if;
end;
$migration$;

create index if not exists focus_sessions_origin_idx
  on public.focus_sessions (origin, started_at desc);

create table if not exists public.guest_migration_receipts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  idempotency_key uuid not null,
  payload_hash text not null,
  result jsonb not null default '{}'::jsonb,
  completed_at timestamptz not null default now(),
  constraint guest_migration_receipts_hash_format
    check (payload_hash ~ '^[a-f0-9]{32}$'),
  constraint guest_migration_receipts_idempotency_unique
    unique (user_id, idempotency_key)
);

create index if not exists guest_migration_receipts_track_idx
  on public.guest_migration_receipts (user_id, track_id, completed_at desc);

alter table public.guest_migration_receipts enable row level security;
revoke all on table public.guest_migration_receipts from public, anon, authenticated;
grant all on table public.guest_migration_receipts to service_role;

create or replace function public.migrate_guest_track_progress(
  p_track uuid,
  p_idempotency_key uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track public.learning_tracks%rowtype;
  v_receipt public.guest_migration_receipts%rowtype;
  v_progress jsonb;
  v_hash text;
  v_module_ids uuid[];
  v_topic_ids uuid[];
  v_question_ids uuid[];
  v_task_ids uuid[];
  v_reward_ids uuid[];
  v_index integer;
  v_completed boolean;
  v_reviewed boolean;
  v_mastery text;
  v_question_state text;
  v_claimed boolean;
  v_session jsonb;
  v_active jsonb;
  v_started_at timestamptz;
  v_ended_at timestamptz;
  v_paused_at timestamptz;
  v_duration_seconds integer;
  v_configured_seconds integer;
  v_topics_completed integer;
  v_module_index integer;
  v_topic_index integer;
  v_module_id uuid;
  v_topic_id uuid;
  v_active_session_id uuid;
  v_active_session_skipped boolean := false;
  v_topics_migrated integer := 0;
  v_questions_migrated integer := 0;
  v_tasks_migrated integer := 0;
  v_rewards_migrated integer := 0;
  v_sessions_migrated integer := 0;
  v_sessions_skipped integer := 0;
begin
  if v_user is null then
    raise exception using errcode = 'P0001', message = 'Authentication required.';
  end if;
  if p_track is null or p_idempotency_key is null or p_payload is null then
    raise exception using errcode = '22023', message = 'Track, migration key, and progress payload are required.';
  end if;
  if pg_catalog.pg_column_size(p_payload) > 262144 then
    raise exception using errcode = '22023', message = 'Guest progress payload is too large.';
  end if;
  if pg_catalog.jsonb_typeof(p_payload) is distinct from 'object'
     or pg_catalog.jsonb_typeof(p_payload->'progress') is distinct from 'object' then
    raise exception using errcode = '22023', message = 'Invalid guest progress payload.';
  end if;
  if coalesce((p_payload->>'schemaVersion')::integer, 0) <> 1 then
    raise exception using errcode = '22023', message = 'Unsupported guest progress version.';
  end if;

  if not coalesce(public.is_account_active(v_user), false)
     or not coalesce(public.has_track_access(v_user, p_track), false) then
    raise exception using errcode = '42501', message = 'This track has not been assigned to your account.';
  end if;

  select * into v_track
    from public.learning_tracks
   where id = p_track
     and archived_at is null
   for share;

  if not found then
    raise exception using errcode = 'P0002', message = 'The assigned track is no longer available.';
  end if;

  if coalesce((p_payload->>'contentVersion')::integer, -1) <> coalesce(v_track.content_version, 0) then
    return pg_catalog.jsonb_build_object(
      'status', 'content_changed',
      'migrated', false,
      'message', 'Track content changed after the guest progress was saved. Local data was retained.'
    );
  end if;

  v_progress := p_payload->'progress';
  if pg_catalog.jsonb_typeof(coalesce(v_progress->'topics', '[]'::jsonb)) <> 'array'
     or pg_catalog.jsonb_typeof(coalesce(v_progress->'completedTasks', '[]'::jsonb)) <> 'array'
     or pg_catalog.jsonb_typeof(coalesce(v_progress->'sessions', '[]'::jsonb)) <> 'array' then
    raise exception using errcode = '22023', message = 'Guest progress contains an invalid list.';
  end if;
  if pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb)) > 2000
     or pg_catalog.jsonb_array_length(coalesce(v_progress->'completedTasks', '[]'::jsonb)) > 1000
     or pg_catalog.jsonb_array_length(coalesce(v_progress->'sessions', '[]'::jsonb)) > 100 then
    raise exception using errcode = '22023', message = 'Guest progress contains too many records.';
  end if;

  v_hash := pg_catalog.md5(p_payload::text);
  select * into v_receipt
    from public.guest_migration_receipts
   where user_id = v_user and idempotency_key = p_idempotency_key
   for update;

  if found then
    if v_receipt.track_id <> p_track or v_receipt.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'This migration key was already used for different progress.';
    end if;
    return v_receipt.result || pg_catalog.jsonb_build_object('already_completed', true);
  end if;

  select coalesce(pg_catalog.array_agg(m.id order by m.position, m.created_at, m.id), array[]::uuid[])
    into v_module_ids
    from public.track_modules m
   where m.track_id = p_track;

  -- Match the frontend flattenTopics() ordering: a parent with children is
  -- represented by its ordered children; a leaf parent represents itself.
  select coalesce(pg_catalog.array_agg(t.topic_id order by t.module_position, t.root_position, t.root_created_at, t.root_id, t.child_position, t.child_created_at, t.child_id), array[]::uuid[])
    into v_topic_ids
    from (
      select m.position as module_position,
             root.position as root_position,
             coalesce(child.position, 0) as child_position,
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
    ) t;

  select coalesce(pg_catalog.array_agg(q.id order by m.position, q.position, q.id), array[]::uuid[])
    into v_question_ids
    from public.interview_questions q
    join public.track_modules m on m.id = q.module_id and m.track_id = p_track
   where q.track_id = p_track;

  select coalesce(pg_catalog.array_agg(pt.id order by m.position, pt.position, pt.id), array[]::uuid[])
    into v_task_ids
    from public.practice_tasks pt
    join public.track_modules m on m.id = pt.module_id and m.track_id = p_track
   where pt.track_id = p_track;

  select coalesce(pg_catalog.array_agg(r.id order by r.title, r.id), array[]::uuid[])
    into v_reward_ids
    from public.rewards r
   where r.track_id = p_track and r.source = 'custom';

  if pg_catalog.jsonb_typeof(coalesce(v_progress->'topicMastery', '{}'::jsonb)) <> 'object'
     or pg_catalog.jsonb_typeof(coalesce(v_progress->'questionStates', '{}'::jsonb)) <> 'object'
     or pg_catalog.jsonb_typeof(coalesce(v_progress->'taskReviews', '{}'::jsonb)) <> 'object'
     or pg_catalog.jsonb_typeof(coalesce(v_progress->'claimed', '[]'::jsonb)) <> 'array' then
    raise exception using errcode = '22023', message = 'Guest progress contains invalid state maps.';
  end if;

  if exists (
    select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
     where x.value !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if pg_catalog.jsonb_typeof(v_session) <> 'object'
       or v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      v_sessions_skipped := v_sessions_skipped + 1;
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      v_sessions_skipped := v_sessions_skipped + 1;
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'sessions_skipped', v_sessions_skipped,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;
 or x.value::integer >= pg_catalog.cardinality(v_topic_ids)
  ) or exists (
    select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
     where x.value !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;
 or x.value::integer >= pg_catalog.cardinality(v_task_ids)
  ) or exists (
    select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
     where x.value !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;
 or x.value::integer >= pg_catalog.cardinality(v_reward_ids)
  ) then
    raise exception using errcode = '22023', message = 'Guest progress contains an out-of-range index.';
  end if;

  if exists (
    select 1 from pg_catalog.jsonb_each(coalesce(v_progress->'topicMastery', '{}'::jsonb)) x
     where x.key !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;

        or x.key::integer >= pg_catalog.cardinality(v_topic_ids)
        or x.value #>> '{}' not in ('learning', 'review', 'confident')
  ) or exists (
    select 1 from pg_catalog.jsonb_each(coalesce(v_progress->'questionStates', '{}'::jsonb)) x
     where x.key !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;

        or x.key::integer >= pg_catalog.cardinality(v_question_ids)
        or x.value #>> '{}' not in ('new', 'practised', 'review')
  ) or exists (
    select 1 from pg_catalog.jsonb_each(coalesce(v_progress->'taskReviews', '{}'::jsonb)) x
     where x.key !~ '^[0-9]+

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;

        or x.key::integer >= pg_catalog.cardinality(v_task_ids)
        or pg_catalog.jsonb_typeof(x.value) <> 'boolean'
  ) then
    raise exception using errcode = '22023', message = 'Guest progress contains invalid indexed state.';
  end if;

  -- Merge topics by stable database ID. Existing cloud completion is never
  -- undone; mastery is merged by the defined learning -> review -> confident rank.
  for v_index in 0..(pg_catalog.cardinality(v_topic_ids) - 1) loop
    select exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'topics', '[]'::jsonb)) x
       where x.value = v_index::text
    ) into v_completed;
    v_mastery := coalesce(v_progress->'topicMastery'->>v_index::text, 'learning');
    if v_mastery not in ('learning', 'review', 'confident') then
      raise exception using errcode = '22023', message = 'Guest topic mastery value is invalid.';
    end if;
    if v_completed or v_mastery <> 'learning' then
      insert into public.topic_progress (
        user_id, topic_id, track_id, completed_at, mastery, updated_at
      )
      values (
        v_user, v_topic_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        v_mastery, pg_catalog.now()
      )
      on conflict (user_id, topic_id) do update
        set completed_at = coalesce(public.topic_progress.completed_at, excluded.completed_at),
            mastery = case
              when case public.topic_progress.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                 >= case excluded.mastery
                when 'confident' then 3 when 'review' then 2 when 'learning' then 1 else 0 end
                then public.topic_progress.mastery
              else excluded.mastery
            end,
            updated_at = pg_catalog.now();
      v_topics_migrated := v_topics_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_question_ids) - 1) loop
    v_question_state := coalesce(v_progress->'questionStates'->>v_index::text, 'new');
    if v_question_state not in ('new', 'practised', 'review') then
      raise exception using errcode = '22023', message = 'Guest interview question state is invalid.';
    end if;
    if v_question_state <> 'new' then
      insert into public.interview_question_progress (
        user_id, question_id, track_id, state, updated_at
      )
      values (v_user, v_question_ids[v_index + 1], p_track, v_question_state, pg_catalog.now())
      on conflict (user_id, question_id) do update
        set state = case
          when case public.interview_question_progress.state
            when 'review' then 2 when 'practised' then 1 else 0 end
             >= case excluded.state
            when 'review' then 2 when 'practised' then 1 else 0 end
            then public.interview_question_progress.state
          else excluded.state
        end,
        updated_at = pg_catalog.now();
      v_questions_migrated := v_questions_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_task_ids) - 1) loop
    v_completed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'completedTasks', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    v_reviewed := coalesce((v_progress->'taskReviews'->>v_index::text)::boolean, false);
    if v_completed or v_reviewed then
      insert into public.practice_task_progress (
        user_id, task_id, track_id, completed_at, reviewed_at, updated_at
      )
      values (
        v_user, v_task_ids[v_index + 1], p_track,
        case when v_completed then pg_catalog.now() else null end,
        case when v_reviewed then pg_catalog.now() else null end,
        pg_catalog.now()
      )
      on conflict (user_id, task_id) do update
        set completed_at = coalesce(public.practice_task_progress.completed_at, excluded.completed_at),
            reviewed_at = coalesce(public.practice_task_progress.reviewed_at, excluded.reviewed_at),
            updated_at = pg_catalog.now();
      v_tasks_migrated := v_tasks_migrated + 1;
    end if;
  end loop;

  for v_index in 0..(pg_catalog.cardinality(v_reward_ids) - 1) loop
    v_claimed := exists (
      select 1 from pg_catalog.jsonb_array_elements_text(coalesce(v_progress->'claimed', '[]'::jsonb)) x
       where x.value = v_index::text
    );
    if v_claimed then
      insert into public.reward_claims (user_id, reward_id, track_id, claimed_at)
      values (v_user, v_reward_ids[v_index + 1], p_track, pg_catalog.now())
      on conflict (user_id, reward_id) do nothing;
      v_rewards_migrated := v_rewards_migrated + 1;
    end if;
  end loop;

  -- Import completed focus sessions with provenance. They do not award XP or
  -- alter streaks/activity totals; those are server-owned and are not trusted
  -- from a browser snapshot.
  for v_session in
    select value from pg_catalog.jsonb_array_elements(coalesce(v_progress->'sessions', '[]'::jsonb))
  loop
    if v_session->>'startedAt' is null or v_session->>'endedAt' is null
       or v_session->>'durationMs' is null then
      continue;
    end if;
    v_started_at := pg_catalog.to_timestamp((v_session->>'startedAt')::numeric / 1000.0);
    v_ended_at := pg_catalog.to_timestamp((v_session->>'endedAt')::numeric / 1000.0);
    if v_started_at < pg_catalog.now() - interval '90 days'
       or v_started_at > pg_catalog.now()
       or v_ended_at < v_started_at
       or v_ended_at > pg_catalog.now() + interval '5 minutes'
       or v_ended_at - v_started_at > interval '7 days' then
      continue;
    end if;
    v_duration_seconds := greatest(
      0,
      least(
        10800,
        floor((v_session->>'durationMs')::numeric / 1000)::integer,
        extract(epoch from (v_ended_at - v_started_at))::integer
      )
    );
    v_configured_seconds := greatest(1800, least(10800, v_duration_seconds));
    v_topics_completed := greatest(0, least(1000, coalesce((v_session->>'topicsCompleted')::integer, 0)));

    insert into public.focus_sessions (
      user_id, track_id, started_at, ended_at, duration_seconds,
      topics_completed, status, title, configured_duration_seconds, origin
    )
    values (
      v_user, p_track, v_started_at, v_ended_at, v_duration_seconds,
      v_topics_completed, 'finished', left(coalesce(v_session->>'title', 'Guest focus session'), 120),
      v_configured_seconds, 'guest_import'
    );
    v_sessions_migrated := v_sessions_migrated + 1;
  end loop;

  -- Restore a currently running guest timer only when the account has no
  -- existing active timer for this track.
  v_active := v_progress->'activeSession';
  if pg_catalog.jsonb_typeof(v_active) = 'object' then
    if exists (
      select 1 from public.focus_sessions
       where user_id = v_user and track_id = p_track and status = 'active'
    ) then
      v_active_session_skipped := true;
    elsif v_active->>'startedAt' is not null and v_active->>'configuredMs' is not null then
      v_started_at := pg_catalog.to_timestamp((v_active->>'startedAt')::numeric / 1000.0);
      v_configured_seconds := floor((v_active->>'configuredMs')::numeric / 1000)::integer;
      v_module_index := coalesce((v_active->>'moduleIndex')::integer, -1);
      v_topic_index := coalesce((v_active->>'topicIndex')::integer, -1);
      v_topics_completed := greatest(
        0,
        least(
          1000,
          pg_catalog.jsonb_array_length(coalesce(v_progress->'topics', '[]'::jsonb))
            - coalesce((v_active->>'topicsAtStart')::integer, 0)
        )
      );
      v_module_id := case when v_module_index between 0 and pg_catalog.cardinality(v_module_ids) - 1
        then v_module_ids[v_module_index + 1] else null end;
      v_topic_id := case when v_topic_index between 0 and pg_catalog.cardinality(v_topic_ids) - 1
        then v_topic_ids[v_topic_index + 1] else null end;
      v_paused_at := case when nullif(v_active->>'pausedAt', '') is null then null
        else pg_catalog.to_timestamp((v_active->>'pausedAt')::numeric / 1000.0) end;

      if v_started_at <= pg_catalog.now()
         and v_started_at >= pg_catalog.now() - interval '7 days'
         and v_configured_seconds between 1800 and 10800
         and (v_paused_at is null or v_paused_at <= pg_catalog.now()) then
        insert into public.focus_sessions (
          user_id, track_id, started_at, status, title,
          configured_duration_seconds, duration_seconds, module_id, topic_id,
          topics_completed, paused_at, accumulated_paused_seconds, origin
        )
        values (
          v_user, p_track, v_started_at, 'active',
          left(coalesce(v_active->>'title', 'Guest focus session'), 120),
          v_configured_seconds, v_configured_seconds, v_module_id, v_topic_id,
          v_topics_completed, v_paused_at,
          greatest(0, least(604800, coalesce((v_active->>'pausedMs')::numeric / 1000, 0)::integer)),
          'guest_import'
        )
        returning id into v_active_session_id;

        insert into public.track_progress (user_id, track_id, active_session_id, updated_at)
        values (v_user, p_track, v_active_session_id, pg_catalog.now())
        on conflict (user_id, track_id) do update
          set active_session_id = excluded.active_session_id,
              updated_at = pg_catalog.now();
        v_sessions_migrated := v_sessions_migrated + 1;
      else
        v_active_session_skipped := true;
      end if;
    else
      v_active_session_skipped := true;
    end if;
  end if;

  insert into public.guest_migration_receipts (
    user_id, track_id, idempotency_key, payload_hash, result
  )
  values (
    v_user, p_track, p_idempotency_key, v_hash,
    pg_catalog.jsonb_build_object(
      'status', 'completed',
      'migrated', true,
      'topics', v_topics_migrated,
      'questions', v_questions_migrated,
      'tasks', v_tasks_migrated,
      'rewards', v_rewards_migrated,
      'sessions', v_sessions_migrated,
      'active_session_id', v_active_session_id,
      'active_session_skipped', v_active_session_skipped,
      'xp_awarded', 0
    )
  )
  returning * into v_receipt;

  return v_receipt.result;
end;
$function$;

revoke all on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.migrate_guest_track_progress(uuid, uuid, jsonb)
  to authenticated;

notify pgrst, 'reload schema';

commit;

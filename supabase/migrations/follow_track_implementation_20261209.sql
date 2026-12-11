-- Additive implementation migration for Follow Track.
-- Preserves existing data and adds missing case-insensitive profile and timer safeguards.

begin;

alter table public.profiles
  add column if not exists timezone text not null default 'UTC',
  add column if not exists locale text not null default 'en-US',
  add column if not exists avatar_removed_at timestamptz;

update public.profiles
set username = lower(trim(username))
where username is not null
  and username <> lower(trim(username));

do $$
begin
  if exists (
    select 1
    from public.profiles
    group by lower(username)
    having count(*) > 1
  ) then
    raise exception 'Cannot create case-insensitive username uniqueness: duplicate usernames exist';
  end;
end $$;

create unique index if not exists profiles_username_case_insensitive_idx
  on public.profiles(lower(username))
  where username is not null;

alter table public.focus_sessions
  add column if not exists paused_at timestamptz,
  add column if not exists accumulated_paused_seconds integer not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.focus_sessions'::regclass
      and conname = 'focus_sessions_duration_check'
  ) then
    alter table public.focus_sessions
      add constraint focus_sessions_duration_check
      check (duration_seconds is null or duration_seconds >= 0);
  end;
end $$;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.focus_sessions'::regclass
      and conname = 'focus_sessions_paused_seconds_check'
  ) then
    alter table public.focus_sessions
      add constraint focus_sessions_paused_seconds_check
      check (accumulated_paused_seconds >= 0);
  end;
end $$;

alter table public.learning_tracks
  add column if not exists import_key text;

create unique index if not exists learning_tracks_owner_import_key_idx
  on public.learning_tracks(owner_id, import_key)
  where import_key is not null;

commit;

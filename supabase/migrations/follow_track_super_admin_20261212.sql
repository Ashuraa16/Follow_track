begin;

alter table public.profiles
  add column if not exists is_active boolean not null default true;

alter table public.user_tracks
  add column if not exists admin_removed_at timestamptz,
  add column if not exists admin_removed_by uuid,
  add column if not exists admin_removed_reason text;

create table if not exists public.user_roles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  role text not null check (role = 'super_admin'),
  granted_at timestamptz not null default pg_catalog.now(),
  granted_by uuid
);

create table if not exists public.account_restrictions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('suspended', 'deactivated')),
  reason text,
  expires_at timestamptz,
  created_by uuid not null,
  created_at timestamptz not null default pg_catalog.now(),
  lifted_at timestamptz,
  lifted_by uuid
);

create table if not exists public.track_access_restrictions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  reason text,
  expires_at timestamptz,
  created_by uuid not null,
  created_at timestamptz not null default pg_catalog.now(),
  lifted_at timestamptz,
  lifted_by uuid
);

create table if not exists public.admin_audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null,
  action text not null,
  target_user_id uuid,
  target_track_id uuid,
  target_type text,
  target_id text,
  "before" jsonb,
  "after" jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default pg_catalog.now()
);

create index if not exists account_restrictions_user_active_idx
  on public.account_restrictions(user_id, lifted_at, expires_at);
create index if not exists track_access_restrictions_user_track_active_idx
  on public.track_access_restrictions(user_id, track_id, lifted_at, expires_at);
create index if not exists admin_audit_logs_created_at_idx
  on public.admin_audit_logs(created_at desc);
create index if not exists admin_audit_logs_target_idx
  on public.admin_audit_logs(target_type, target_id, created_at desc);

create unique index if not exists track_topics_id_track_uidx
  on public.track_topics(id, track_id);

do $migration$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'track_topics_parent_topic_track_fkey'
      and conrelid = 'public.track_topics'::regclass
  ) then
    alter table public.track_topics
      add constraint track_topics_parent_topic_track_fkey
      foreign key (parent_topic_id, track_id)
      references public.track_topics(id, track_id)
      on delete set null (parent_topic_id);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'topic_progress_completed_by_topic_track_fkey'
      and conrelid = 'public.topic_progress'::regclass
  ) then
    alter table public.topic_progress
      add constraint topic_progress_completed_by_topic_track_fkey
      foreign key (completed_by_topic_id, track_id)
      references public.track_topics(id, track_id)
      on delete set null (completed_by_topic_id);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'topic_progress_history_user_fkey'
      and conrelid = 'public.topic_progress_history'::regclass
  ) then
    alter table public.topic_progress_history
      add constraint topic_progress_history_user_fkey
      foreign key (user_id) references public.profiles(id) on delete cascade;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'topic_progress_history_track_fkey'
      and conrelid = 'public.topic_progress_history'::regclass
  ) then
    alter table public.topic_progress_history
      add constraint topic_progress_history_track_fkey
      foreign key (track_id) references public.learning_tracks(id) on delete cascade;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'topic_progress_history_topic_track_fkey'
      and conrelid = 'public.topic_progress_history'::regclass
  ) then
    alter table public.topic_progress_history
      add constraint topic_progress_history_topic_track_fkey
      foreign key (topic_id, track_id)
      references public.track_topics(id, track_id)
      on delete cascade;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'topic_progress_mastery_admin_check'
      and conrelid = 'public.topic_progress'::regclass
  ) then
    alter table public.topic_progress
      add constraint topic_progress_mastery_admin_check
      check (mastery in ('confident', 'learning', 'review'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'interview_question_progress_state_admin_check'
      and conrelid = 'public.interview_question_progress'::regclass
  ) then
    alter table public.interview_question_progress
      add constraint interview_question_progress_state_admin_check
      check (state in ('new', 'practised', 'review'));
  end if;
end;
$migration$;

alter table public.user_roles enable row level security;
alter table public.account_restrictions enable row level security;
alter table public.track_access_restrictions enable row level security;
alter table public.admin_audit_logs enable row level security;

revoke all on table public.user_roles from public, anon, authenticated;
revoke all on table public.account_restrictions from public, anon, authenticated;
revoke all on table public.track_access_restrictions from public, anon, authenticated;
revoke all on table public.admin_audit_logs from public, anon, authenticated;

create or replace function public.is_super_admin(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
      from public.user_roles ur
     where ur.user_id = p_user
       and ur.role = 'super_admin'
  )
$function$;

create or replace function public.is_account_active(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select p_user is not null
     and exists (
       select 1
         from public.profiles p
        where p.id = p_user
          and p.is_active
     )
     and not exists (
       select 1
         from public.account_restrictions ar
        where ar.user_id = p_user
          and ar.kind in ('suspended', 'deactivated')
          and ar.lifted_at is null
          and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
     )
$function$;

create or replace function public.has_track_access(p_user uuid, p_track uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select p_user is not null
     and p_track is not null
     and public.is_account_active(p_user)
     and exists (
       select 1
         from public.user_tracks ut
        where ut.user_id = p_user
          and ut.track_id = p_track
          and ut.admin_removed_at is null
     )
     and not exists (
       select 1
         from public.track_access_restrictions tr
        where tr.user_id = p_user
          and tr.track_id = p_track
          and tr.lifted_at is null
          and (tr.expires_at is null or tr.expires_at > pg_catalog.now())
     )
$function$;

create or replace function public.get_my_access()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select jsonb_build_object(
    'role', (select ur.role from public.user_roles ur where ur.user_id = auth.uid()),
    'account_status', case
      when not coalesce(p.is_active, false) then 'deactivated'
      else coalesce((
        select ar.kind
          from public.account_restrictions ar
         where ar.user_id = p.id
           and ar.lifted_at is null
           and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
         order by ar.created_at desc
         limit 1
      ), 'active')
    end,
    'is_active', public.is_account_active(auth.uid()),
    'reason', (
      select ar.reason
        from public.account_restrictions ar
       where ar.user_id = p.id
         and ar.lifted_at is null
         and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
       order by ar.created_at desc
       limit 1
    )
  )
    from public.profiles p
   where p.id = auth.uid()
$function$;

create or replace function public.assert_super_admin()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not public.is_super_admin(auth.uid()) then
    raise exception using errcode = '42501', message = 'Super Admin access required.';
  end if;
  if not public.is_account_active(auth.uid()) then
    raise exception using errcode = '42501', message = 'This account is not active.';
  end if;
end;
$function$;

create or replace function public.is_track_member(p_track uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select public.has_track_access(auth.uid(), p_track)
$function$;

create or replace function public.reject_admin_audit_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception using errcode = '42501', message = 'Administrative audit records are append-only.';
end;
$function$;

drop trigger if exists admin_audit_logs_append_only on public.admin_audit_logs;
create trigger admin_audit_logs_append_only
before update or delete on public.admin_audit_logs
for each row execute function public.reject_admin_audit_mutation();

create or replace function public.guard_last_super_admin()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid;
begin
  if tg_table_name = 'user_roles' then
    if tg_op = 'DELETE' then
      v_user := old.user_id;
    else
      v_user := old.user_id;
      if new.role = old.role and new.user_id = old.user_id then
        return new;
      end if;
    end if;

    if old.role = 'super_admin'
       and public.is_account_active(v_user)
       and (select count(*) from public.user_roles ur
             join public.profiles p on p.id = ur.user_id
            where ur.role = 'super_admin'
              and p.is_active
              and public.is_account_active(ur.user_id)) <= 1 then
      raise exception using errcode = '55000', message = 'The last active Super Admin cannot be removed or demoted.';
    end if;
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  elsif tg_table_name = 'profiles' then
    if tg_op = 'UPDATE' and old.is_active and not new.is_active
       and exists (select 1 from public.user_roles ur where ur.user_id = old.id and ur.role = 'super_admin')
       and (select count(*) from public.user_roles ur
             join public.profiles p on p.id = ur.user_id
            where ur.role = 'super_admin'
              and p.is_active
              and public.is_account_active(ur.user_id)) <= 1 then
      raise exception using errcode = '55000', message = 'The last active Super Admin cannot be deactivated.';
    end if;
    return new;
  else
    if new.lifted_at is null
       and new.kind in ('suspended', 'deactivated')
       and public.is_account_active(new.user_id)
       and exists (select 1 from public.user_roles ur where ur.user_id = new.user_id and ur.role = 'super_admin')
       and (select count(*) from public.user_roles ur
             join public.profiles p on p.id = ur.user_id
            where ur.role = 'super_admin'
              and p.is_active
              and public.is_account_active(ur.user_id)) <= 1 then
      raise exception using errcode = '55000', message = 'The last active Super Admin cannot be suspended or deactivated.';
    end if;
    return new;
  end if;
end;
$function$;

drop trigger if exists user_roles_guard_last_admin on public.user_roles;
create trigger user_roles_guard_last_admin
before update or delete on public.user_roles
for each row execute function public.guard_last_super_admin();

drop trigger if exists profiles_guard_last_admin on public.profiles;
create trigger profiles_guard_last_admin
before update of is_active on public.profiles
for each row execute function public.guard_last_super_admin();

drop trigger if exists restrictions_guard_last_admin on public.account_restrictions;
create trigger restrictions_guard_last_admin
before insert or update on public.account_restrictions
for each row execute function public.guard_last_super_admin();

create or replace function public.sync_track_owner_display_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.display_name is distinct from old.display_name then
    update public.learning_tracks
       set owner_display_name = new.display_name,
           updated_at = pg_catalog.now()
     where owner_id = new.id
       and owner_display_name is distinct from new.display_name;
  end if;
  return new;
end;
$function$;

drop trigger if exists profiles_sync_track_owner_name on public.profiles;
create trigger profiles_sync_track_owner_name
after update of display_name on public.profiles
for each row execute function public.sync_track_owner_display_name();

create or replace function public.bootstrap_super_admin(target uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.bootstrap_super_admin', 0)
  );

  if target is null or not exists (select 1 from public.profiles p where p.id = target) then
    raise exception using errcode = 'P0002', message = 'The target account profile does not exist.';
  end if;
  if not public.is_account_active(target) then
    raise exception using errcode = '55000', message = 'The target account must be active before it can become a Super Admin.';
  end if;
  if exists (select 1 from public.user_roles where role = 'super_admin') then
    raise exception using errcode = '55000', message = 'A Super Admin is already configured.';
  end if;

  insert into public.user_roles(user_id, role, granted_by)
  values (target, 'super_admin', null);

  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_type, target_id, "after", metadata)
  values (target, 'bootstrap_super_admin', target, 'user', target::text,
          jsonb_build_object('role', 'super_admin'), jsonb_build_object('bootstrap', true));
  return true;
end;
$function$;

create or replace function public.admin_record_auth_action(
  p_action text,
  p_target_user uuid,
  p_metadata jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
begin
  perform public.assert_super_admin();
  if p_action not in ('user_created', 'email_changed', 'password_set', 'user_deleted', 'account_banned', 'account_unbanned', 'avatar_uploaded', 'avatar_removed') then
    raise exception using errcode = '22023', message = 'Unsupported authentication audit action.';
  end if;
  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_type, target_id, metadata)
  values (auth.uid(), p_action, p_target_user, 'user', p_target_user::text, coalesce(p_metadata, '{}'::jsonb))
  returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.admin_get_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  perform public.assert_super_admin();
  return jsonb_build_object(
    'total_users', (select count(*) from public.profiles),
    'active_users', (select count(*) from public.profiles p where public.is_account_active(p.id)),
    'suspended_users', (select count(distinct ar.user_id) from public.account_restrictions ar where ar.kind = 'suspended' and ar.lifted_at is null and (ar.expires_at is null or ar.expires_at > pg_catalog.now())),
    'deactivated_users', (select count(*) from public.profiles p where not p.is_active),
    'total_tracks', (select count(*) from public.learning_tracks),
    'active_tracks', (select count(*) from public.learning_tracks where archived_at is null),
    'archived_tracks', (select count(*) from public.learning_tracks where archived_at is not null),
    'total_enrollments', (select count(*) from public.user_tracks where archived_at is null and admin_removed_at is null),
    'completed_tracks', (
      select count(*) from public.user_tracks ut
       where ut.archived_at is null and ut.admin_removed_at is null
         and (
           exists (select 1 from public.track_topics t where t.track_id = ut.track_id)
           or exists (select 1 from public.practice_tasks task where task.track_id = ut.track_id)
           or exists (select 1 from public.interview_questions question where question.track_id = ut.track_id)
         )
         and not exists (
           select 1
             from public.track_topics t
            where t.track_id = ut.track_id
              and not exists (
                select 1 from public.topic_progress tp
                 where tp.user_id = ut.user_id and tp.topic_id = t.id
                   and (tp.completed_at is not null or tp.mastery = 'review')
              )
         )
         and not exists (
           select 1
             from public.practice_tasks task
            where task.track_id = ut.track_id
              and not exists (
                select 1 from public.practice_task_progress progress
                 where progress.user_id = ut.user_id and progress.task_id = task.id
                   and (progress.completed_at is not null or progress.reviewed_at is not null)
              )
         )
         and not exists (
           select 1
             from public.interview_questions question
            where question.track_id = ut.track_id
              and not exists (
                select 1 from public.interview_question_progress progress
                 where progress.user_id = ut.user_id and progress.question_id = question.id
                   and progress.state in ('practised', 'review')
              )
         )
    ),
    'recent_registrations', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', p.id, 'display_name', p.display_name, 'username', p.username,
        'created_at', au.created_at
      ) order by au.created_at desc), '[]'::jsonb)
        from (select id, display_name, username from public.profiles order by created_at desc limit 8) p
        join auth.users au on au.id = p.id
    ),
    'recent_activity', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', l.id, 'action', l.action, 'actor_id', l.actor_id,
        'target_user_id', l.target_user_id, 'target_track_id', l.target_track_id,
        'created_at', l.created_at
      ) order by l.created_at desc), '[]'::jsonb)
        from (select * from public.admin_audit_logs order by created_at desc limit 8) l
    )
  );
end;
$function$;

create or replace function public.admin_list_users(
  p_search text default null,
  p_status text default null,
  p_role text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  perform public.assert_super_admin();
  if p_status is not null and p_status not in ('active', 'suspended', 'deactivated') then
    raise exception using errcode = '22023', message = 'Unsupported account status filter.';
  end if;
  if p_role is not null and p_role not in ('super_admin', 'user') then
    raise exception using errcode = '22023', message = 'Unsupported role filter.';
  end if;

  select count(*) into v_total
    from public.profiles p
    join auth.users au on au.id = p.id
    left join public.user_roles ur on ur.user_id = p.id
   where (v_search is null or concat_ws(' ', p.display_name, p.username, au.email) ilike '%' || v_search || '%')
     and (p_status is null
       or (p_status = 'active' and public.is_account_active(p.id))
       or (p_status = 'suspended' and exists (
         select 1 from public.account_restrictions ar where ar.user_id = p.id and ar.kind = 'suspended'
           and ar.lifted_at is null and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
       ))
       or (p_status = 'deactivated' and not p.is_active))
     and (p_role is null or (p_role = 'super_admin' and ur.user_id is not null) or (p_role = 'user' and ur.user_id is null));

  select coalesce(jsonb_agg(to_jsonb(u) order by u.created_at desc), '[]'::jsonb)
    into v_items
    from (
      select p.id as user_id, au.email, p.display_name, p.username, p.avatar_url,
             p.timezone, p.is_active, au.created_at, au.last_sign_in_at,
             coalesce(ur.role, 'user') as role,
             case
               when not p.is_active then 'deactivated'
               else coalesce((
                 select ar.kind from public.account_restrictions ar
                  where ar.user_id = p.id and ar.lifted_at is null
                    and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
                  order by ar.created_at desc limit 1
               ), 'active')
             end as account_status
        from public.profiles p
        join auth.users au on au.id = p.id
        left join public.user_roles ur on ur.user_id = p.id
       where (v_search is null or concat_ws(' ', p.display_name, p.username, au.email) ilike '%' || v_search || '%')
         and (p_status is null
           or (p_status = 'active' and public.is_account_active(p.id))
           or (p_status = 'suspended' and exists (
             select 1 from public.account_restrictions ar where ar.user_id = p.id and ar.kind = 'suspended'
               and ar.lifted_at is null and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
           ))
           or (p_status = 'deactivated' and not p.is_active))
         and (p_role is null or (p_role = 'super_admin' and ur.user_id is not null) or (p_role = 'user' and ur.user_id is null))
       order by au.created_at desc
       limit v_limit offset v_offset
    ) u;

  return jsonb_build_object('total', v_total, 'items', v_items, 'limit', v_limit, 'offset', v_offset);
end;
$function$;

create or replace function public.admin_list_tracks(
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  perform public.assert_super_admin();
  select count(*) into v_total
    from public.learning_tracks lt
   where v_search is null or concat_ws(' ', lt.name, lt.subtitle, lt.description) ilike '%' || v_search || '%';

  select coalesce(jsonb_agg(to_jsonb(t) order by t.position, t.created_at desc), '[]'::jsonb)
    into v_items
    from (
      select lt.id, lt.owner_id, lt.owner_display_name, lt.name, lt.subtitle, lt.description,
             lt.visibility, lt.source, lt.position, lt.archived_at, lt.content_version,
             lt.created_at, lt.updated_at,
             (select count(*) from public.user_tracks ut where ut.track_id = lt.id and ut.archived_at is null and ut.admin_removed_at is null) as enrollment_count,
             (select count(*) from public.track_modules m where m.track_id = lt.id) as module_count
        from public.learning_tracks lt
       where v_search is null or concat_ws(' ', lt.name, lt.subtitle, lt.description) ilike '%' || v_search || '%'
       order by lt.position, lt.created_at desc
       limit v_limit offset v_offset
    ) t;

  return jsonb_build_object('total', v_total, 'items', v_items, 'limit', v_limit, 'offset', v_offset);
end;
$function$;

create or replace function public.admin_get_audit_logs(
  p_search text default null,
  p_limit integer default 100,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 100), 200));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
begin
  perform public.assert_super_admin();
  return coalesce((
    select jsonb_agg(to_jsonb(l) order by l.created_at desc)
      from (
        select * from public.admin_audit_logs
         where v_search is null
            or concat_ws(' ', action, target_type, target_id, target_user_id::text, target_track_id::text) ilike '%' || v_search || '%'
         order by created_at desc
         limit v_limit offset v_offset
      ) l
  ), '[]'::jsonb);
end;
$function$;

create or replace function public.admin_update_profile(
  p_user uuid,
  p_changes jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_before jsonb;
  v_after jsonb;
  v_display_name text;
  v_username text;
  v_timezone text;
begin
  perform public.assert_super_admin();
  if p_user is null or p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception using errcode = '22023', message = 'A user and profile changes are required.';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_changes) as k(key)
     where key not in ('display_name', 'username', 'timezone')
  ) then
    raise exception using errcode = '22023', message = 'Unsupported profile field.';
  end if;

  select to_jsonb(p) into v_before from public.profiles p where p.id = p_user for update;
  if v_before is null then
    raise exception using errcode = 'P0002', message = 'Profile not found.';
  end if;

  v_display_name := nullif(pg_catalog.btrim(p_changes->>'display_name'), '');
  v_username := nullif(pg_catalog.lower(pg_catalog.btrim(p_changes->>'username')), '');
  v_timezone := nullif(pg_catalog.btrim(p_changes->>'timezone'), '');

  update public.profiles
     set display_name = case when p_changes ? 'display_name' then v_display_name else display_name end,
         username = case when p_changes ? 'username' then v_username else username end,
         timezone = case when p_changes ? 'timezone' then v_timezone else timezone end,
         updated_at = pg_catalog.now()
   where id = p_user;

  select jsonb_build_object('display_name', display_name, 'username', username, 'timezone', timezone)
    into v_after from public.profiles where id = p_user;
  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_type, target_id, "before", "after")
  values (auth.uid(), 'profile_updated', p_user, 'user', p_user::text,
          v_before - 'avatar_url' - 'settings', v_after);
  return v_after;
end;
$function$;

create or replace function public.admin_set_account_access(
  p_user uuid,
  p_action text,
  p_reason text default null,
  p_expires_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_before jsonb;
begin
  perform public.assert_super_admin();
  if p_action not in ('activate', 'deactivate', 'suspend', 'restore') then
    raise exception using errcode = '22023', message = 'Unsupported account access action.';
  end if;
  if p_user is null or not exists (select 1 from public.profiles where id = p_user) then
    raise exception using errcode = 'P0002', message = 'User profile not found.';
  end if;

  select jsonb_build_object(
           'is_active', public.is_account_active(p.id),
           'profile_is_active', p.is_active,
           'role', ur.role,
           'restrictions', coalesce((
             select jsonb_agg(jsonb_build_object(
               'kind', ar.kind, 'reason', ar.reason, 'expires_at', ar.expires_at
             ) order by ar.created_at desc)
               from public.account_restrictions ar
              where ar.user_id = p.id and ar.lifted_at is null
           ), '[]'::jsonb)
         )
    into v_before
    from public.profiles p
    left join public.user_roles ur on ur.user_id = p.id
   where p.id = p_user;
  if p_action in ('deactivate', 'suspend') then
    if exists (select 1 from public.user_roles where user_id = p_user and role = 'super_admin')
       and (select count(*) from public.user_roles ur join public.profiles p on p.id = ur.user_id
             where ur.role = 'super_admin' and p.is_active and public.is_account_active(ur.user_id)) <= 1
       and public.is_account_active(p_user) then
      raise exception using errcode = '55000', message = 'The last active Super Admin cannot be suspended or deactivated.';
    end if;
    if p_action = 'deactivate' then
      update public.profiles set is_active = false, updated_at = pg_catalog.now() where id = p_user;
    end if;
    insert into public.account_restrictions(user_id, kind, reason, expires_at, created_by)
    values (p_user, case when p_action = 'suspend' then 'suspended' else 'deactivated' end,
            nullif(pg_catalog.btrim(p_reason), ''), p_expires_at, auth.uid());
  else
    update public.profiles set is_active = true, updated_at = pg_catalog.now() where id = p_user;
    update public.account_restrictions
       set lifted_at = pg_catalog.now(), lifted_by = auth.uid()
     where user_id = p_user and lifted_at is null;
  end if;

  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_type, target_id, "before", "after", metadata)
  values (auth.uid(), 'account_' || p_action, p_user, 'user', p_user::text, v_before,
          jsonb_build_object('action', p_action, 'reason', nullif(pg_catalog.btrim(p_reason), ''),
                             'expires_at', p_expires_at),
          jsonb_build_object('reason', nullif(pg_catalog.btrim(p_reason), ''), 'expires_at', p_expires_at));
  return jsonb_build_object('user_id', p_user, 'action', p_action, 'is_active', public.is_account_active(p_user));
end;
$function$;

create or replace function public.admin_set_track_access(
  p_user uuid,
  p_track uuid,
  p_action text,
  p_reason text default null,
  p_expires_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_before jsonb;
begin
  perform public.assert_super_admin();
  if p_action not in ('block', 'unblock', 'remove', 'restore') then
    raise exception using errcode = '22023', message = 'Unsupported track access action.';
  end if;
  if p_user is null or p_track is null then
    raise exception using errcode = '22023', message = 'A user and track are required.';
  end if;

  select to_jsonb(ut) into v_before
    from public.user_tracks ut
   where ut.user_id = p_user and ut.track_id = p_track
   for update;
  if v_before is null then
    raise exception using errcode = 'P0002', message = 'Track enrollment not found.';
  end if;

  if p_action = 'block' then
    insert into public.track_access_restrictions(user_id, track_id, reason, expires_at, created_by)
    values (p_user, p_track, nullif(pg_catalog.btrim(p_reason), ''), p_expires_at, auth.uid());
  elsif p_action = 'unblock' then
    update public.track_access_restrictions
       set lifted_at = pg_catalog.now(), lifted_by = auth.uid()
     where user_id = p_user and track_id = p_track and lifted_at is null;
  elsif p_action = 'remove' then
    update public.user_tracks
       set admin_removed_at = pg_catalog.now(),
           admin_removed_by = auth.uid(),
           admin_removed_reason = nullif(pg_catalog.btrim(p_reason), '')
     where user_id = p_user and track_id = p_track;
  else
    update public.user_tracks
       set admin_removed_at = null, admin_removed_by = null, admin_removed_reason = null
     where user_id = p_user and track_id = p_track;
  end if;

  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_track_id, target_type, target_id,
                                      "before", "after", metadata)
  values (auth.uid(), 'track_access_' || p_action, p_user, p_track, 'enrollment',
          p_user::text || ':' || p_track::text, v_before,
          jsonb_build_object('action', p_action, 'reason', nullif(pg_catalog.btrim(p_reason), ''),
                             'expires_at', p_expires_at),
          jsonb_build_object('reason', nullif(pg_catalog.btrim(p_reason), ''), 'expires_at', p_expires_at));
  return jsonb_build_object('user_id', p_user, 'track_id', p_track, 'action', p_action,
                            'has_access', public.has_track_access(p_user, p_track));
end;
$function$;

create or replace function public.admin_prepare_user_deletion(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_actor_name text;
  v_track_count integer;
begin
  perform public.assert_super_admin();
  if p_user is null or p_user = v_actor then
    raise exception using errcode = '22023', message = 'Choose another user account to delete.';
  end if;
  if exists (select 1 from public.user_roles where user_id = p_user and role = 'super_admin')
     and (select count(*) from public.user_roles ur join public.profiles p on p.id = ur.user_id
           where ur.role = 'super_admin' and p.is_active and public.is_account_active(ur.user_id)) <= 1
     and public.is_account_active(p_user) then
    raise exception using errcode = '55000', message = 'The last active Super Admin cannot be deleted.';
  end if;
  select display_name into v_actor_name from public.profiles where id = v_actor;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception using errcode = 'P0002', message = 'User profile not found.';
  end if;

  update public.learning_tracks
     set owner_id = v_actor,
         owner_display_name = coalesce(v_actor_name, 'Follow Track Admin'),
         archived_at = coalesce(archived_at, pg_catalog.now()),
         content_version = content_version + 1,
         updated_at = pg_catalog.now()
   where owner_id = p_user;
  get diagnostics v_track_count = row_count;

  update public.profiles set is_active = false, updated_at = pg_catalog.now() where id = p_user;
  insert into public.admin_audit_logs(actor_id, action, target_user_id, target_type, target_id, "after", metadata)
  values (v_actor, 'user_deletion_prepared', p_user, 'user', p_user::text,
          jsonb_build_object('owned_tracks_reassigned_and_archived', v_track_count),
          jsonb_build_object('auth_delete_pending', true));

  return jsonb_build_object('user_id', p_user, 'reassigned_tracks', v_track_count, 'auth_delete_pending', true);
end;
$function$;

do $policies$
declare
  r record;
  v_using text;
  v_check text;
begin
  for r in
    select c.relname as table_name,
           bool_or(a.attname = 'user_id') as has_user_id,
           bool_or(a.attname = 'track_id') as has_track_id
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
     where n.nspname = 'public'
       and c.relkind = 'r'
       and c.relname = any(array[
         'profiles','user_preferences','user_tracks','track_progress','topic_progress',
         'topic_progress_history','practice_task_progress','interview_question_progress',
         'workspace_item_progress','focus_sessions','learning_events','user_activity_daily',
         'user_stats','xp_transactions','reward_claims','achievement_claims','user_achievements',
         'league_memberships','league_points_transactions','track_share_links','learning_tracks',
         'track_modules','track_topics','topic_resources','practice_tasks','interview_questions',
         'workspace_sections','workspace_items'
       ])
     group by c.relname
  loop
    execute pg_catalog.format('alter table public.%I enable row level security', r.table_name);

    if r.table_name = 'profiles' then
      v_using := '(id = (select auth.uid()) and public.is_account_active((select auth.uid()))) or public.is_super_admin()';
    elsif r.table_name = 'learning_tracks' then
      v_using := 'public.has_track_access((select auth.uid()), id) or public.is_super_admin()';
    elsif r.has_user_id and r.has_track_id then
      v_using := '(user_id = (select auth.uid()) and public.is_account_active((select auth.uid())) and (track_id is null or public.has_track_access((select auth.uid()), track_id))) or public.is_super_admin()';
      if r.table_name = 'user_tracks' then
        v_using := '(user_id = (select auth.uid()) and public.is_account_active((select auth.uid())) and admin_removed_at is null) or public.is_super_admin()';
      end if;
    elsif r.has_user_id then
      v_using := '(user_id = (select auth.uid()) and public.is_account_active((select auth.uid()))) or public.is_super_admin()';
    elsif r.has_track_id then
      v_using := 'public.has_track_access((select auth.uid()), track_id) or public.is_super_admin()';
    else
      continue;
    end if;

    execute pg_catalog.format('drop policy if exists super_admin_access_guard on public.%I', r.table_name);
    execute pg_catalog.format(
      'create policy super_admin_access_guard on public.%I as restrictive for all to authenticated using (%s) with check (%s)',
      r.table_name, v_using, v_using
    );
    execute pg_catalog.format('drop policy if exists super_admin_read on public.%I', r.table_name);
    execute pg_catalog.format(
      'create policy super_admin_read on public.%I for select to authenticated using (public.is_super_admin())',
      r.table_name
    );
  end loop;
end;
$policies$;

create or replace view public.dashboard_summary
with (security_invoker = true)
as
select u.user_id, u.lifetime_xp, u.current_streak, u.longest_streak,
       u.active_days, u.last_activity_date, r.name as rank_name,
       r.minimum_xp as rank_minimum_xp
  from public.user_stats u
  left join public.rank_tiers r on r.id = u.rank_tier_id;

drop policy if exists avatars_admin_insert on storage.objects;
create policy avatars_admin_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'learning-quest-avatars' and public.is_super_admin());

drop policy if exists avatars_admin_update on storage.objects;
create policy avatars_admin_update on storage.objects
  for update to authenticated
  using (bucket_id = 'learning-quest-avatars' and public.is_super_admin())
  with check (bucket_id = 'learning-quest-avatars' and public.is_super_admin());

drop policy if exists avatars_admin_delete on storage.objects;
create policy avatars_admin_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'learning-quest-avatars' and public.is_super_admin());

revoke all on function public.is_super_admin(uuid) from public, anon;
revoke all on function public.is_account_active(uuid) from public, anon;
revoke all on function public.has_track_access(uuid, uuid) from public, anon;
revoke all on function public.get_my_access() from public, anon;
revoke all on function public.assert_super_admin() from public, anon, authenticated;
revoke all on function public.reject_admin_audit_mutation() from public, anon, authenticated;
revoke all on function public.guard_last_super_admin() from public, anon, authenticated;
revoke all on function public.sync_track_owner_display_name() from public, anon, authenticated;
revoke all on function public.bootstrap_super_admin(uuid) from public, anon, authenticated;
revoke all on function public.admin_record_auth_action(text, uuid, jsonb) from public, anon;
revoke all on function public.admin_get_overview() from public, anon;
revoke all on function public.admin_list_users(text, text, text, integer, integer) from public, anon;
revoke all on function public.admin_list_tracks(text, integer, integer) from public, anon;
revoke all on function public.admin_get_audit_logs(text, integer, integer) from public, anon;
revoke all on function public.admin_update_profile(uuid, jsonb) from public, anon;
revoke all on function public.admin_set_account_access(uuid, text, text, timestamptz) from public, anon;
revoke all on function public.admin_set_track_access(uuid, uuid, text, text, timestamptz) from public, anon;
revoke all on function public.admin_prepare_user_deletion(uuid) from public, anon;

grant execute on function public.is_super_admin(uuid) to authenticated;
grant execute on function public.is_account_active(uuid) to authenticated;
grant execute on function public.has_track_access(uuid, uuid) to authenticated;
grant execute on function public.get_my_access() to authenticated;
grant execute on function public.admin_record_auth_action(text, uuid, jsonb) to authenticated;
grant execute on function public.admin_get_overview() to authenticated;
grant execute on function public.admin_list_users(text, text, text, integer, integer) to authenticated;
grant execute on function public.admin_list_tracks(text, integer, integer) to authenticated;
grant execute on function public.admin_get_audit_logs(text, integer, integer) to authenticated;
grant execute on function public.admin_update_profile(uuid, jsonb) to authenticated;
grant execute on function public.admin_set_account_access(uuid, text, text, timestamptz) to authenticated;
grant execute on function public.admin_set_track_access(uuid, uuid, text, text, timestamptz) to authenticated;
grant execute on function public.admin_prepare_user_deletion(uuid) to authenticated;
grant execute on function public.bootstrap_super_admin(uuid) to service_role;

notify pgrst, 'reload schema';

commit;

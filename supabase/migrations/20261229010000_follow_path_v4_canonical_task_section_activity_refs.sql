-- Follow Path V4: Task Sections reference canonical activities instead of copying them.
-- Additive migration: preserves existing V3 curriculum and progress rows.

create table if not exists public.track_task_section_activity_refs (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null,
  task_section_id uuid not null,
  activity_id uuid not null,
  position integer not null default 0 check (position >= 0),
  created_at timestamptz not null default now(),
  constraint track_task_section_activity_refs_no_self_reference
    check (task_section_id <> activity_id),
  constraint track_task_section_activity_refs_section_activity_unique
    unique (task_section_id, activity_id),
  constraint track_task_section_activity_refs_section_position_unique
    unique (task_section_id, position),
  constraint track_task_section_activity_refs_section_track_fkey
    foreign key (task_section_id, track_id)
    references public.track_items (id, track_id) on delete cascade,
  constraint track_task_section_activity_refs_activity_track_fkey
    foreign key (activity_id, track_id)
    references public.track_items (id, track_id) on delete cascade
);

comment on table public.track_task_section_activity_refs is
  'V4 relation table: generated Task Sections reference canonical activity rows; activity content and progress are stored once in track_items and track_item_progress.';

create index if not exists track_task_section_activity_refs_activity_idx
  on public.track_task_section_activity_refs (activity_id, track_id);

create unique index if not exists track_items_one_main_section_per_module
  on public.track_items (parent_item_id)
  where item_type = 'main_section';

create or replace function public.validate_track_task_section_activity_ref()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_section public.track_items%rowtype;
  v_activity public.track_items%rowtype;
  v_section_parent_type text;
  v_activity_parent_type text;
begin
  select * into v_section
    from public.track_items
   where id = new.task_section_id and track_id = new.track_id;

  if not found or v_section.item_type <> 'task_section' then
    raise exception using errcode = '23514',
      message = 'Task Section reference must point to a task_section item in the same track.';
  end if;

  select * into v_activity
    from public.track_items
   where id = new.activity_id and track_id = new.track_id;

  if not found or v_activity.item_type <> 'activity' then
    raise exception using errcode = '23514',
      message = 'Task Section reference must point to a canonical activity in the same track.';
  end if;

  select parent.item_type into v_section_parent_type
    from public.track_items parent
   where parent.id = v_section.parent_item_id
     and parent.track_id = new.track_id;

  if v_section_parent_type <> 'module' then
    raise exception using errcode = '23514',
      message = 'Task Sections must belong directly to a module.';
  end if;

  select parent.item_type into v_activity_parent_type
    from public.track_items parent
   where parent.id = v_activity.parent_item_id
     and parent.track_id = new.track_id;

  if v_activity_parent_type <> 'main_section' then
    raise exception using errcode = '23514',
      message = 'Canonical activities must belong to the module Main Section.';
  end if;

  if not exists (
    select 1
      from public.track_items main_section
     where main_section.id = v_activity.parent_item_id
       and main_section.parent_item_id = v_section.parent_item_id
       and main_section.track_id = new.track_id
       and main_section.item_type = 'main_section'
  ) then
    raise exception using errcode = '23514',
      message = 'Task Section and canonical activity must belong to the same module.';
  end if;

  return new;
end;
$$;

drop trigger if exists validate_track_task_section_activity_ref
  on public.track_task_section_activity_refs;

create trigger validate_track_task_section_activity_ref
before insert or update of track_id, task_section_id, activity_id
on public.track_task_section_activity_refs
for each row execute function public.validate_track_task_section_activity_ref();

alter table public.track_task_section_activity_refs enable row level security;

drop policy if exists track_task_section_refs_select_enrolled
  on public.track_task_section_activity_refs;
create policy track_task_section_refs_select_enrolled
on public.track_task_section_activity_refs
for select to authenticated
using (
  public.is_super_admin()
  or exists (
    select 1 from public.user_tracks ut
     where ut.user_id = (select auth.uid())
       and ut.track_id = track_task_section_activity_refs.track_id
       and ut.archived_at is null
       and ut.admin_removed_at is null
  )
);

drop policy if exists track_task_section_refs_manage_owner_or_admin
  on public.track_task_section_activity_refs;
create policy track_task_section_refs_manage_owner_or_admin
on public.track_task_section_activity_refs
for all to authenticated
using (
  public.is_super_admin()
  or exists (
    select 1
      from public.learning_tracks lt
      join public.user_tracks ut on ut.track_id = lt.id
     where lt.id = track_task_section_activity_refs.track_id
       and lt.owner_id = (select auth.uid())
       and ut.user_id = (select auth.uid())
       and ut.archived_at is null
       and ut.admin_removed_at is null
       and public.is_account_active((select auth.uid()))
  )
)
with check (
  public.is_super_admin()
  or exists (
    select 1
      from public.learning_tracks lt
      join public.user_tracks ut on ut.track_id = lt.id
     where lt.id = track_task_section_activity_refs.track_id
       and lt.owner_id = (select auth.uid())
       and ut.user_id = (select auth.uid())
       and ut.archived_at is null
       and ut.admin_removed_at is null
       and public.is_account_active((select auth.uid()))
  )
);

grant select, insert, update, delete
on public.track_task_section_activity_refs to authenticated;

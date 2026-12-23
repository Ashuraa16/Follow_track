-- AI-first generic curriculum storage.
-- Additive only: legacy modules/topics/tasks/progress remain intact.
create table if not exists public.track_items (
  id uuid primary key default gen_random_uuid(),
  track_id uuid not null references public.learning_tracks(id) on delete cascade,
  parent_item_id uuid null,
  item_key text not null,
  item_type text not null,
  title text not null,
  description text not null default '',
  position integer not null default 0 check (position >= 0),
  estimated_minutes integer not null default 0 check (estimated_minutes >= 0),
  is_required boolean not null default true,
  completion_criteria jsonb not null default '[]'::jsonb,
  content jsonb not null default '{}'::jsonb,
  resources jsonb not null default '[]'::jsonb,
  dependencies jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint track_items_track_key_unique unique (track_id, item_key),
  constraint track_items_id_track_unique unique (id, track_id),
  constraint track_items_parent_fk foreign key (parent_item_id, track_id) references public.track_items(id, track_id) on delete cascade,
  constraint track_items_no_self_parent check (parent_item_id is null or parent_item_id <> id),
  constraint track_items_completion_array check (jsonb_typeof(completion_criteria) = 'array'),
  constraint track_items_content_object check (jsonb_typeof(content) = 'object'),
  constraint track_items_resources_array check (jsonb_typeof(resources) = 'array'),
  constraint track_items_dependencies_array check (jsonb_typeof(dependencies) = 'array')
);

create index if not exists track_items_track_parent_position_idx
  on public.track_items(track_id, parent_item_id, position);
create index if not exists track_items_track_type_idx
  on public.track_items(track_id, item_type);

create table if not exists public.track_item_progress (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  item_id uuid not null references public.track_items(id) on delete cascade,
  status text not null default 'not_started'
    check (status in ('not_started','in_progress','completed','skipped','blocked')),
  progress_percent integer not null default 0 check (progress_percent between 0 and 100),
  notes text not null default '',
  evidence jsonb not null default '{}'::jsonb,
  started_at timestamptz null,
  completed_at timestamptz null,
  revision integer not null default 1 check (revision > 0),
  updated_at timestamptz not null default now(),
  constraint track_item_progress_user_item_unique unique (user_id, item_id),
  constraint track_item_progress_evidence_object check (jsonb_typeof(evidence) = 'object'),
  constraint track_item_progress_completion_consistent check (
    (status = 'completed' and progress_percent = 100 and completed_at is not null)
    or status <> 'completed'
  )
);

create index if not exists track_item_progress_user_updated_idx
  on public.track_item_progress(user_id, updated_at desc);
create index if not exists track_item_progress_item_idx
  on public.track_item_progress(item_id);

alter table public.track_items enable row level security;
alter table public.track_item_progress enable row level security;

drop policy if exists track_items_select_accessible on public.track_items;
create policy track_items_select_accessible
on public.track_items for select to authenticated
using (
  exists (
    select 1 from public.learning_tracks lt
    where lt.id = track_items.track_id
      and (
        lt.owner_id = (select auth.uid())
        or exists (
          select 1 from public.user_tracks ut
          where ut.track_id = lt.id
            and ut.user_id = (select auth.uid())
            and ut.archived_at is null
            and ut.admin_removed_at is null
        )
      )
  )
);

drop policy if exists track_items_owner_insert on public.track_items;
create policy track_items_owner_insert
on public.track_items for insert to authenticated
with check (
  exists (
    select 1 from public.learning_tracks lt
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
  )
);

drop policy if exists track_items_owner_update on public.track_items;
create policy track_items_owner_update
on public.track_items for update to authenticated
using (
  exists (
    select 1 from public.learning_tracks lt
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1 from public.learning_tracks lt
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
  )
);

drop policy if exists track_items_owner_delete on public.track_items;
create policy track_items_owner_delete
on public.track_items for delete to authenticated
using (
  exists (
    select 1 from public.learning_tracks lt
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
  )
);

drop policy if exists track_item_progress_select_own on public.track_item_progress;
create policy track_item_progress_select_own
on public.track_item_progress for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists track_item_progress_insert_own on public.track_item_progress;
create policy track_item_progress_insert_own
on public.track_item_progress for insert to authenticated
with check (
  user_id = (select auth.uid())
  and (
    exists (
      select 1 from public.track_items ti
      join public.user_tracks ut on ut.track_id = ti.track_id
      where ti.id = track_item_progress.item_id
        and ut.user_id = (select auth.uid())
        and ut.archived_at is null
        and ut.admin_removed_at is null
    )
    or exists (
      select 1 from public.track_items ti
      join public.learning_tracks lt on lt.id = ti.track_id
      where ti.id = track_item_progress.item_id
        and lt.owner_id = (select auth.uid())
    )
  )
);

drop policy if exists track_item_progress_update_own on public.track_item_progress;
create policy track_item_progress_update_own
on public.track_item_progress for update to authenticated
using (user_id = (select auth.uid()))
with check (
  user_id = (select auth.uid())
  and (
    exists (
      select 1 from public.track_items ti
      join public.user_tracks ut on ut.track_id = ti.track_id
      where ti.id = track_item_progress.item_id
        and ut.user_id = (select auth.uid())
        and ut.archived_at is null
        and ut.admin_removed_at is null
    )
    or exists (
      select 1 from public.track_items ti
      join public.learning_tracks lt on lt.id = ti.track_id
      where ti.id = track_item_progress.item_id
        and lt.owner_id = (select auth.uid())
    )
  )
);

drop policy if exists track_item_progress_delete_own on public.track_item_progress;
create policy track_item_progress_delete_own
on public.track_item_progress for delete to authenticated
using (user_id = (select auth.uid()));

comment on table public.track_items is
  'Generic, AI-generated learning and action items. Additive v2 structure; legacy content tables remain supported.';
comment on table public.track_item_progress is
  'Per-user progress for generic track items, with revision metadata for safe synchronization.';

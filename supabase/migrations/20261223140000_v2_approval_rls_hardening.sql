-- V2 approval boundary hardening.
-- Pending tracks are created without user_tracks membership; they must remain
-- inaccessible to authenticated client reads/writes until approval grants access.
-- The SECURITY DEFINER create_ai_track_v2 RPC remains the only insert path for
-- initial curriculum items during submission.

drop policy if exists track_items_select_accessible on public.track_items;
drop policy if exists track_items_select_enrolled on public.track_items;
create policy track_items_select_enrolled
on public.track_items for select to authenticated
using (
  exists (
    select 1 from public.user_tracks ut
    where ut.track_id = track_items.track_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_items_owner_insert on public.track_items;
drop policy if exists track_items_owner_insert_enrolled on public.track_items;
create policy track_items_owner_insert_enrolled
on public.track_items for insert to authenticated
with check (
  exists (
    select 1 from public.learning_tracks lt
    join public.user_tracks ut on ut.track_id = lt.id
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_items_owner_update on public.track_items;
drop policy if exists track_items_owner_update_enrolled on public.track_items;
create policy track_items_owner_update_enrolled
on public.track_items for update to authenticated
using (
  exists (
    select 1 from public.learning_tracks lt
    join public.user_tracks ut on ut.track_id = lt.id
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
)
with check (
  exists (
    select 1 from public.learning_tracks lt
    join public.user_tracks ut on ut.track_id = lt.id
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_items_owner_delete on public.track_items;
drop policy if exists track_items_owner_delete_enrolled on public.track_items;
create policy track_items_owner_delete_enrolled
on public.track_items for delete to authenticated
using (
  exists (
    select 1 from public.learning_tracks lt
    join public.user_tracks ut on ut.track_id = lt.id
    where lt.id = track_items.track_id
      and lt.owner_id = (select auth.uid())
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_item_progress_select_own on public.track_item_progress;
drop policy if exists track_item_progress_select_enrolled on public.track_item_progress;
create policy track_item_progress_select_enrolled
on public.track_item_progress for select to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.track_items ti
    join public.user_tracks ut on ut.track_id = ti.track_id
    where ti.id = track_item_progress.item_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_item_progress_insert_own on public.track_item_progress;
drop policy if exists track_item_progress_insert_enrolled on public.track_item_progress;
create policy track_item_progress_insert_enrolled
on public.track_item_progress for insert to authenticated
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.track_items ti
    join public.user_tracks ut on ut.track_id = ti.track_id
    where ti.id = track_item_progress.item_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_item_progress_update_own on public.track_item_progress;
drop policy if exists track_item_progress_update_enrolled on public.track_item_progress;
create policy track_item_progress_update_enrolled
on public.track_item_progress for update to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.track_items ti
    join public.user_tracks ut on ut.track_id = ti.track_id
    where ti.id = track_item_progress.item_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
)
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.track_items ti
    join public.user_tracks ut on ut.track_id = ti.track_id
    where ti.id = track_item_progress.item_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

drop policy if exists track_item_progress_delete_own on public.track_item_progress;
drop policy if exists track_item_progress_delete_enrolled on public.track_item_progress;
create policy track_item_progress_delete_enrolled
on public.track_item_progress for delete to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.track_items ti
    join public.user_tracks ut on ut.track_id = ti.track_id
    where ti.id = track_item_progress.item_id
      and ut.user_id = (select auth.uid())
      and ut.archived_at is null
      and ut.admin_removed_at is null
  )
);

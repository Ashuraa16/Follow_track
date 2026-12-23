-- Expose v2 tables to the authenticated Data API role.
-- RLS policies remain the authorization boundary; anon receives no table access.
grant select, insert, update, delete on public.track_items to authenticated;
grant select, insert, update, delete on public.track_item_progress to authenticated;

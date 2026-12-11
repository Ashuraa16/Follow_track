begin;

alter table public.profiles
  drop constraint if exists profiles_active_track_fkey;

alter table public.profiles
  add constraint profiles_active_track_fkey
  foreign key (active_track_id)
  references public.learning_tracks(id)
  on delete set null;

commit;

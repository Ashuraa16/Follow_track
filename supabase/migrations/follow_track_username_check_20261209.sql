begin;

create or replace function public.check_username_available(p_username text)
returns boolean
language sql
security definer
set search_path to ''
as $$
  select p_username is not null
    and length(btrim(p_username)) between 3 and 30
    and lower(btrim(p_username)) ~ '^[a-z0-9][a-z0-9._-]*$'
    and not exists (
      select 1
      from public.profiles
      where lower(username) = lower(btrim(p_username))
    );
$$;

revoke all on function public.check_username_available(text) from public, anon, authenticated;
grant execute on function public.check_username_available(text) to anon, authenticated;

commit;

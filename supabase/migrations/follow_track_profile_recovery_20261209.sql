-- Recover a missing Follow Track profile for the authenticated user only.
-- This does not modify existing profiles or create/reset track progress.

begin;

create or replace function public.ensure_current_profile()
returns public.profiles
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_metadata jsonb := coalesce(auth.jwt() -> 'user_metadata', '{}'::jsonb);
  v_display_name text;
  v_username_base text;
  v_username text;
  v_suffix integer := 0;
  v_profile public.profiles;
begin
  if v_user_id is null then
    raise exception 'Authentication is required to recover a profile'
      using errcode = '42501';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_user_id;

  if found then
    return v_profile;
  end if;

  v_display_name := coalesce(
    nullif(pg_catalog.btrim(v_metadata ->> 'display_name'), ''),
    nullif(pg_catalog.btrim(v_metadata ->> 'username'), ''),
    'Learner'
  );
  v_username_base := pg_catalog.left(
    pg_catalog.regexp_replace(
      pg_catalog.lower(coalesce(v_metadata ->> 'username', v_display_name)),
      '[^a-z0-9._-]',
      '',
      'g'
    ),
    30
  );
  v_username_base := pg_catalog.regexp_replace(v_username_base, '^[^a-z0-9]+', '', 'g');

  if pg_catalog.char_length(v_username_base) < 3 or v_username_base !~ '^[a-z0-9]' then
    v_username_base := 'learner_' || pg_catalog.left(pg_catalog.replace(v_user_id::text, '-', ''), 8);
  end if;

  loop
    v_username := case
      when v_suffix = 0 then v_username_base
      else pg_catalog.left(v_username_base, 30 - pg_catalog.char_length(v_suffix::text) - 1) || '_' || v_suffix::text
    end;

    begin
      insert into public.profiles (id, display_name, username)
      values (v_user_id, v_display_name, v_username)
      on conflict (id) do nothing;
    exception
      when unique_violation then
        v_suffix := v_suffix + 1;
        if v_suffix > 100 then
          raise exception 'Could not choose an available username while recovering the profile'
            using errcode = '23505';
        end if;
        continue;
    end;

    select * into v_profile
    from public.profiles
    where id = v_user_id;

    if found then
      return v_profile;
    end if;

    v_suffix := v_suffix + 1;
    if v_suffix > 100 then
      raise exception 'Could not recover the authenticated user profile'
        using errcode = '23505';
    end if;
  end loop;
end;
$function$;

revoke all on function public.ensure_current_profile() from public;
revoke all on function public.ensure_current_profile() from anon;
grant execute on function public.ensure_current_profile() to authenticated;

notify pgrst, 'reload schema';

commit;

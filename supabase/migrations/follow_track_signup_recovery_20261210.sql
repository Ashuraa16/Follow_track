begin;

insert into public.rank_tiers(name, minimum_xp, position)
select 'Rookie', 0, 1
where not exists (
  select 1
  from public.rank_tiers
  where minimum_xp <= 0
);

insert into public.rank_tiers(name, minimum_xp, position)
values
  ('Explorer', 100, 2),
  ('Learner', 500, 3),
  ('Achiever', 1500, 4),
  ('Pro Learner', 3000, 5),
  ('Master', 6000, 6)
on conflict do nothing;

insert into public.league_tiers(name, position, minimum_points)
select 'Starter', 1, 0
where not exists (
  select 1
  from public.league_tiers
  where position = 1
);

insert into public.league_tiers(name, position, minimum_points)
values
  ('Bronze', 2, 500),
  ('Silver', 3, 1000),
  ('Gold', 4, 2000),
  ('Platinum', 5, 4000),
  ('Diamond', 6, 8000)
on conflict do nothing;

insert into public.league_seasons(name, starts_at, ends_at, is_active)
select 'December 2026 League',
       pg_catalog.now() - interval '1 day',
       pg_catalog.now() + interval '29 days',
       true
where not exists (
  select 1
  from public.league_seasons
  where is_active = true
);

create or replace function public.handle_new_user_profile()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_rank_tier uuid;
  v_season uuid;
  v_league_tier uuid;
  v_username text;
  v_username_base text;
  v_suffix integer := 0;
begin
  insert into public.rank_tiers(name, minimum_xp, position)
  select 'Rookie', 0, 1
  where not exists (
    select 1 from public.rank_tiers where minimum_xp <= 0
  )
  on conflict do nothing;

  insert into public.league_tiers(name, position, minimum_points)
  select 'Starter', 1, 0
  where not exists (
    select 1 from public.league_tiers where position = 1
  )
  on conflict do nothing;

  insert into public.league_seasons(name, starts_at, ends_at, is_active)
  select 'December 2026 League',
         pg_catalog.now() - interval '1 day',
         pg_catalog.now() + interval '29 days',
         true
  where not exists (
    select 1 from public.league_seasons where is_active = true
  )
  on conflict do nothing;

  select id into v_rank_tier
  from public.rank_tiers
  where minimum_xp <= 0
  order by minimum_xp desc, position
  limit 1;

  select id into v_season
  from public.league_seasons
  where is_active
  order by starts_at desc
  limit 1;

  select id into v_league_tier
  from public.league_tiers
  where position = 1
  order by minimum_points
  limit 1;

  v_username_base := pg_catalog.left(
    pg_catalog.lower(pg_catalog.btrim(coalesce(
      new.raw_user_meta_data->>'username',
      ''
    ))),
    30
  );
  v_username_base := pg_catalog.regexp_replace(
    v_username_base,
    '[^a-z0-9._-]',
    '',
    'g'
  );
  v_username_base := pg_catalog.regexp_replace(v_username_base, '^[^a-z0-9]+', '', 'g');
  if pg_catalog.char_length(v_username_base) < 3 then
    v_username_base := 'learner_' || pg_catalog.left(replace(new.id::text, '-', ''), 8);
  end if;

  loop
    v_username := case
      when v_suffix = 0 then v_username_base
      else pg_catalog.left(v_username_base, 30 - pg_catalog.char_length(v_suffix::text) - 1)
           || '_' || v_suffix::text
    end;

    if not exists (
      select 1
      from public.profiles
      where lower(username) = lower(v_username)
    ) then
      exit;
    end if;

    v_suffix := v_suffix + 1;
  end loop;

  insert into public.profiles(id, username, display_name)
  values (
    new.id,
    v_username,
    coalesce(
      nullif(pg_catalog.btrim(new.raw_user_meta_data->>'display_name'), ''),
      'Learner'
    )
  )
  on conflict (id) do nothing;

  insert into public.user_preferences(user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  insert into public.user_stats(user_id, rank_tier_id)
  values (new.id, v_rank_tier)
  on conflict (user_id) do update
  set rank_tier_id = coalesce(public.user_stats.rank_tier_id, excluded.rank_tier_id);

  if v_season is not null and v_league_tier is not null then
    insert into public.league_memberships(user_id, season_id, league_tier_id, points)
    values (new.id, v_season, v_league_tier, 0)
    on conflict (user_id, season_id) do nothing;
  end if;

  return new;
end;
$function$;

notify pgrst, 'reload schema';

commit;

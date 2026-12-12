-- Include Auth users whose profile bootstrap did not complete, and provide a safe repair path.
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

  if p_status is not null
    and p_status not in ('active', 'suspended', 'deactivated', 'needs_setup') then
    raise exception using errcode = '22023', message = 'Unsupported account status filter.';
  end if;
  if p_role is not null and p_role not in ('super_admin', 'user') then
    raise exception using errcode = '22023', message = 'Unsupported role filter.';
  end if;

  select count(*) into v_total
    from auth.users au
    left join public.profiles p on p.id = au.id
    left join public.user_roles ur on ur.user_id = au.id
   where (
     v_search is null
     or concat_ws(
       ' ',
       p.display_name,
       p.username,
       au.raw_user_meta_data ->> 'display_name',
       au.raw_user_meta_data ->> 'username',
       au.email
     ) ilike '%' || v_search || '%'
   )
     and (
       p_status is null
       or (p_status = 'needs_setup' and p.id is null)
       or (p_status = 'active' and p.id is not null and public.is_account_active(p.id))
       or (p_status = 'suspended' and p.id is not null and exists (
         select 1 from public.account_restrictions ar
          where ar.user_id = au.id and ar.kind = 'suspended'
            and ar.lifted_at is null
            and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
       ))
       or (p_status = 'deactivated' and p.id is not null and not p.is_active)
     )
     and (
       p_role is null
       or (p_role = 'super_admin' and ur.user_id is not null)
       or (p_role = 'user' and ur.user_id is null)
     );

  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(u) order by u.created_at desc), '[]'::jsonb)
    into v_items
    from (
      select
        au.id as user_id,
        au.email,
        coalesce(
          p.display_name,
          nullif(pg_catalog.btrim(au.raw_user_meta_data ->> 'display_name'), ''),
          case when p.id is null then 'Profile setup required' else 'Learner' end
        ) as display_name,
        coalesce(
          p.username,
          nullif(pg_catalog.lower(pg_catalog.btrim(au.raw_user_meta_data ->> 'username')), '')
        ) as username,
        p.avatar_url,
        p.timezone,
        coalesce(p.is_active, false) as is_active,
        au.created_at,
        au.last_sign_in_at,
        coalesce(ur.role, 'user') as role,
        case
          when p.id is null then 'needs_setup'
          when not p.is_active then 'deactivated'
          else coalesce((
            select ar.kind
              from public.account_restrictions ar
             where ar.user_id = au.id
               and ar.lifted_at is null
               and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
             order by ar.created_at desc
             limit 1
          ), 'active')
        end as account_status,
        (p.id is null) as profile_missing
      from auth.users au
      left join public.profiles p on p.id = au.id
      left join public.user_roles ur on ur.user_id = au.id
      where (
        v_search is null
        or concat_ws(
          ' ',
          p.display_name,
          p.username,
          au.raw_user_meta_data ->> 'display_name',
          au.raw_user_meta_data ->> 'username',
          au.email
        ) ilike '%' || v_search || '%'
      )
        and (
          p_status is null
          or (p_status = 'needs_setup' and p.id is null)
          or (p_status = 'active' and p.id is not null and public.is_account_active(p.id))
          or (p_status = 'suspended' and p.id is not null and exists (
            select 1 from public.account_restrictions ar
             where ar.user_id = au.id and ar.kind = 'suspended'
               and ar.lifted_at is null
               and (ar.expires_at is null or ar.expires_at > pg_catalog.now())
          ))
          or (p_status = 'deactivated' and p.id is not null and not p.is_active)
        )
        and (
          p_role is null
          or (p_role = 'super_admin' and ur.user_id is not null)
          or (p_role = 'user' and ur.user_id is null)
        )
      order by au.created_at desc
      limit v_limit offset v_offset
    ) u;

  return pg_catalog.jsonb_build_object(
    'total', v_total,
    'items', v_items,
    'limit', v_limit,
    'offset', v_offset
  );
end;
$function$;

create or replace function public.admin_repair_user_profile(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_auth auth.users%rowtype;
  v_rank_tier uuid;
  v_season uuid;
  v_league_tier uuid;
  v_username text;
  v_display_name text;
begin
  perform public.assert_super_admin();

  if p_user is null then
    raise exception using errcode = '22023', message = 'A target user is required.';
  end if;

  select * into v_auth
    from auth.users
   where id = p_user
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Auth account not found.';
  end if;

  if exists (select 1 from public.profiles where id = p_user) then
    return pg_catalog.jsonb_build_object(
      'user_id', p_user,
      'already_initialized', true
    );
  end if;

  select id into v_rank_tier
    from public.rank_tiers
   where minimum_xp <= 0
   order by minimum_xp desc, position
   limit 1;
  if v_rank_tier is null then
    raise exception 'Profile repair blocked: no starting rank is configured.';
  end if;

  select id into v_season
    from public.league_seasons
   where is_active
   order by starts_at desc
   limit 1;
  if v_season is null then
    raise exception 'Profile repair blocked: no active league season is configured.';
  end if;

  select id into v_league_tier
    from public.league_tiers
   where position = 1
   order by minimum_points
   limit 1;
  if v_league_tier is null then
    raise exception 'Profile repair blocked: no starting league tier is configured.';
  end if;

  v_username := nullif(pg_catalog.lower(pg_catalog.btrim(v_auth.raw_user_meta_data ->> 'username')), '');
  v_display_name := coalesce(
    nullif(pg_catalog.btrim(v_auth.raw_user_meta_data ->> 'display_name'), ''),
    'Learner'
  );

  insert into public.profiles(id, username, display_name)
  values (p_user, v_username, v_display_name)
  on conflict (id) do nothing;

  insert into public.user_preferences(user_id)
  values (p_user)
  on conflict (user_id) do nothing;

  insert into public.user_stats(user_id, rank_tier_id)
  values (p_user, v_rank_tier)
  on conflict (user_id) do update
    set rank_tier_id = coalesce(public.user_stats.rank_tier_id, excluded.rank_tier_id);

  insert into public.league_memberships(user_id, season_id, league_tier_id, points)
  values (p_user, v_season, v_league_tier, 0)
  on conflict (user_id, season_id) do nothing;

  return pg_catalog.jsonb_build_object(
    'user_id', p_user,
    'already_initialized', false,
    'profile_created', true
  );
end;
$function$;

revoke all on function public.admin_repair_user_profile(uuid) from public, anon;
grant execute on function public.admin_repair_user_profile(uuid) to authenticated;

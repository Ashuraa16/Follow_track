-- Secure browser receipt for public signup approval status.
create table if not exists public.signup_approval_receipts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  receipt_hash text not null unique check (receipt_hash ~ '^[0-9a-f]{64}$'),
  status text not null default 'pending' check (status in ('pending','approved')),
  created_at timestamptz not null default now(),
  approved_at timestamptz
);
alter table public.signup_approval_receipts enable row level security;
revoke all on public.signup_approval_receipts from anon, authenticated;
grant select, insert, update, delete on public.signup_approval_receipts to service_role;

create or replace function public.handle_new_user_profile()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_rank_tier uuid;
  v_season uuid;
  v_league_tier uuid;
  v_receipt_hash text;
begin
  if coalesce(new.raw_app_meta_data->>'follow_track_admin_created','false')<>'true' then
    v_receipt_hash := lower(coalesce(new.raw_user_meta_data->>'approval_receipt_hash',''));
    if v_receipt_hash ~ '^[0-9a-f]{64}$' then
      insert into public.signup_approval_receipts(user_id,receipt_hash,status)
      values(new.id,v_receipt_hash,'pending')
      on conflict(user_id) do update set receipt_hash=excluded.receipt_hash,status='pending',approved_at=null;
    end if;
    return new;
  end if;

  select id into v_rank_tier from public.rank_tiers
   where minimum_xp<=0 order by minimum_xp desc,position limit 1;
  if v_rank_tier is null then raise exception 'Admin-created account blocked: no starting rank is configured.'; end if;
  select id into v_season from public.league_seasons
   where is_active order by starts_at desc limit 1;
  if v_season is null then raise exception 'Admin-created account blocked: no active league season is configured.'; end if;
  select id into v_league_tier from public.league_tiers
   where position=1 order by minimum_points limit 1;
  if v_league_tier is null then raise exception 'Admin-created account blocked: no starting league tier is configured.'; end if;

  insert into public.profiles(id,username,display_name,is_active)
  values(new.id,nullif(lower(trim(new.raw_user_meta_data->>'username')),''),
    coalesce(nullif(trim(new.raw_user_meta_data->>'display_name'),''),'Learner'),true)
  on conflict(id) do nothing;
  insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
  insert into public.user_stats(user_id,rank_tier_id) values(new.id,v_rank_tier)
    on conflict(user_id) do update set rank_tier_id=coalesce(public.user_stats.rank_tier_id,excluded.rank_tier_id);
  insert into public.league_memberships(user_id,season_id,league_tier_id,points)
  values(new.id,v_season,v_league_tier,0) on conflict(user_id,season_id) do nothing;
  return new;
end;
$function$;

create or replace function public.get_signup_approval_status(p_receipt text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_status text; v_created timestamptz; v_approved timestamptz;
begin
  if p_receipt is null or length(p_receipt)<40 or length(p_receipt)>128 then
    return jsonb_build_object('status','invalid');
  end if;
  select r.status,r.created_at,r.approved_at into v_status,v_created,v_approved
  from public.signup_approval_receipts r
  where r.receipt_hash=encode(extensions.digest(convert_to(p_receipt,'UTF8'),'sha256'),'hex');
  if not found then return jsonb_build_object('status','invalid'); end if;
  return jsonb_build_object('status',v_status,'created_at',v_created,'approved_at',v_approved);
end;
$function$;
revoke all on function public.get_signup_approval_status(text) from public;
grant execute on function public.get_signup_approval_status(text) to anon,authenticated;

-- Keep the browser receipt in sync with every approved profile creation path.
create or replace function public.mark_signup_receipt_approved()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  update public.signup_approval_receipts
     set status='approved',approved_at=coalesce(approved_at,now())
   where user_id=new.id;
  return new;
end;
$function$;
drop trigger if exists mark_signup_receipt_approved on public.profiles;
create trigger mark_signup_receipt_approved
after insert on public.profiles
for each row execute function public.mark_signup_receipt_approved();

revoke all on function public.mark_signup_receipt_approved() from public,anon,authenticated;

-- Authenticated users can make a private, fresh-progress copy of an approved v2 AI track.
-- Legacy imports remain paused until their legacy import path is migrated.
create or replace function public.import_track_from_share(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_link public.track_share_links%rowtype;
  v_source public.learning_tracks%rowtype;
  v_new_track uuid;
  v_owner_name text;
  v_special boolean := false;
  v_id_map jsonb;
begin
  if v_user is null then raise exception using errcode='42501',message='Sign in before importing a shared track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select sl.* into v_link from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and ut.archived_at is null and ut.admin_removed_at is null
    and lt.archived_at is null and lt.approval_status='approved' limit 1;
  if not found then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;
  select * into v_source from public.learning_tracks where id=v_link.track_id;
  if coalesce(v_source.schema_version,1) <> 2 then
    raise exception using errcode='55000',message='Importing legacy tracks is still paused. You can continue viewing this shared progress page.';
  end if;
  select coalesce(display_name,'Learner') into v_owner_name from public.profiles where id=v_user;
  v_special:=public.is_special_user(v_user);
  select coalesce(jsonb_object_agg(ti.id::text,gen_random_uuid()::text),'{}'::jsonb)
    into v_id_map from public.track_items ti where ti.track_id=v_source.id;
  insert into public.learning_tracks(
    owner_id,name,subtitle,description,owner_display_name,visibility,source,
    schema_version,content_version,approval_status,submitted_at,reviewed_at,review_note
  ) values (
    v_user,left('Copy of '||v_source.name,100),left(coalesce(v_source.subtitle,''),160),
    coalesce(v_source.description,''),coalesce(v_owner_name,'Learner'),'private','shared_import',
    2,1,case when v_special then 'approved' else 'pending' end,now(),
    case when v_special then now() else null end,
    case when v_special then 'Automatically approved for a Special User.' else null end
  ) returning id into v_new_track;
  insert into public.track_items(
    id,track_id,parent_item_id,item_key,item_type,title,description,position,
    estimated_minutes,is_required,completion_criteria,content,resources,dependencies
  )
  select (v_id_map->>ti.id::text)::uuid,v_new_track,null,ti.item_key,ti.item_type,ti.title,
    ti.description,ti.position,ti.estimated_minutes,ti.is_required,ti.completion_criteria,
    ti.content,ti.resources,ti.dependencies
  from public.track_items ti
  where ti.track_id=v_source.id and ti.parent_item_id is null
  order by ti.position,ti.created_at,ti.id;
  insert into public.track_items(
    id,track_id,parent_item_id,item_key,item_type,title,description,position,
    estimated_minutes,is_required,completion_criteria,content,resources,dependencies
  )
  select (v_id_map->>ti.id::text)::uuid,v_new_track,
    (v_id_map->>ti.parent_item_id::text)::uuid,ti.item_key,ti.item_type,ti.title,
    ti.description,ti.position,ti.estimated_minutes,ti.is_required,ti.completion_criteria,
    ti.content,ti.resources,ti.dependencies
  from public.track_items ti
  where ti.track_id=v_source.id and ti.parent_item_id is not null
  order by ti.position,ti.created_at,ti.id;
  if v_special then
    insert into public.user_tracks(user_id,track_id,role,enrolled_at)
    values(v_user,v_new_track,'owner',now()) on conflict(user_id,track_id) do nothing;
    insert into public.track_progress(user_id,track_id)
    values(v_user,v_new_track) on conflict(user_id,track_id) do nothing;
  end if;
  return v_new_track;
end;
$$;
revoke all on function public.import_track_from_share(text) from public, anon;
grant execute on function public.import_track_from_share(text) to authenticated;

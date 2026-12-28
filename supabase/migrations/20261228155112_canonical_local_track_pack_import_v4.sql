
create or replace function public.clone_track_items_v4(p_source uuid,p_target uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_map jsonb; v_item record;
begin
  select coalesce(jsonb_object_agg(ti.id::text,gen_random_uuid()::text),'{}'::jsonb)
  into v_map from public.track_items ti where ti.track_id=p_source;
  for v_item in
    with recursive item_tree as (
      select ti.*,0 as depth from public.track_items ti
      where ti.track_id=p_source and ti.parent_item_id is null
      union all
      select child.*,parent.depth+1 from public.track_items child
      join item_tree parent on child.parent_item_id=parent.id
      where child.track_id=p_source
    )
    select * from item_tree order by depth,position,created_at,id
  loop
    insert into public.track_items(
      id,track_id,parent_item_id,item_key,item_type,title,description,position,
      estimated_minutes,is_required,completion_criteria,content,resources,dependencies
    ) values(
      (v_map->>v_item.id::text)::uuid,p_target,
      case when v_item.parent_item_id is null then null else (v_map->>v_item.parent_item_id::text)::uuid end,
      v_item.item_key,v_item.item_type,v_item.title,v_item.description,v_item.position,
      v_item.estimated_minutes,v_item.is_required,v_item.completion_criteria,
      v_item.content,v_item.resources,v_item.dependencies
    );
  end loop;
  return v_map;
end;
$function$;
revoke all on function public.clone_track_items_v4(uuid,uuid) from public,anon,authenticated;

create or replace function public.import_track_from_share_v4(p_code text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_link public.track_share_links%rowtype;
  v_source public.learning_tracks%rowtype;
  v_new uuid;
  v_existing_approved boolean;
  v_owner_name text;
  v_special boolean:=false;
  v_map jsonb;
begin
  if v_user is null then raise exception using errcode='42501',message='Sign in before importing a shared track.'; end if;
  if not public.is_account_active(v_user) then raise exception using errcode='42501',message='Your account is not active.'; end if;
  if p_code is null or p_code !~ '^[0-9A-Za-z]{8}$' then
    raise exception using errcode='P0002',message='This shared track is no longer available.';
  end if;

  select sl.* into v_link
  from public.track_share_links sl
  join public.user_tracks ut on ut.user_id=sl.user_id and ut.track_id=sl.track_id
  join public.learning_tracks lt on lt.id=sl.track_id
  where sl.code=p_code and sl.is_active and sl.revoked_at is null
    and public.is_account_active(sl.user_id)
    and ut.archived_at is null and ut.admin_removed_at is null
    and lt.archived_at is null and lt.approval_status='approved'
  limit 1;
  if not found then raise exception using errcode='P0002',message='This shared track is no longer available.'; end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('follow_track.share_import.v4.'||v_user::text||':'||p_code,0)
  );
  select id,(approval_status='approved') into v_new,v_existing_approved
  from public.learning_tracks where owner_id=v_user and import_key='share:'||p_code for update;
  if found then
    update public.learning_tracks set archived_at=null,updated_at=now() where id=v_new and archived_at is not null;
    if v_existing_approved then
      insert into public.user_tracks(user_id,track_id,role,enrolled_at)
      values(v_user,v_new,'owner',now())
      on conflict(user_id,track_id) do update set archived_at=null,admin_removed_at=null;
      insert into public.track_progress(user_id,track_id) values(v_user,v_new)
      on conflict(user_id,track_id) do nothing;
    end if;
    return v_new;
  end if;

  select * into v_source from public.learning_tracks where id=v_link.track_id and schema_version=4;
  if not found then raise exception using errcode='55000',message='Only canonical V4 tracks can be imported.'; end if;
  select coalesce(display_name,'Learner') into v_owner_name from public.profiles where id=v_user;
  v_special:=public.is_special_user(v_user);

  insert into public.learning_tracks(
    owner_id,name,subtitle,description,owner_display_name,visibility,source,
    schema_version,content_version,curriculum_metadata,import_key,approval_status,
    submitted_at,reviewed_at,review_note
  ) values(
    v_user,left('Copy of '||v_source.name,100),left(coalesce(v_source.subtitle,''),160),
    coalesce(v_source.description,''),coalesce(v_owner_name,'Learner'),'private','shared_import',
    4,1,jsonb_set(coalesce(v_source.curriculum_metadata,'{}'::jsonb),'{track,name}',to_jsonb(left('Copy of '||v_source.name,100)),true),
    'share:'||p_code,case when v_special then 'approved' else 'pending' end,now(),
    case when v_special then now() else null end,
    case when v_special then 'Automatically approved for a Special User.' else null end
  ) returning id into v_new;

  v_map:=public.clone_track_items_v4(v_source.id,v_new);
  insert into public.rewards(
    track_id,trigger_type,trigger_id,title,description,icon,reason,kind,cost_label,source
  )
  select v_new,r.trigger_type,
    case when r.trigger_id is null then null else (v_map->>r.trigger_id::text)::uuid end,
    r.title,r.description,r.icon,r.reason,r.kind,r.cost_label,r.source
  from public.rewards r where r.track_id=v_source.id and r.trigger_type in ('module','track');

  if v_special then
    insert into public.user_tracks(user_id,track_id,role,enrolled_at)
    values(v_user,v_new,'owner',now()) on conflict(user_id,track_id) do nothing;
    insert into public.track_progress(user_id,track_id)
    values(v_user,v_new) on conflict(user_id,track_id) do nothing;
  end if;
  return v_new;
end;
$function$;
revoke all on function public.import_track_from_share_v4(text) from public,anon;
grant execute on function public.import_track_from_share_v4(text) to authenticated;

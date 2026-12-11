-- Idempotent learning-track import and import event support.
-- Additive and rerunnable. Existing tracks remain untouched.

begin;

create or replace function public.import_learningquest_v1(p_pack jsonb)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_track uuid;
  v_key text;
  v_track_obj jsonb;
  v_module jsonb;
  v_topic jsonb;
  v_module_id uuid;
  v_topic_id uuid;
  v_position integer := 0;
begin
  if v_user is null then
    raise exception using errcode='42501', message='Sign in.';
  end if;
  if p_pack is null
     or p_pack->>'format' <> 'learning-quest-content'
     or (p_pack->>'schemaVersion')::integer <> 1
  then
    raise exception using errcode='22023', message='Unsupported learning track format.';
  end if;

  v_track_obj := p_pack->'track';
  v_key := md5(jsonb_build_object(
    'name', btrim(v_track_obj->>'name'),
    'modules', coalesce(p_pack->'modules','[]'::jsonb)
  )::text);

  select id into v_track
  from public.learning_tracks
  where owner_id=v_user
    and (
      import_key=v_key
      or (name=btrim(v_track_obj->>'name') and archived_at is null)
    )
  limit 1;

  if v_track is not null then
    update public.learning_tracks
    set import_key=v_key, updated_at=now()
    where id=v_track;
    update public.profiles set active_track_id=v_track, updated_at=now() where id=v_user;
    return v_track;
  end if;

  insert into public.learning_tracks(
    owner_id,name,subtitle,description,owner_display_name,source,schema_version,import_key
  ) values (
    v_user,
    btrim(v_track_obj->>'name'),
    coalesce(v_track_obj->>'subtitle',''),
    coalesce(v_track_obj->>'description',''),
    coalesce(v_track_obj->>'ownerName','Learner'),
    'ai_import',
    1,
    v_key
  ) returning id into v_track;

  insert into public.user_tracks(user_id,track_id,role)
  values(v_user,v_track,'owner');
  insert into public.track_progress(user_id,track_id)
  values(v_user,v_track);
  update public.profiles set active_track_id=v_track, updated_at=now() where id=v_user;

  v_position := 0;
  for v_module in select * from jsonb_array_elements(coalesce(p_pack->'modules','[]'::jsonb))
  loop
    insert into public.track_modules(track_id,position,title)
    values(v_track,v_position,btrim(v_module->>'title'))
    returning id into v_module_id;
    v_position := v_position + 1;

    for v_topic in select * from jsonb_array_elements(coalesce(v_module->'topics','[]'::jsonb))
    loop
      if jsonb_typeof(v_topic)='string' then
        insert into public.track_topics(track_id,module_id,position,title)
        values(v_track,v_module_id,(select count(*)::integer from public.track_topics where module_id=v_module_id),btrim(v_topic#>>'{}'));
      else
        insert into public.track_topics(track_id,module_id,position,title)
        values(v_track,v_module_id,(select count(*)::integer from public.track_topics where module_id=v_module_id),btrim(v_topic->>'title'))
        returning id into v_topic_id;
        for v_topic in select * from jsonb_array_elements(coalesce(v_topic->'subtopics','[]'::jsonb))
        loop
          insert into public.track_topics(track_id,module_id,parent_topic_id,position,title)
          values(v_track,v_module_id,v_topic_id,(select count(*)::integer from public.track_topics where module_id=v_module_id),btrim(v_topic#>>'{}'));
        end loop;
      end if;
    end loop;

    for v_topic in select * from jsonb_array_elements(coalesce(v_module->'questions','[]'::jsonb))
    loop
      insert into public.interview_questions(track_id,module_id,position,body)
      values(v_track,v_module_id,(select count(*)::integer from public.interview_questions where module_id=v_module_id),btrim(v_topic#>>'{}'));
    end loop;

    for v_topic in select * from jsonb_array_elements(coalesce(v_module->'tasks','[]'::jsonb))
    loop
      insert into public.practice_tasks(track_id,module_id,position,body)
      values(v_track,v_module_id,(select count(*)::integer from public.practice_tasks where module_id=v_module_id),btrim(v_topic#>>'{}'));
    end loop;
  end loop;

  insert into public.learning_events(user_id,track_id,event_type,event_key,metadata)
  values(v_user,v_track,'track_imported','track-import:'||v_key, jsonb_build_object('title',btrim(v_track_obj->>'name')))
  on conflict(user_id,event_key) do nothing;

  return v_track;
end;
$function$;

commit;

-- Dynamic learning-section metadata for public progress shares.
-- Sections reference the canonical activity payload; no activity/progress copies are created.
create or replace function public.get_track_share_v8(p_code text)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='3s'
as $function$
declare
  v_payload jsonb;
  v_user uuid;
  v_track uuid;
  v_modules jsonb;
begin
  v_payload:=public.get_track_share(p_code);
  if v_payload is null then return null; end if;
  v_track:=(v_payload->'track'->>'id')::uuid;
  select sl.user_id into v_user
  from public.track_share_links sl
  where sl.code=p_code and sl.track_id=v_track and sl.is_active and sl.revoked_at is null
  limit 1;

  select coalesce(jsonb_agg(
    jsonb_set(m.value,'{learningSections}',coalesce(ls.sections,'[]'::jsonb),true)
    order by m.ordinality
  ),'[]'::jsonb)
  into v_modules
  from jsonb_array_elements(coalesce(v_payload->'modules','[]'::jsonb))
       with ordinality m(value,ordinality)
  left join lateral (
    select jsonb_agg(jsonb_build_object(
      'id',s.id,'key',s.item_key,'title',s.title,'summary',s.description,
      'position',s.position,'estimatedMinutes',s.estimated_minutes,
      'activities',coalesce((
        select jsonb_agg(a.value order by r.position,a.value->>'id')
        from public.track_task_section_activity_refs r
        join jsonb_array_elements(coalesce(m.value->'activities','[]'::jsonb)) a(value)
          on a.value->>'id'=r.activity_id::text
        where r.task_section_id=s.id and r.track_id=v_track
      ),'[]'::jsonb)
    ) order by s.position,s.id) sections
    from public.track_items s
    where s.track_id=v_track and s.parent_item_id=(m.value->>'id')::uuid
      and s.item_type='task_section'
  ) ls on true;

  return jsonb_set(v_payload,'{modules}',v_modules,true);
end;
$function$;

revoke all on function public.get_track_share_v8(text) from public;
grant execute on function public.get_track_share_v8(text) to anon,authenticated;

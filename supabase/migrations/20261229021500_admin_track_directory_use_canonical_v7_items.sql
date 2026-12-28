create or replace function public.admin_list_tracks(p_search text default null,p_limit integer default 50,p_offset integer default 0) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare v_search text:=nullif(pg_catalog.btrim(p_search),''); v_limit integer:=greatest(1,least(coalesce(p_limit,50),100)); v_offset integer:=greatest(coalesce(p_offset,0),0); v_total bigint; v_items jsonb;
begin
perform public.assert_super_admin();
select count(*) into v_total from public.learning_tracks lt where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%';
select coalesce(jsonb_agg(to_jsonb(t) order by t.position,t.created_at desc),'[]'::jsonb) into v_items from (
select lt.id,lt.owner_id,lt.owner_display_name,lt.name,lt.subtitle,lt.description,lt.visibility,lt.source,lt.position,lt.archived_at,lt.content_version,lt.schema_version,lt.created_at,lt.updated_at,lt.approval_status,lt.submitted_at,lt.reviewed_at,lt.review_note,
(select count(*) from public.user_tracks ut where ut.track_id=lt.id and ut.archived_at is null and ut.admin_removed_at is null) enrollment_count,
(select count(*) from public.track_items mi where mi.track_id=lt.id and mi.parent_item_id is null and mi.item_type='module') module_count
from public.learning_tracks lt where v_search is null or concat_ws(' ',lt.name,lt.subtitle,lt.description) ilike '%'||v_search||'%' order by lt.position,lt.created_at desc limit v_limit offset v_offset) t;
return jsonb_build_object('total',v_total,'items',v_items,'limit',v_limit,'offset',v_offset);
end;$function$;
create or replace function public.admin_list_pending_tracks(p_limit integer default 50,p_offset integer default 0) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare v_limit integer:=greatest(1,least(coalesce(p_limit,50),100)); v_offset integer:=greatest(coalesce(p_offset,0),0); v_total bigint; v_items jsonb;
begin
perform public.assert_super_admin();
select count(*) into v_total from public.learning_tracks lt where lt.approval_status='pending' and lt.archived_at is null;
select coalesce(jsonb_agg(to_jsonb(t) order by t.submitted_at asc nulls first),'[]'::jsonb) into v_items from (
select lt.id,lt.owner_id,lt.owner_display_name,lt.name,lt.subtitle,lt.description,lt.source,lt.submitted_at,lt.created_at,
(select count(*) from public.track_items mi where mi.track_id=lt.id and mi.parent_item_id is null and mi.item_type='module') module_count,
(select count(*) from public.track_items ai where ai.track_id=lt.id and ai.item_type not in ('module','main_section','task_section')) activity_count
from public.learning_tracks lt where lt.approval_status='pending' and lt.archived_at is null order by lt.submitted_at asc nulls first limit v_limit offset v_offset) t;
return jsonb_build_object('total',v_total,'items',v_items,'limit',v_limit,'offset',v_offset);
end;$function$;
revoke all on function public.admin_list_tracks(text,integer,integer) from public,anon;
revoke all on function public.admin_list_pending_tracks(integer,integer) from public,anon;
grant execute on function public.admin_list_tracks(text,integer,integer) to authenticated;
grant execute on function public.admin_list_pending_tracks(integer,integer) to authenticated;
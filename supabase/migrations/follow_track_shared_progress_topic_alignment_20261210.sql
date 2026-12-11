-- Align shared progress with the root-level topics returned by export_track.
-- Child topic rows are storage details and are not rendered by the dashboard.

begin;

do $migration$
declare
  v_definition text;
  v_normalized text;
begin
  select pg_catalog.pg_get_functiondef(
    'public.get_shared_progress(text)'::pg_catalog.regprocedure
  )
  into v_definition;

  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'where t[.]track_id = v_link[.]track_id[[:space:]]+group by t[.]module_id',
    'where t.track_id = v_link.track_id and t.parent_topic_id is null group by t.module_id'
  );

  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'where t[.]track_id = v_link[.]track_id and t[.]module_id = m[.]id',
    'where t.track_id = v_link.track_id and t.module_id = m.id and t.parent_topic_id is null'
  );

  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'on t[.]id = p[.]topic_id and t[.]track_id = p[.]track_id[[:space:]]+where p[.]user_id = v_link[.]user_id',
    'on t.id = p.topic_id and t.track_id = p.track_id and t.parent_topic_id is null where p.user_id = v_link.user_id',
    'g'
  );

  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  if pg_catalog.strpos(
       v_normalized,
       'where t.track_id = v_link.track_id and t.parent_topic_id is null group by t.module_id'
     ) = 0
     or pg_catalog.strpos(
       v_normalized,
       'where t.track_id = v_link.track_id and t.module_id = m.id and t.parent_topic_id is null'
     ) = 0
     or (
       pg_catalog.length(v_normalized)
       - pg_catalog.length(pg_catalog.replace(
           v_normalized,
           'on t.id = p.topic_id and t.track_id = p.track_id and t.parent_topic_id is null where p.user_id = v_link.user_id',
           ''
         ))
     ) / pg_catalog.length(
       'on t.id = p.topic_id and t.track_id = p.track_id and t.parent_topic_id is null where p.user_id = v_link.user_id'
     ) <> 2 then
    raise exception 'Could not align shared-progress topic filters.';
  end if;

  execute v_definition;
end
$migration$;

commit;

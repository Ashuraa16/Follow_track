-- Keep the legacy V4 share-import RPC name as a compatibility wrapper.
-- The generic importer supports V2/V3/V4/V7 and copies canonical Task Section refs.
create or replace function public.import_track_from_share_v4(p_code text)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
begin
  return public.import_track_from_share(p_code);
end;
$function$;

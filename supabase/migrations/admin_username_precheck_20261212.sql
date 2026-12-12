create or replace function public.admin_username_exists(p_username text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_username text := nullif(pg_catalog.lower(pg_catalog.btrim(p_username)), '');
begin
  perform public.assert_super_admin();
  if v_username is null then
    raise exception using errcode = '22023', message = 'A username is required.';
  end if;
  return exists (
    select 1
      from public.profiles p
     where pg_catalog.lower(p.username) = v_username
  );
end;
$function$;

revoke all on function public.admin_username_exists(text) from public, anon;
grant execute on function public.admin_username_exists(text) to authenticated;
notify pgrst, 'reload schema';
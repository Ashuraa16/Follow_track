begin;

-- Claiming an invitation is an atomic admin operation. A stale "sending"
-- claim can be recovered after ten minutes if an Edge Function crashed.
create or replace function public.admin_claim_registration_invitation(
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.registration_requests%rowtype;
begin
  perform public.assert_super_admin();

  if p_request_id is null then
    raise exception using errcode = '22023', message = 'A registration request is required.';
  end if;

  select * into v_request
    from public.registration_requests
   where id = p_request_id
   for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Registration request not found.';
  end if;
  if v_request.review_status <> 'approved' then
    raise exception using errcode = '55000', message = 'Only approved requests can receive an invitation.';
  end if;

  if v_request.invitation_status = 'sent' then
    return pg_catalog.jsonb_build_object(
      'claimed', false, 'already_sent', true,
      'invitation_status', v_request.invitation_status
    );
  end if;

  if v_request.invitation_status = 'sending'
     and v_request.updated_at > pg_catalog.now() - interval '10 minutes' then
    return pg_catalog.jsonb_build_object(
      'claimed', false, 'in_progress', true,
      'invitation_status', v_request.invitation_status
    );
  end if;

  if v_request.invitation_status not in ('pending', 'failed', 'sending') then
    raise exception using errcode = '55000', message = 'This request is not eligible for an invitation.';
  end if;

  update public.registration_requests
     set invitation_status = 'sending',
         invitation_attempts = invitation_attempts + 1,
         invitation_error = null,
         updated_at = pg_catalog.now()
   where id = p_request_id
   returning * into v_request;

  return pg_catalog.jsonb_build_object(
    'claimed', true,
    'request', pg_catalog.jsonb_build_object(
      'id', v_request.id,
      'display_name', v_request.display_name,
      'username', v_request.username,
      'email', v_request.email,
      'invitation_attempts', v_request.invitation_attempts
    )
  );
end;
$function$;

revoke all on function public.admin_claim_registration_invitation(uuid)
  from public, anon, authenticated;
grant execute on function public.admin_claim_registration_invitation(uuid)
  to authenticated;

notify pgrst, 'reload schema';

commit;

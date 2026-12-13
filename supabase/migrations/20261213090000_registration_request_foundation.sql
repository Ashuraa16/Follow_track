begin;

-- Public applicants are not Auth users. Auth/profile creation happens only
-- after a Super Admin approves a request and the trusted server sends an invite.
create table if not exists public.registration_requests (
  id uuid primary key default gen_random_uuid(),
  display_name text not null,
  username text not null,
  email text not null,
  request_note text,
  review_status text not null default 'pending_review',
  invitation_status text not null default 'not_sent',
  invitation_attempts integer not null default 0,
  invitation_error text,
  invitation_sent_at timestamptz,
  auth_user_id uuid references auth.users(id) on delete set null,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  reviewer_notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint registration_requests_display_name_length
    check (char_length(btrim(display_name)) between 2 and 80),
  constraint registration_requests_username_format
    check (username = lower(btrim(username))
       and username ~ '^[a-z0-9][a-z0-9._-]{2,29}$'),
  constraint registration_requests_email_format
    check (email = lower(btrim(email))
       and char_length(email) between 6 and 254
       and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  constraint registration_requests_note_length
    check (request_note is null or char_length(request_note) <= 500),
  constraint registration_requests_review_status
    check (review_status in ('pending_review', 'approved', 'rejected')),
  constraint registration_requests_invitation_status
    check (invitation_status in ('not_sent', 'pending', 'sending', 'sent', 'failed')),
  constraint registration_requests_invitation_attempts_nonnegative
    check (invitation_attempts >= 0),
  constraint registration_requests_reviewer_notes_length
    check (reviewer_notes is null or char_length(reviewer_notes) <= 1000),
  constraint registration_requests_invitation_error_length
    check (invitation_error is null or char_length(invitation_error) <= 1000)
);

create unique index if not exists registration_requests_active_email_uidx
  on public.registration_requests (lower(email))
  where review_status in ('pending_review', 'approved');
create unique index if not exists registration_requests_active_username_uidx
  on public.registration_requests (lower(username))
  where review_status in ('pending_review', 'approved');
create unique index if not exists registration_requests_auth_user_uidx
  on public.registration_requests (auth_user_id)
  where auth_user_id is not null;
create index if not exists registration_requests_status_created_idx
  on public.registration_requests (review_status, created_at desc);
create index if not exists registration_requests_invitation_status_idx
  on public.registration_requests (invitation_status, updated_at desc)
  where review_status = 'approved';

-- Store only HMAC fingerprints. Never persist raw client IP or email values here.
create table if not exists public.registration_request_rate_limits (
  subject_hash text primary key,
  window_started_at timestamptz not null,
  request_count integer not null default 0,
  updated_at timestamptz not null default now(),
  constraint registration_request_rate_limits_hash_format
    check (subject_hash ~ '^[a-f0-9]{64}$'),
  constraint registration_request_rate_limits_count_nonnegative
    check (request_count >= 0)
);
create index if not exists registration_request_rate_limits_updated_idx
  on public.registration_request_rate_limits (updated_at);

alter table public.registration_requests enable row level security;
alter table public.registration_request_rate_limits enable row level security;

revoke all on table public.registration_requests from public, anon, authenticated;
revoke all on table public.registration_request_rate_limits from public, anon, authenticated;
grant all on table public.registration_requests to service_role;
grant all on table public.registration_request_rate_limits to service_role;

-- Atomic fixed-window limiter. The Edge Function HMACs IP/email identifiers
-- with a server-only pepper before calling this function.
create or replace function public.consume_registration_request_rate_limit(
  p_subject_hash text,
  p_max_requests integer default 5,
  p_window_seconds integer default 3600
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_count integer;
  v_started_at timestamptz;
  v_reset_at timestamptz;
begin
  if p_subject_hash is null or p_subject_hash !~ '^[a-f0-9]{64}$'
     or p_max_requests is null or p_max_requests < 1 or p_max_requests > 20
     or p_window_seconds is null or p_window_seconds < 1 or p_window_seconds > 86400 then
    raise exception using errcode = '22023', message = 'Invalid rate-limit parameters.';
  end if;

  -- Bounded cleanup keeps stale HMAC fingerprints from growing indefinitely.
  delete from public.registration_request_rate_limits
   where ctid in (
     select ctid from public.registration_request_rate_limits
      where updated_at < pg_catalog.now() - interval '7 days'
      order by updated_at limit 100
   );

  insert into public.registration_request_rate_limits (
    subject_hash, window_started_at, request_count, updated_at
  )
  values (p_subject_hash, pg_catalog.now(), 1, pg_catalog.now())
  on conflict (subject_hash) do update
    set window_started_at = case
          when public.registration_request_rate_limits.window_started_at
                 + pg_catalog.make_interval(secs => p_window_seconds) <= pg_catalog.now()
            then pg_catalog.now()
          else public.registration_request_rate_limits.window_started_at
        end,
        request_count = case
          when public.registration_request_rate_limits.window_started_at
                 + pg_catalog.make_interval(secs => p_window_seconds) <= pg_catalog.now()
            then 1
          else public.registration_request_rate_limits.request_count + 1
        end,
        updated_at = pg_catalog.now()
  returning request_count, window_started_at
    into v_count, v_started_at;

  v_reset_at := v_started_at + pg_catalog.make_interval(secs => p_window_seconds);
  return pg_catalog.jsonb_build_object(
    'allowed', v_count <= p_max_requests,
    'remaining', greatest(p_max_requests - v_count, 0),
    'retry_after_seconds', greatest(
      0,
      ceil(extract(epoch from (v_reset_at - pg_catalog.now())))::integer
    )
  );
end;
$function$;

-- This RPC is server-only. The public Edge Function performs CAPTCHA,
-- origin, payload-size, and IP/email rate-limit checks before calling it.
create or replace function public.submit_registration_request(
  p_display_name text,
  p_username text,
  p_email text,
  p_request_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_display_name text := nullif(pg_catalog.btrim(p_display_name), '');
  v_username text := nullif(pg_catalog.lower(pg_catalog.btrim(p_username)), '');
  v_email text := nullif(pg_catalog.lower(pg_catalog.btrim(p_email)), '');
  v_note text := nullif(pg_catalog.btrim(p_request_note), '');
  v_recent_requests integer;
begin
  if v_display_name is null
     or pg_catalog.char_length(v_display_name) < 2
     or pg_catalog.char_length(v_display_name) > 80 then
    raise exception using errcode = '22023', message = 'Enter a display name between 2 and 80 characters.';
  end if;

  if v_username is null
     or pg_catalog.char_length(v_username) < 3
     or pg_catalog.char_length(v_username) > 30
     or v_username !~ '^[a-z0-9][a-z0-9._-]{2,29}$' then
    raise exception using errcode = '22023', message = 'Username must be 3–30 characters and use letters, numbers, dots, underscores, or hyphens.';
  end if;

  if v_email is null
     or pg_catalog.char_length(v_email) > 254
     or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception using errcode = '22023', message = 'Enter a valid email address.';
  end if;

  if v_note is not null and pg_catalog.char_length(v_note) > 500 then
    raise exception using errcode = '22023', message = 'The optional note must be 500 characters or fewer.';
  end if;

  -- Generic success avoids turning this endpoint into an account-existence oracle.
  if exists (
    select 1 from auth.users au
     where pg_catalog.lower(au.email) = v_email
  ) or exists (
    select 1 from public.profiles p
     where pg_catalog.lower(p.username) = v_username
  ) or exists (
    select 1 from public.registration_requests rr
     where rr.review_status in ('pending_review', 'approved')
       and (pg_catalog.lower(rr.email) = v_email
         or pg_catalog.lower(rr.username) = v_username)
  ) then
    return pg_catalog.jsonb_build_object('submitted', true);
  end if;

  select pg_catalog.count(*)::integer
    into v_recent_requests
    from public.registration_requests rr
   where pg_catalog.lower(rr.email) = v_email
     and rr.created_at >= pg_catalog.now() - interval '24 hours';

  if v_recent_requests >= 3 then
    return pg_catalog.jsonb_build_object('submitted', true);
  end if;

  insert into public.registration_requests (
    display_name, username, email, request_note
  )
  values (v_display_name, v_username, v_email, v_note)
  on conflict do nothing;

  return pg_catalog.jsonb_build_object('submitted', true);
end;
$function$;

create or replace function public.admin_get_registration_request_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  perform public.assert_super_admin();
  return pg_catalog.jsonb_build_object(
    'pending_count', (
      select pg_catalog.count(*) from public.registration_requests
       where review_status = 'pending_review'
    ),
    'approved_awaiting_invitation_count', (
      select pg_catalog.count(*) from public.registration_requests
       where review_status = 'approved'
         and invitation_status in ('pending', 'failed')
    ),
    'latest_request_at', (
      select pg_catalog.max(created_at) from public.registration_requests
    )
  );
end;
$function$;

create or replace function public.admin_list_registration_requests(
  p_status text default 'pending_review',
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_status text := coalesce(nullif(pg_catalog.lower(pg_catalog.btrim(p_status)), ''), 'pending_review');
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  perform public.assert_super_admin();

  if v_status not in ('pending_review', 'approved', 'rejected', 'all') then
    raise exception using errcode = '22023', message = 'Unsupported registration request status.';
  end if;

  select pg_catalog.count(*) into v_total
    from public.registration_requests rr
   where (v_status = 'all' or rr.review_status = v_status)
     and (v_search is null
       or concat_ws(' ', rr.display_name, rr.username, rr.email) ilike '%' || v_search || '%');

  select coalesce(
    pg_catalog.jsonb_agg(pg_catalog.to_jsonb(q) order by q.created_at desc),
    '[]'::jsonb
  ) into v_items
    from (
      select rr.id, rr.display_name, rr.username, rr.email, rr.request_note,
             rr.review_status, rr.invitation_status, rr.invitation_attempts,
             rr.invitation_error, rr.invitation_sent_at, rr.auth_user_id,
             rr.reviewed_by, rr.reviewed_at, rr.reviewer_notes,
             rr.created_at, rr.updated_at,
             reviewer.display_name as reviewer_display_name
        from public.registration_requests rr
        left join public.profiles reviewer on reviewer.id = rr.reviewed_by
       where (v_status = 'all' or rr.review_status = v_status)
         and (v_search is null
           or concat_ws(' ', rr.display_name, rr.username, rr.email) ilike '%' || v_search || '%')
       order by rr.created_at desc
       limit v_limit offset v_offset
    ) q;

  return pg_catalog.jsonb_build_object(
    'total', v_total, 'items', v_items, 'limit', v_limit, 'offset', v_offset
  );
end;
$function$;

create or replace function public.admin_review_registration_request(
  p_request_id uuid,
  p_decision text,
  p_reviewer_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.registration_requests%rowtype;
  v_decision text := pg_catalog.lower(pg_catalog.btrim(p_decision));
  v_notes text := nullif(pg_catalog.btrim(p_reviewer_notes), '');
begin
  perform public.assert_super_admin();

  if p_request_id is null or v_decision is null
     or v_decision not in ('approve', 'reject') then
    raise exception using errcode = '22023', message = 'A request and a valid approve/reject decision are required.';
  end if;
  if v_notes is not null and pg_catalog.char_length(v_notes) > 1000 then
    raise exception using errcode = '22023', message = 'Reviewer notes must be 1000 characters or fewer.';
  end if;

  select * into v_request
    from public.registration_requests
   where id = p_request_id
   for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Registration request not found.';
  end if;
  if v_request.review_status <> 'pending_review' then
    raise exception using errcode = '55000', message = 'This registration request has already been reviewed.';
  end if;

  update public.registration_requests
     set review_status = case when v_decision = 'approve' then 'approved' else 'rejected' end,
         invitation_status = case when v_decision = 'approve' then 'pending' else 'not_sent' end,
         reviewed_by = auth.uid(),
         reviewed_at = pg_catalog.now(),
         reviewer_notes = v_notes,
         updated_at = pg_catalog.now()
   where id = p_request_id
   returning * into v_request;

  insert into public.admin_audit_logs (
    actor_id, action, target_type, target_id, metadata
  )
  values (
    auth.uid(),
    case when v_decision = 'approve'
      then 'registration_request_approved'
      else 'registration_request_rejected'
    end,
    'registration_request',
    p_request_id::text,
    pg_catalog.jsonb_build_object(
      'email', v_request.email,
      'username', v_request.username,
      'review_status', v_request.review_status
    )
  );

  return pg_catalog.jsonb_build_object(
    'id', v_request.id,
    'review_status', v_request.review_status,
    'invitation_status', v_request.invitation_status,
    'reviewed_at', v_request.reviewed_at
  );
end;
$function$;

revoke all on function public.consume_registration_request_rate_limit(text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.submit_registration_request(text, text, text, text)
  from public, anon, authenticated;
revoke all on function public.admin_get_registration_request_summary()
  from public, anon, authenticated;
revoke all on function public.admin_list_registration_requests(text, text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.admin_review_registration_request(uuid, text, text)
  from public, anon, authenticated;

grant execute on function public.consume_registration_request_rate_limit(text, integer, integer)
  to service_role;
grant execute on function public.submit_registration_request(text, text, text, text)
  to service_role;
grant execute on function public.admin_get_registration_request_summary()
  to authenticated;
grant execute on function public.admin_list_registration_requests(text, text, integer, integer)
  to authenticated;
grant execute on function public.admin_review_registration_request(uuid, text, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;

     or p_max_requests is null or p_max_requests < 1 or p_max_requests > 20
     or p_window_seconds is null or p_window_seconds < 1 or p_window_seconds > 86400 then
    raise exception using errcode = '22023', message = 'Invalid rate-limit parameters.';
  end if;

  -- Opportunistic bounded cleanup avoids requiring pg_cron for this small
  -- operational table while preventing unbounded stale fingerprint growth.
  delete from public.registration_request_rate_limits
   where ctid in (
     select ctid
       from public.registration_request_rate_limits
      where updated_at < pg_catalog.now() - interval '7 days'
      order by updated_at
      limit 100
   );

  insert into public.registration_request_rate_limits (
    subject_hash, window_started_at, request_count, updated_at
  )
  values (p_subject_hash, pg_catalog.now(), 1, pg_catalog.now())
  on conflict (subject_hash) do update
    set window_started_at = case
          when public.registration_request_rate_limits.window_started_at
                 + pg_catalog.make_interval(secs => p_window_seconds) <= pg_catalog.now()
            then pg_catalog.now()
          else public.registration_request_rate_limits.window_started_at
        end,
        request_count = case
          when public.registration_request_rate_limits.window_started_at
                 + pg_catalog.make_interval(secs => p_window_seconds) <= pg_catalog.now()
            then 1
          else public.registration_request_rate_limits.request_count + 1
        end,
        updated_at = pg_catalog.now()
  returning request_count, window_started_at
    into v_count, v_started_at;

  v_reset_at := v_started_at + pg_catalog.make_interval(secs => p_window_seconds);
  return pg_catalog.jsonb_build_object(
    'allowed', v_count <= p_max_requests,
    'remaining', greatest(p_max_requests - v_count, 0),
    'retry_after_seconds', greatest(
      0,
      ceil(extract(epoch from (v_reset_at - pg_catalog.now())))::integer
    )
  );
end;
$function$;

-- This RPC is server-only. The public Edge Function performs CAPTCHA,
-- origin, payload-size, and IP/email rate-limit checks before calling it.
create or replace function public.submit_registration_request(
  p_display_name text,
  p_username text,
  p_email text,
  p_request_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_display_name text := nullif(pg_catalog.btrim(p_display_name), '');
  v_username text := nullif(pg_catalog.lower(pg_catalog.btrim(p_username)), '');
  v_email text := nullif(pg_catalog.lower(pg_catalog.btrim(p_email)), '');
  v_note text := nullif(pg_catalog.btrim(p_request_note), '');
  v_recent_requests integer;
begin
  if v_display_name is null
     or pg_catalog.char_length(v_display_name) < 2
     or pg_catalog.char_length(v_display_name) > 80 then
    raise exception using errcode = '22023', message = 'Enter a display name between 2 and 80 characters.';
  end if;

  if v_username is null
     or pg_catalog.char_length(v_username) < 3
     or pg_catalog.char_length(v_username) > 30
     or v_username !~ '^[a-z0-9][a-z0-9._-]{2,29}$' then
    raise exception using errcode = '22023', message = 'Username must be 3–30 characters and use letters, numbers, dots, underscores, or hyphens.';
  end if;

  if v_email is null
     or pg_catalog.char_length(v_email) > 254
     or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception using errcode = '22023', message = 'Enter a valid email address.';
  end if;

  if v_note is not null and pg_catalog.char_length(v_note) > 500 then
    raise exception using errcode = '22023', message = 'The optional note must be 500 characters or fewer.';
  end if;

  -- Generic success avoids turning this endpoint into an account-existence oracle.
  if exists (
    select 1 from auth.users au
     where pg_catalog.lower(au.email) = v_email
  ) or exists (
    select 1 from public.profiles p
     where pg_catalog.lower(p.username) = v_username
  ) or exists (
    select 1 from public.registration_requests rr
     where rr.review_status in ('pending_review', 'approved')
       and (pg_catalog.lower(rr.email) = v_email
         or pg_catalog.lower(rr.username) = v_username)
  ) then
    return pg_catalog.jsonb_build_object('submitted', true);
  end if;

  select pg_catalog.count(*)::integer
    into v_recent_requests
    from public.registration_requests rr
   where pg_catalog.lower(rr.email) = v_email
     and rr.created_at >= pg_catalog.now() - interval '24 hours';

  if v_recent_requests >= 3 then
    return pg_catalog.jsonb_build_object('submitted', true);
  end if;

  insert into public.registration_requests (
    display_name, username, email, request_note
  )
  values (v_display_name, v_username, v_email, v_note)
  on conflict do nothing;

  return pg_catalog.jsonb_build_object('submitted', true);
end;
$function$;

create or replace function public.admin_get_registration_request_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  perform public.assert_super_admin();
  return pg_catalog.jsonb_build_object(
    'pending_count', (
      select pg_catalog.count(*) from public.registration_requests
       where review_status = 'pending_review'
    ),
    'approved_awaiting_invitation_count', (
      select pg_catalog.count(*) from public.registration_requests
       where review_status = 'approved'
         and invitation_status in ('pending', 'failed')
    ),
    'latest_request_at', (
      select pg_catalog.max(created_at) from public.registration_requests
    )
  );
end;
$function$;

create or replace function public.admin_list_registration_requests(
  p_status text default 'pending_review',
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_status text := coalesce(nullif(pg_catalog.lower(pg_catalog.btrim(p_status)), ''), 'pending_review');
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  perform public.assert_super_admin();

  if v_status not in ('pending_review', 'approved', 'rejected', 'all') then
    raise exception using errcode = '22023', message = 'Unsupported registration request status.';
  end if;

  select pg_catalog.count(*) into v_total
    from public.registration_requests rr
   where (v_status = 'all' or rr.review_status = v_status)
     and (v_search is null
       or concat_ws(' ', rr.display_name, rr.username, rr.email) ilike '%' || v_search || '%');

  select coalesce(
    pg_catalog.jsonb_agg(pg_catalog.to_jsonb(q) order by q.created_at desc),
    '[]'::jsonb
  ) into v_items
    from (
      select rr.id, rr.display_name, rr.username, rr.email, rr.request_note,
             rr.review_status, rr.invitation_status, rr.invitation_attempts,
             rr.invitation_error, rr.invitation_sent_at, rr.auth_user_id,
             rr.reviewed_by, rr.reviewed_at, rr.reviewer_notes,
             rr.created_at, rr.updated_at,
             reviewer.display_name as reviewer_display_name
        from public.registration_requests rr
        left join public.profiles reviewer on reviewer.id = rr.reviewed_by
       where (v_status = 'all' or rr.review_status = v_status)
         and (v_search is null
           or concat_ws(' ', rr.display_name, rr.username, rr.email) ilike '%' || v_search || '%')
       order by rr.created_at desc
       limit v_limit offset v_offset
    ) q;

  return pg_catalog.jsonb_build_object(
    'total', v_total, 'items', v_items, 'limit', v_limit, 'offset', v_offset
  );
end;
$function$;

create or replace function public.admin_review_registration_request(
  p_request_id uuid,
  p_decision text,
  p_reviewer_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.registration_requests%rowtype;
  v_decision text := pg_catalog.lower(pg_catalog.btrim(p_decision));
  v_notes text := nullif(pg_catalog.btrim(p_reviewer_notes), '');
begin
  perform public.assert_super_admin();

  if p_request_id is null or v_decision is null
     or v_decision not in ('approve', 'reject') then
    raise exception using errcode = '22023', message = 'A request and a valid approve/reject decision are required.';
  end if;
  if v_notes is not null and pg_catalog.char_length(v_notes) > 1000 then
    raise exception using errcode = '22023', message = 'Reviewer notes must be 1000 characters or fewer.';
  end if;

  select * into v_request
    from public.registration_requests
   where id = p_request_id
   for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Registration request not found.';
  end if;
  if v_request.review_status <> 'pending_review' then
    raise exception using errcode = '55000', message = 'This registration request has already been reviewed.';
  end if;

  update public.registration_requests
     set review_status = case when v_decision = 'approve' then 'approved' else 'rejected' end,
         invitation_status = case when v_decision = 'approve' then 'pending' else 'not_sent' end,
         reviewed_by = auth.uid(),
         reviewed_at = pg_catalog.now(),
         reviewer_notes = v_notes,
         updated_at = pg_catalog.now()
   where id = p_request_id
   returning * into v_request;

  insert into public.admin_audit_logs (
    actor_id, action, target_type, target_id, metadata
  )
  values (
    auth.uid(),
    case when v_decision = 'approve'
      then 'registration_request_approved'
      else 'registration_request_rejected'
    end,
    'registration_request',
    p_request_id::text,
    pg_catalog.jsonb_build_object(
      'email', v_request.email,
      'username', v_request.username,
      'review_status', v_request.review_status
    )
  );

  return pg_catalog.jsonb_build_object(
    'id', v_request.id,
    'review_status', v_request.review_status,
    'invitation_status', v_request.invitation_status,
    'reviewed_at', v_request.reviewed_at
  );
end;
$function$;

revoke all on function public.consume_registration_request_rate_limit(text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.submit_registration_request(text, text, text, text)
  from public, anon, authenticated;
revoke all on function public.admin_get_registration_request_summary()
  from public, anon, authenticated;
revoke all on function public.admin_list_registration_requests(text, text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.admin_review_registration_request(uuid, text, text)
  from public, anon, authenticated;

grant execute on function public.consume_registration_request_rate_limit(text, integer, integer)
  to service_role;
grant execute on function public.submit_registration_request(text, text, text, text)
  to service_role;
grant execute on function public.admin_get_registration_request_summary()
  to authenticated;
grant execute on function public.admin_list_registration_requests(text, text, integer, integer)
  to authenticated;
grant execute on function public.admin_review_registration_request(uuid, text, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;

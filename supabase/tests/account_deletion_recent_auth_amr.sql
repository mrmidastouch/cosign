-- The only confirmation in this fixture records a request. Every row is rolled
-- back, and neither Auth, Storage, nor the erasure worker is touched.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, email_confirmed_at,
  last_sign_in_at, confirmation_token, recovery_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009911',
  'recent-auth-amr@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  null, null, null
);

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009911', true
);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009911","role":"authenticated"}',
  true
);
set local role authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009911';
  v_request constant uuid := '00000000-0000-0000-0000-000000009912';
  v_now bigint := pg_catalog.floor(
    pg_catalog.date_part('epoch', pg_catalog.clock_timestamp())
  )::bigint;
  v_blocked boolean;
  v_status jsonb;
  v_retry jsonb;
  v_deadline timestamptz;
begin
  v_status := public.request_my_account_deletion(v_request);
  if v_status #>> '{request,status}' <> 'requested' then
    raise exception 'synthetic deletion request was not created';
  end if;

  -- A recent auth_time cannot make a routine token refresh count as a fresh
  -- authentication event.
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'token_refresh', 'timestamp', v_now
    ))
  )::text, true);
  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_reauthentication_required' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'token refresh unexpectedly satisfied recent authentication';
  end if;

  -- A stale password event is still stale even when a caller supplies a fresh
  -- auth_time field.
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now - 601
    ))
  )::text, true);
  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_reauthentication_required' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'stale authentication unexpectedly confirmed deletion';
  end if;

  -- Malformed timestamps and a missing AMR claim fail closed.
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'oauth', 'timestamp', 'not-an-epoch'
    ))
  )::text, true);
  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_reauthentication_required' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'malformed AMR timestamp unexpectedly confirmed deletion';
  end if;

  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now
  )::text, true);
  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_reauthentication_required' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'missing AMR unexpectedly confirmed deletion';
  end if;

  -- Supabase OAuth sign-in is a fresh authentication method and is accepted
  -- when its server-issued AMR timestamp falls within the ten-minute window.
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'oauth', 'timestamp', v_now
    ))
  )::text, true);
  v_status := public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  v_deadline := (v_status #>> '{request,cancellation_deadline_at}')::timestamptz;
  if v_status #>> '{request,status}' <> 'confirmed_pending_review'
      or v_status ->> 'deletion_execution_enabled' <> 'false'
      or v_deadline is not null then
    raise exception 'fresh OAuth authentication did not queue a deadline-free review request';
  end if;

  -- Retrying the same confirmation after the short reauthentication window
  -- returns the already-confirmed request without changing its schedule.
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now - 601
    ))
  )::text, true);
  v_retry := public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  if v_retry #>> '{request,status}' <> 'confirmed_pending_review'
      or v_retry #>> '{request,confirmed_at}' <> v_status #>> '{request,confirmed_at}'
      or (v_retry #>> '{request,cancellation_deadline_at}') is distinct from
        (v_status #>> '{request,cancellation_deadline_at}') then
    raise exception 'same-request confirmation retry changed the recorded deletion schedule';
  end if;

  v_retry := public.cancel_my_account_deletion(v_request);
  if v_retry #>> '{request,status}' <> 'cancelled' then
    raise exception 'pending-review deletion request was not cancellable';
  end if;
end;
$$;

reset role;

do $$
declare
  v_confirmation_events bigint;
begin
  if not exists (
    select 1 from auth.users
    where id = '00000000-0000-0000-0000-000000009911'
  ) then
    raise exception 'review-only confirmation unexpectedly deleted its Auth user';
  end if;
  select pg_catalog.count(*) into v_confirmation_events
    from public.audit_events event
    where event.actor_user_id = '00000000-0000-0000-0000-000000009911'
      and event.subject_id = '00000000-0000-0000-0000-000000009912'
      and event.action = 'account_deletion_confirmed';
  if v_confirmation_events <> 1 then
    raise exception 'same-request retry duplicated the confirmation audit transition';
  end if;
end;
$$;

rollback;

select 'account_deletion_recent_auth_amr PASS' as result;

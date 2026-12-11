-- Historical regression for migration 20261108000200 only: this verifies the
-- state written by that migration in sequence, not current Owner approval. The
-- next forward correction restores the unresolved duration gate and no deadline.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, email_confirmed_at,
  last_sign_in_at, confirmation_token, recovery_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009941',
  'deletion-thirty-day@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  null, null, null
);

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009941', true
);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009941","role":"authenticated"}',
  true
);

do $$
begin
  if not exists (
    select 1 from cosign_private.account_lifecycle_policy_gates gate
    where gate.gate_key = 'deletion_cancellation_duration'
      and gate.disposition = 'approved'
      and gate.approved_at is not null
      and gate.reviewer_reference like 'Owner approved 30 calendar days%'
  ) then
    raise exception 'owner-approved 30-day policy decision is not recorded';
  end if;
  if exists (
    select 1 from cosign_private.account_lifecycle_policy_gates gate
    where gate.gate_key <> 'deletion_cancellation_duration'
      and gate.disposition <> 'pending'
  ) then
    raise exception 'recording duration approval changed an independent policy gate';
  end if;
end;
$$;

set local role authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009941';
  v_request constant uuid := '00000000-0000-0000-0000-000000009942';
  v_now bigint := pg_catalog.floor(
    pg_catalog.date_part('epoch', pg_catalog.clock_timestamp())
  )::bigint;
  v_status jsonb;
  v_retry jsonb;
  v_confirmed_at timestamptz;
  v_deadline timestamptz;
begin
  v_status := public.request_my_account_deletion(v_request);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now
    ))
  )::text, true);

  v_status := public.confirm_my_account_deletion(
    v_request, 'DELETE MY COSIGN ACCOUNT'
  );
  v_confirmed_at := (v_status #>> '{request,confirmed_at}')::timestamptz;
  v_deadline := (v_status #>> '{request,cancellation_deadline_at}')::timestamptz;
  if v_status #>> '{request,status}' <> 'confirmed_pending_review'
      or v_confirmed_at is null
      or v_deadline is distinct from v_confirmed_at + interval '30 days'
      or v_status ->> 'deletion_execution_enabled' <> 'false' then
    raise exception 'confirmation did not apply the approved 30-day cancellable window';
  end if;

  v_retry := public.confirm_my_account_deletion(
    v_request, 'DELETE MY COSIGN ACCOUNT'
  );
  if (v_retry #>> '{request,cancellation_deadline_at}')::timestamptz
       is distinct from v_deadline then
    raise exception 'an idempotent confirmation retry changed the cancellation deadline';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if public.schedule_ready_account_deletions() <> 0 then
    raise exception 'duration approval bypassed independent policy/worker gates';
  end if;
end;
$$;

reset role;
do $$
begin
  if exists (
    select 1 from cosign_private.account_lifecycle_policy_control control
    where control.singleton and (
      control.deletion_execution_enabled
      or control.deletion_worker_ready
      or control.deletion_erasure_ready
    )
  ) then
    raise exception 'duration approval enabled a destructive execution switch';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009941', true
);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009941","role":"authenticated"}',
  true
);
set local role authenticated;
do $$
declare
  v_status jsonb;
begin
  v_status := public.cancel_my_account_deletion(
    '00000000-0000-0000-0000-000000009942'
  );
  if v_status #>> '{request,status}' <> 'cancelled' then
    raise exception 'owner could not cancel during the approved window';
  end if;
end;
$$;

rollback;

select 'account_deletion_owner_approved_30_day_window PASS' as result;

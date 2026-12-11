-- The cancellation duration remains undecided. This disposable fixture verifies
-- that requests remain reversible without a deadline and the scheduler stays gated.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, email_confirmed_at,
  last_sign_in_at, confirmation_token, recovery_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009931',
  'deletion-duration-open@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  null, null, null
);

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009931', true
);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009931","role":"authenticated"}',
  true
);
do $$
begin
  if exists (
    select 1 from public.profiles where owner_user_id = auth.uid()
  ) or exists (
    select 1 from public.creator_accounts where user_id = auth.uid()
  ) or exists (
    select 1 from public.brand_memberships where user_id = auth.uid()
  ) then
    raise exception 'the deletion fixture must have no profile or workspace role';
  end if;
  if not exists (
    select 1 from cosign_private.account_lifecycle_policy_gates gate
    where gate.gate_key = 'deletion_cancellation_duration'
      and gate.disposition = 'pending'
      and gate.approved_at is null
      and gate.reviewer_reference like 'Owner has not selected a duration%'
  ) then
    raise exception 'the unresolved cancellation period is not recorded as pending';
  end if;
end;
$$;
set local role authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009931';
  v_request constant uuid := '00000000-0000-0000-0000-000000009932';
  v_now bigint := pg_catalog.floor(
    pg_catalog.date_part('epoch', pg_catalog.clock_timestamp())
  )::bigint;
  v_status jsonb;
  v_deadline timestamptz;
begin
  v_status := public.get_my_account_deletion_status();
  if v_status -> 'request' is distinct from 'null'::jsonb
      or v_status #>> '{preflight,eligible}' is distinct from 'true' then
    raise exception 'the role-free account could not read a clear initial deletion status';
  end if;

  v_status := public.request_my_account_deletion(v_request);
  if v_status #>> '{request,request_id}' is distinct from v_request::text
      or v_status #>> '{request,status}' is distinct from 'requested' then
    raise exception 'the role-free account did not receive its exact request';
  end if;
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now
    ))
  )::text, true);

  v_status := public.confirm_my_account_deletion(
    v_request, 'DELETE MY COSIGN ACCOUNT'
  );
  v_deadline := (v_status #>> '{request,cancellation_deadline_at}')::timestamptz;
  if v_status #>> '{request,request_id}' is distinct from v_request::text
      or v_status #>> '{request,status}' is distinct from 'confirmed_pending_review'
      or v_deadline is not null
      or v_status ->> 'deletion_execution_enabled' <> 'false'
      or v_status ->> 'policy_approved' <> 'false' then
    raise exception 'confirmation did not remain deadline-free and disabled';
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
    raise exception 'deletion execution switches must remain off';
  end if;
end;
$$;
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if public.schedule_ready_account_deletions() <> 0 then
    raise exception 'scheduler advanced a request while remaining policy gates are pending';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009931', true
);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009931","role":"authenticated"}',
  true
);
set local role authenticated;

do $$
declare
  v_status jsonb;
begin
  v_status := public.cancel_my_account_deletion(
    '00000000-0000-0000-0000-000000009932'
  );
  if v_status #>> '{request,request_id}' is distinct from '00000000-0000-0000-0000-000000009932'
      or v_status #>> '{request,status}' is distinct from 'cancelled' then
    raise exception 'pending deletion request was not cancellable';
  end if;
end;
$$;

rollback;

select 'account_deletion_duration_pending PASS' as result;

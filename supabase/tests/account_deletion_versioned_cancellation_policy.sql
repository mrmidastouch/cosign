-- Rollback-only acceptance for consent to an approved, versioned cancellation
-- window. Every duration and worker setting below is synthetic and rolled back.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, email_confirmed_at,
  last_sign_in_at, confirmation_token, recovery_token, email_change_token_new
) values
  ('00000000-0000-0000-0000-000000009951', 'deletion-policy-a@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009952', 'deletion-policy-b@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009953', 'deletion-policy-legacy@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009954', 'deletion-policy-schedule@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009955', 'deletion-policy-stale@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009956', 'deletion-policy-unversioned@example.test', 'test', now(), now(), now(), now(), null, null, null),
  ('00000000-0000-0000-0000-000000009957', 'deletion-policy-stale-scheduled@example.test', 'test', now(), now(), now(), now(), null, null, null);

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009951', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009951","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_status jsonb;
begin
  v_status := public.get_my_account_deletion_status();
  if v_status ->> 'policy_approved' <> 'false'
      or v_status -> 'confirmation_policy' is distinct from 'null'::jsonb then
    raise exception 'default policy should be off with no consent policy';
  end if;
end;
$$;
reset role;
do $$
begin
  if exists (select 1 from cosign_private.account_lifecycle_policy_control control
    where control.singleton and (control.deletion_execution_enabled
      or control.deletion_worker_ready or control.deletion_erasure_ready
      or control.deletion_cancellation_days is not null
      or control.policy_version <> 'pending-founder-and-privacy-review')) then
    raise exception 'migration unexpectedly enabled deletion policy or execution';
  end if;
end;
$$;

-- Legacy no-duration consent remains review-only while the policy is pending.
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009953', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009953","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_now bigint := floor(extract(epoch from clock_timestamp()))::bigint; v_status jsonb;
begin
  v_status := public.request_my_account_deletion('00000000-0000-0000-0000-000000009963');
  perform pg_catalog.set_config('request.jwt.claims', jsonb_build_object(
    'sub', '00000000-0000-0000-0000-000000009953', 'role', 'authenticated', 'auth_time', v_now,
    'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now)))::text, true);
  v_status := public.confirm_my_account_deletion('00000000-0000-0000-0000-000000009963', 'DELETE MY COSIGN ACCOUNT');
  if v_status #>> '{request,request_id}' <> '00000000-0000-0000-0000-000000009963'
      or v_status #>> '{request,status}' <> 'confirmed_pending_review'
      or v_status #>> '{request,cancellation_deadline_at}' is not null
      or v_status #>> '{request,cancellation_policy_version}' is not null
      or v_status #>> '{request,cancellation_days}' is not null then
    raise exception 'legacy confirmation did not remain unversioned review-only';
  end if;
end;
$$;
reset role;

-- Approve a rollback-only duration while all deletion execution switches stay
-- off. Consent can show its approved window without scheduling work.
update cosign_private.account_lifecycle_policy_gates
  set disposition = 'not_applicable', reviewer_reference = 'rollback-only policy test',
      approved_at = clock_timestamp(), approved_by_user_id = null, updated_at = clock_timestamp();
update cosign_private.account_lifecycle_policy_gates
  set disposition = 'approved', label = 'Rollback-only duration fixture',
      reviewer_reference = 'synthetic test duration, not product policy',
      approved_at = clock_timestamp(), updated_at = clock_timestamp()
  where gate_key = 'deletion_cancellation_duration';
update cosign_private.account_lifecycle_policy_control
  set policy_version = 'rollback.account-deletion.v1', deletion_cancellation_days = 3,
      deletion_execution_enabled = false, deletion_worker_ready = false,
      deletion_erasure_ready = false, updated_at = clock_timestamp()
  where singleton;

select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009951', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009951","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_status jsonb; v_blocked boolean;
begin
  v_status := public.get_my_account_deletion_status();
  if v_status #>> '{confirmation_policy,policy_version}' <> 'rollback.account-deletion.v1'
      or (v_status #>> '{confirmation_policy,cancellation_days}')::integer <> 3
      or v_status ->> 'deletion_execution_enabled' <> 'false' then
    raise exception 'approved consent policy missing while execution is off';
  end if;
  v_status := public.request_my_account_deletion('00000000-0000-0000-0000-000000009961');
  if v_status #>> '{request,request_id}' <> '00000000-0000-0000-0000-000000009961'
      or v_status #>> '{request,status}' <> 'requested' then
    raise exception 'exact owner request was not created';
  end if;

  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
      'DELETE MY COSIGN ACCOUNT', 'wrong.version', 3);
  exception when serialization_failure then
    if sqlerrm <> 'account_deletion_policy_changed' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'wrong policy version was accepted'; end if;

  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
      'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v1', 4);
  exception when serialization_failure then
    if sqlerrm <> 'account_deletion_policy_changed' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'wrong cancellation duration was accepted'; end if;

  v_blocked := false;
  begin
    perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
      'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v1', 3);
  exception when insufficient_privilege then
    if sqlerrm <> 'account_deletion_reauthentication_required' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'confirmation accepted without fresh reauthentication'; end if;
end;
$$;
reset role;

-- A second owner cannot confirm the first owner's exact request.
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009952', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009952","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_blocked boolean := false;
begin
  begin
    perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
      'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v1', 3);
  exception when insufficient_privilege then
    if sqlerrm <> 'deletion_request_unavailable' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'wrong owner confirmed the request'; end if;
end;
$$;
reset role;

-- Exact owner consent snapshots version + days while worker switches stay off.
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009951', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009951","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_now bigint := floor(extract(epoch from clock_timestamp()))::bigint; v_status jsonb;
begin
  perform pg_catalog.set_config('request.jwt.claims', jsonb_build_object(
    'sub', '00000000-0000-0000-0000-000000009951', 'role', 'authenticated', 'auth_time', v_now,
    'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now)))::text, true);
  v_status := public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
    'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v1', 3);
  if v_status #>> '{request,request_id}' <> '00000000-0000-0000-0000-000000009961'
      or v_status #>> '{request,status}' <> 'confirmed_pending_review'
      or v_status #>> '{request,cancellation_policy_version}' <> 'rollback.account-deletion.v1'
      or (v_status #>> '{request,cancellation_days}')::integer <> 3
      or (v_status #>> '{request,cancellation_deadline_at}')::timestamptz is distinct from
        (v_status #>> '{request,confirmed_at}')::timestamptz + interval '3 days'
      or v_status ->> 'deletion_execution_enabled' <> 'false' then
    raise exception 'consent did not record the exact approved policy safely';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if public.schedule_ready_account_deletions() <> 0 then
    raise exception 'approved duration bypassed disabled execution switches';
  end if;
end;
$$;
reset role;

-- A replay succeeds only with the original snapshot after policy changes.
update cosign_private.account_lifecycle_policy_control
  set policy_version = 'rollback.account-deletion.v2', deletion_cancellation_days = 5,
      updated_at = clock_timestamp()
  where singleton;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009951', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009951","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_before jsonb; v_replay jsonb; v_blocked boolean := false;
begin
  v_before := public.get_my_account_deletion_status();
  v_replay := public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
    'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v1', 3);
  if v_replay #>> '{request,cancellation_policy_version}' <> 'rollback.account-deletion.v1'
      or (v_replay #>> '{request,cancellation_days}')::integer <> 3
      or v_replay #>> '{request,cancellation_deadline_at}' is distinct from
        v_before #>> '{request,cancellation_deadline_at}' then
    raise exception 'replay changed exact consent after policy update';
  end if;
  begin
    perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009961',
      'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v2', 5);
  exception when serialization_failure then
    if sqlerrm <> 'account_deletion_policy_changed' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'new policy rewrote old consent'; end if;
  if public.cancel_my_account_deletion('00000000-0000-0000-0000-000000009961') #>> '{request,status}' <> 'cancelled' then
    raise exception 'owner could not cancel during the original cancellation window';
  end if;
end;
$$;
reset role;

-- Create a current-policy consent and make it due using synthetic timestamps.
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009954', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009954","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_now bigint := floor(extract(epoch from clock_timestamp()))::bigint;
begin
  perform public.request_my_account_deletion('00000000-0000-0000-0000-000000009964');
  perform pg_catalog.set_config('request.jwt.claims', jsonb_build_object(
    'sub', '00000000-0000-0000-0000-000000009954', 'role', 'authenticated', 'auth_time', v_now,
    'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now)))::text, true);
  perform public.confirm_my_account_deletion_with_policy('00000000-0000-0000-0000-000000009964',
    'DELETE MY COSIGN ACCOUNT', 'rollback.account-deletion.v2', 5);
end;
$$;
reset role;
update cosign_private.account_deletion_requests
  set confirmed_at = now() - interval '10 days',
      cancellation_deadline_at = now() - interval '5 days'
  where request_id = '00000000-0000-0000-0000-000000009964';

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at,
  cancellation_deadline_at, confirmation_version, cancellation_policy_version, cancellation_days
) values (
  '00000000-0000-0000-0000-000000009965', '00000000-0000-0000-0000-000000009955',
  'confirmed_pending_review', now() - interval '10 days', now() - interval '10 days',
  now() - interval '7 days', 'rollback-test', 'rollback.account-deletion.v1', 3
);
insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at,
  cancellation_deadline_at, scheduled_at, confirmation_version, cancellation_policy_version, cancellation_days
) values (
  '00000000-0000-0000-0000-000000009966', '00000000-0000-0000-0000-000000009957',
  'scheduled', now() - interval '10 days', now() - interval '10 days',
  now() - interval '7 days', now() - interval '6 days', 'rollback-test', 'rollback.account-deletion.v1', 3
);

-- Simulate a pre-migration unversioned scheduled row inside the rollback-only
-- fixture so the claim function is exercised against that legacy shape.
alter table cosign_private.account_deletion_requests drop constraint account_deletion_request_policy_snapshot;
insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at,
  cancellation_deadline_at, scheduled_at, confirmation_version
) values (
  '00000000-0000-0000-0000-000000009967', '00000000-0000-0000-0000-000000009956',
  'scheduled', now() - interval '10 days', now() - interval '10 days',
  now() - interval '8 days', now() - interval '7 days', 'legacy-unversioned-test'
);

-- Only the worker/scheduler switches are toggled here; all changes roll back.
update cosign_private.account_lifecycle_policy_control
  set deletion_execution_enabled = true, deletion_worker_ready = true,
      deletion_erasure_ready = true, updated_at = clock_timestamp()
  where singleton;
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare v_claim jsonb;
begin
  v_claim := public.claim_account_deletion_erasure_work();
  if v_claim is not null then raise exception 'worker claimed stale or unversioned schedule'; end if;
end;
$$;
do $$
begin
  if public.schedule_ready_account_deletions() <> 1 then
    raise exception 'scheduler did not advance exactly the due current-policy request';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (select 1 from cosign_private.account_deletion_requests
    where request_id = '00000000-0000-0000-0000-000000009964'
      and status = 'scheduled' and cancellation_policy_version = 'rollback.account-deletion.v2'
      and cancellation_days = 5) then
    raise exception 'exact due approved consent was not scheduled';
  end if;
  if not exists (select 1 from cosign_private.account_deletion_requests
    where request_id = '00000000-0000-0000-0000-000000009965'
      and status = 'confirmed_pending_review') then
    raise exception 'stale-policy consent advanced to scheduled';
  end if;
  if not exists (select 1 from cosign_private.account_deletion_requests
    where request_id = '00000000-0000-0000-0000-000000009963'
      and status = 'confirmed_pending_review' and cancellation_deadline_at is null) then
    raise exception 'legacy review-only request advanced to scheduled';
  end if;
end;
$$;

-- Positive lease provenance is checked under a savepoint. The claim updates
-- only the exact current-policy row to processing; rolling back the savepoint
-- removes its lease before any later test step. No erasure function is called.
savepoint exact_current_policy_lease;
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare v_claim jsonb;
begin
  v_claim := public.claim_account_deletion_erasure_work();
  if v_claim ->> 'request_id' <> '00000000-0000-0000-0000-000000009964'
      or v_claim ->> 'owner_user_id' <> '00000000-0000-0000-0000-000000009954'
      or v_claim ->> 'phase' <> 'storage'
      or nullif(v_claim ->> 'lease_token', '') is null then
    raise exception 'worker lease did not identify only the expected current-policy request';
  end if;
end;
$$;
reset role;
rollback to savepoint exact_current_policy_lease;
release savepoint exact_current_policy_lease;

-- After revocation and after the old deadline, owner cancellation remains open.
update cosign_private.account_lifecycle_policy_gates
  set disposition = 'pending', approved_at = null,
      reviewer_reference = 'rollback-only revoked policy', updated_at = clock_timestamp()
  where gate_key = 'deletion_cancellation_duration';
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000009954', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000009954","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_status jsonb;
begin
  v_status := public.cancel_my_account_deletion('00000000-0000-0000-0000-000000009964');
  if v_status #>> '{request,status}' <> 'cancelled' then
    raise exception 'owner could not cancel scheduled request after policy revocation';
  end if;
end;
$$;
reset role;

rollback;
select 'account_deletion_versioned_cancellation_policy PASS' as result;

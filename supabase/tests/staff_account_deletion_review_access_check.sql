-- Staff capability check and deletion-review RPC authorization remain live
-- to the current AAL2 session and never perform reads/actions after revocation.
-- All fixture state and audit writes are rolled back at the end.
begin;

insert into auth.users (id, email) values
  ('7f960000-0000-4000-8000-000000000001', 'deletion-review-owner@example.test'),
  ('7f960000-0000-4000-8000-000000000002', 'deletion-review-staff@example.test'),
  ('7f960000-0000-4000-8000-000000000003', 'deletion-review-no-capability@example.test');

insert into cosign_private.staff_accounts (user_id) values
  ('7f960000-0000-4000-8000-000000000002'),
  ('7f960000-0000-4000-8000-000000000003');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('7f960000-0000-4000-8000-000000000002', 'account_deletion:review');

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at,
  confirmation_version
) values (
  '7f960000-0000-4000-8000-000000000004',
  '7f960000-0000-4000-8000-000000000001',
  'confirmed_pending_review', pg_catalog.now() - interval '1 hour',
  pg_catalog.now() - interval '30 minutes', '2026-10-22.v1'
);

do $$
begin
  if has_function_privilege('anon', 'public.can_review_account_deletion_requests()', 'execute') then
    raise exception 'anon can execute account-deletion staff capability checks';
  end if;
  if not has_function_privilege('authenticated', 'public.can_review_account_deletion_requests()', 'execute') then
    raise exception 'authenticated cannot execute account-deletion staff capability checks';
  end if;
  if has_function_privilege('anon', 'public.list_account_deletion_review_queue_with_acknowledgement(timestamptz,uuid,integer)', 'execute')
      or has_function_privilege('anon', 'public.acknowledge_account_deletion_request_review(uuid)', 'execute') then
    raise exception 'anon can execute deletion-review queue or acknowledgement RPCs';
  end if;
end;
$$;

set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '7f960000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal1', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"7f960000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);

do $$
declare
  v_staff constant uuid := '7f960000-0000-4000-8000-000000000002';
  v_no_capability_staff constant uuid := '7f960000-0000-4000-8000-000000000003';
  v_request constant uuid := '7f960000-0000-4000-8000-000000000004';
  v_queue record;
  v_acknowledgement record;
  v_retry record;
  v_audit_count bigint;
  v_queue_audit_count bigint;
  v_view_audit_count bigint;
  v_ack_audit_count bigint;
begin
  if public.can_review_account_deletion_requests() then
    raise exception 'AAL1 Staff passed account-deletion review capability check';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
  perform pg_catalog.set_config('request.jwt.claims',
    '{"sub":"7f960000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
  perform pg_catalog.set_config('request.jwt.claim.sub', v_no_capability_staff::text, true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_no_capability_staff, 'role', 'authenticated', 'aal', 'aal2'
  )::text, true);
  if public.can_review_account_deletion_requests() then
    raise exception 'AAL2 Staff without account_deletion:review passed capability check';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_staff::text, true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_staff, 'role', 'authenticated', 'aal', 'aal2'
  )::text, true);
  if not public.can_review_account_deletion_requests() then
    raise exception 'authorized AAL2 Staff failed account-deletion review capability check';
  end if;

  reset role;
  select count(*) into v_audit_count
    from public.audit_events
    where actor_user_id in (v_staff, v_no_capability_staff) and action in (
      'account_deletion_review_queue_read',
      'account_deletion_request_viewed',
      'account_deletion_request_review_acknowledged',
      'account_deletion_request_review_acknowledgement_retried'
    );
  if v_audit_count <> 0 then
    raise exception 'capability polling created deletion-review audit rows';
  end if;
  set local role authenticated;

  select * into v_queue
    from public.list_account_deletion_review_queue_with_acknowledgement(null, null, 26)
    where request_id = v_request;
  if not found or v_queue.status <> 'confirmed_pending_review'
      or v_queue.request_id <> v_request or v_queue.reviewed_at is not null then
    raise exception 'authorized Staff queue read did not return the unreviewed fixture request';
  end if;

  select * into v_acknowledgement
    from public.acknowledge_account_deletion_request_review(v_request);
  if not found or v_acknowledgement.request_id <> v_request
      or v_acknowledgement.already_acknowledged is true then
    raise exception 'authorized Staff could not acknowledge the exact confirmed request';
  end if;
  select * into v_retry
    from public.acknowledge_account_deletion_request_review(v_request);
  if not found or v_retry.request_id <> v_request
      or v_retry.already_acknowledged is distinct from true
      or v_retry.acknowledged_at is distinct from v_acknowledgement.acknowledged_at then
    raise exception 'a repeat acknowledgement did not return the original receipt';
  end if;

  reset role;
  select count(*) filter (where action = 'account_deletion_review_queue_read'),
         count(*) filter (where action = 'account_deletion_request_viewed'),
         count(*) filter (where action = 'account_deletion_request_review_acknowledged')
    into v_queue_audit_count, v_view_audit_count, v_ack_audit_count
    from public.audit_events;
  if v_queue_audit_count <> 1 or v_view_audit_count <> 1 or v_ack_audit_count <> 1 then
    raise exception 'authorized queue and acknowledgement audit evidence differs from the single fixture operation';
  end if;
  if (select count(*) from public.audit_events
      where action = 'account_deletion_request_review_acknowledgement_retried'
        and actor_user_id = v_staff and subject_id = v_request) <> 1 then
    raise exception 'the repeat acknowledgement failed to record its audit event';
  end if;
end;
$$;

reset role;
delete from cosign_private.staff_capabilities
  where user_id = '7f960000-0000-4000-8000-000000000002'
    and capability = 'account_deletion:review';

set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '7f960000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"7f960000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);

do $$
declare
  v_request constant uuid := '7f960000-0000-4000-8000-000000000004';
  v_denied boolean;
  v_queue_audit_count bigint;
  v_view_audit_count bigint;
  v_ack_audit_count bigint;
  v_acknowledgement_count bigint;
begin
  if public.can_review_account_deletion_requests() then
    raise exception 'same AAL2 session retained capability after capability revocation';
  end if;

  v_denied := false;
  begin
    perform * from public.list_account_deletion_review_queue_with_acknowledgement(null, null, 26);
  exception when sqlstate '42501' then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'queue read did not reject the same session after capability revocation';
  end if;

  v_denied := false;
  begin
    perform * from public.acknowledge_account_deletion_request_review(v_request);
  exception when sqlstate '42501' then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'acknowledgement did not reject the same session after capability revocation';
  end if;

  reset role;
  select count(*) filter (where action = 'account_deletion_review_queue_read'),
         count(*) filter (where action = 'account_deletion_request_viewed'),
         count(*) filter (where action = 'account_deletion_request_review_acknowledged')
    into v_queue_audit_count, v_view_audit_count, v_ack_audit_count
    from public.audit_events;
  select count(*) into v_acknowledgement_count
    from cosign_private.account_deletion_review_acknowledgements
    where request_id = v_request;
  if v_queue_audit_count <> 1 or v_view_audit_count <> 1 or v_ack_audit_count <> 1
      or v_acknowledgement_count <> 1 then
    raise exception 'capability-revoked queue or acknowledgement attempt changed audit or acknowledgement state';
  end if;
end;
$$;

reset role;
insert into cosign_private.staff_capabilities (user_id, capability)
values ('7f960000-0000-4000-8000-000000000002', 'account_deletion:review');
update cosign_private.staff_accounts
  set revoked_at = pg_catalog.now(), revoked_by = '7f960000-0000-4000-8000-000000000002'
  where user_id = '7f960000-0000-4000-8000-000000000002';

set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '7f960000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"7f960000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);

do $$
declare
  v_request constant uuid := '7f960000-0000-4000-8000-000000000004';
  v_denied boolean;
  v_queue_audit_count bigint;
  v_view_audit_count bigint;
  v_ack_audit_count bigint;
  v_acknowledgement_count bigint;
begin
  if public.can_review_account_deletion_requests() then
    raise exception 'same AAL2 session retained capability after Staff account revocation';
  end if;

  v_denied := false;
  begin
    perform * from public.list_account_deletion_review_queue_with_acknowledgement(null, null, 26);
  exception when sqlstate '42501' then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'queue read did not reject the same session after Staff account revocation';
  end if;

  v_denied := false;
  begin
    perform * from public.acknowledge_account_deletion_request_review(v_request);
  exception when sqlstate '42501' then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'acknowledgement did not reject the same session after Staff account revocation';
  end if;

  reset role;
  select count(*) filter (where action = 'account_deletion_review_queue_read'),
         count(*) filter (where action = 'account_deletion_request_viewed'),
         count(*) filter (where action = 'account_deletion_request_review_acknowledged')
    into v_queue_audit_count, v_view_audit_count, v_ack_audit_count
    from public.audit_events;
  select count(*) into v_acknowledgement_count
    from cosign_private.account_deletion_review_acknowledgements
    where request_id = v_request;
  if v_queue_audit_count <> 1 or v_view_audit_count <> 1 or v_ack_audit_count <> 1
      or v_acknowledgement_count <> 1 then
    raise exception 'revoked Staff queue or acknowledgement attempt changed audit or acknowledgement state';
  end if;
end;
$$;

reset role;
do $$
declare
  v_request constant uuid := '7f960000-0000-4000-8000-000000000004';
  v_status text;
  v_scheduled_at timestamptz;
  v_deadline timestamptz;
  v_started_at timestamptz;
  v_ack_count bigint;
begin
  select request.status, request.scheduled_at, request.cancellation_deadline_at,
         request.deletion_started_at
    into v_status, v_scheduled_at, v_deadline, v_started_at
    from cosign_private.account_deletion_requests request
    where request.request_id = v_request;
  if v_status <> 'confirmed_pending_review' or v_scheduled_at is not null
      or v_deadline is not null or v_started_at is not null then
    raise exception 'Staff review changed deletion request state or scheduled execution';
  end if;
  select count(*) into v_ack_count
    from cosign_private.account_deletion_review_acknowledgements acknowledgement
    where acknowledgement.request_id = v_request;
  if v_ack_count <> 1 then
    raise exception 'authorized review acknowledgement did not remain the only review state change';
  end if;
end;
$$;

rollback;
select 'staff_account_deletion_review_access_check PASS' as result;

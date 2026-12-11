-- Receipt-only acceptance. A synthetic UUID absent from Auth models a
-- finished Auth phase. The fixture never runs the Auth deletion itself.
begin;
set local timezone = 'UTC';

insert into auth.users (id, email)
values ('37f70000-0000-4000-8000-000000000001', 'erasure-receipt-present@example.test');

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at, scheduled_at,
  cancellation_deadline_at, cancellation_policy_version, cancellation_days,
  deletion_started_at, worker_lease_until, erasure_phase, worker_lease_token,
  storage_cleanup_completed_at, relational_redaction_completed_at,
  erasure_subject_user_id, last_error_code
)
select fixture.request_id, null, 'processing', now() - interval '40 days',
  now() - interval '40 days', now() - interval '9 days', now() - interval '10 days',
  'local-auth-erasure-fixture', 30, now() - interval '1 hour', now() + fixture.lease_window,
  'auth', fixture.lease_token, now() - interval '10 minutes', now() - interval '5 minutes',
  fixture.subject_id, 'auth_deletion_pending'
from (values
  ('37f71000-0000-4000-8000-000000000001'::uuid, '37f72000-0000-4000-8000-000000000001'::uuid,
    '37f70000-0000-4000-8000-000000000001'::uuid, interval '10 minutes'),
  ('37f71000-0000-4000-8000-000000000002', '37f72000-0000-4000-8000-000000000002',
    '37f70000-0000-4000-8000-000000000002', interval '10 minutes'),
  ('37f71000-0000-4000-8000-000000000003', '37f72000-0000-4000-8000-000000000003',
    '37f70000-0000-4000-8000-000000000003', interval '-1 minute'),
  ('37f71000-0000-4000-8000-000000000004', '37f72000-0000-4000-8000-000000000004',
    null, interval '10 minutes')
) fixture(request_id, lease_token, subject_id, lease_window);

create temporary table deletion_auth_receipt_before on commit drop as
select request.* from cosign_private.account_deletion_requests request
where request.request_id in (
  '37f71000-0000-4000-8000-000000000001', '37f71000-0000-4000-8000-000000000002',
  '37f71000-0000-4000-8000-000000000003', '37f71000-0000-4000-8000-000000000004'
);

do $$
begin
  if not has_function_privilege('service_role', 'public.complete_account_deletion_erasure(uuid,uuid)', 'execute')
      or has_function_privilege('authenticated', 'public.complete_account_deletion_erasure(uuid,uuid)', 'execute')
      or has_function_privilege('anon', 'public.complete_account_deletion_erasure(uuid,uuid)', 'execute') then
    raise exception 'Auth erasure completion RPC grants changed';
  end if;
end;
$$;

-- Check the request claim in addition to the SQL execute grant.
select set_config('request.jwt.claim.role', '', true);
set local role service_role;
do $$
declare
  v_present constant uuid := '37f71000-0000-4000-8000-000000000001';
  v_present_lease constant uuid := '37f72000-0000-4000-8000-000000000001';
  v_absent constant uuid := '37f71000-0000-4000-8000-000000000002';
  v_absent_lease constant uuid := '37f72000-0000-4000-8000-000000000002';
  v_claims text;
  v_rejected record;
begin
  foreach v_claims in array array['', '{"role":"authenticated"}'] loop
    perform set_config('request.jwt.claims', v_claims, true);
    begin
      perform public.complete_account_deletion_erasure(v_absent, v_absent_lease);
      raise exception 'missing or ordinary request claim completed Auth erasure';
    exception when insufficient_privilege then
      if sqlerrm <> 'account_deletion_worker_required' then raise; end if;
    end;
  end loop;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  if public.claim_account_deletion_erasure_work() is not null then
    raise exception 'account deletion workers claimed work while execution is off';
  end if;

  for v_rejected in select * from (values
    (v_present, v_absent_lease),
    ('37f71000-0000-4000-8000-000000000003'::uuid, '37f72000-0000-4000-8000-000000000003'::uuid),
    ('37f71000-0000-4000-8000-000000000004', '37f72000-0000-4000-8000-000000000004')
  ) candidate(request_id, lease_token) loop
    begin
      perform public.complete_account_deletion_erasure(v_rejected.request_id, v_rejected.lease_token);
      raise exception 'wrong/expired lease or missing subject passed Auth erasure completion';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'account_deletion_worker_lease_lost' then raise; end if;
    end;
  end loop;

  if public.complete_account_deletion_erasure(v_present, v_present_lease) is distinct from false then
    raise exception 'completion accepted a still-present exact Auth user';
  end if;
  if public.complete_account_deletion_erasure(v_absent, v_absent_lease) is distinct from true then
    raise exception 'exact absent Auth user could not finalize';
  end if;
end;
$$;
reset role;

create temporary table deletion_auth_receipt_before_replay on commit drop as
select request.* from cosign_private.account_deletion_requests request
where request.request_id = '37f71000-0000-4000-8000-000000000002';

set local role service_role;
do $$
begin
  if public.complete_account_deletion_erasure(
      '37f71000-0000-4000-8000-000000000002', '37f72000-0000-4000-8000-000000000002'
    ) is distinct from true then
    raise exception 'exact completed Auth receipt could not replay';
  end if;
end;
$$;
reset role;

do $$
declare
  v_completed constant uuid := '37f71000-0000-4000-8000-000000000002';
  v_mutable_columns text[] := array['status', 'erasure_phase', 'erasure_subject_user_id',
    'completed_at', 'worker_lease_until', 'worker_lease_token', 'last_error_code'];
begin
  if exists (
    select 1 from pg_temp.deletion_auth_receipt_before baseline
    left join cosign_private.account_deletion_requests current_request using (request_id)
    where baseline.request_id <> v_completed
      and pg_catalog.to_jsonb(current_request) is distinct from pg_catalog.to_jsonb(baseline)
  ) then
    raise exception 'blocked Auth completion changed the request, receipt, or lease';
  end if;
  if not exists (
    select 1 from cosign_private.account_deletion_requests request
    join pg_temp.deletion_auth_receipt_before baseline using (request_id)
    where request.request_id = v_completed and request.status = 'completed'
      and request.erasure_phase = 'complete' and request.erasure_subject_user_id is null
      and request.completed_at >= baseline.relational_redaction_completed_at
      and request.worker_lease_until is null and request.worker_lease_token is null
      and request.last_error_code is null
      and pg_catalog.to_jsonb(request) - v_mutable_columns = pg_catalog.to_jsonb(baseline) - v_mutable_columns
      and pg_catalog.to_jsonb(request) = (
        select pg_catalog.to_jsonb(before_replay) from pg_temp.deletion_auth_receipt_before_replay before_replay
      )
  ) then
    raise exception 'successful Auth completion did not retain the expected receipt';
  end if;
  if (select count(*) from public.audit_events audit
      join pg_temp.deletion_auth_receipt_before request using (request_id)) <> 1
      or not exists (select 1 from public.audit_events audit
        where audit.request_id = v_completed and audit.subject_id = v_completed
          and audit.action = 'account_deletion_completed' and audit.actor_user_id is null
          and audit.details = '{"status":"completed"}'::jsonb) then
    raise exception 'blocked calls or a replay added audit, or exact completion audit is missing';
  end if;
  if not exists (select 1 from auth.users where id = '37f70000-0000-4000-8000-000000000001')
      or exists (select 1 from auth.users where id = '37f70000-0000-4000-8000-000000000002') then
    raise exception 'receipt completion changed either synthetic Auth identity';
  end if;
  if not exists (select 1 from cosign_private.account_lifecycle_policy_control control
      where control.singleton and not control.deletion_execution_enabled
        and not control.deletion_worker_ready and not control.deletion_erasure_ready) then
    raise exception 'completion changed the execution policy';
  end if;
end;
$$;

select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '37f70000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_status jsonb := public.get_my_account_deletion_status();
begin
  if v_status->'deletion_execution_enabled' is distinct from 'false'::jsonb
      or v_status->'policy_approved' is distinct from 'false'::jsonb
      or v_status->'confirmation_policy' is distinct from 'null'::jsonb then
    raise exception 'account-deletion client readback advertised an enabled policy';
  end if;
end;
$$;
reset role;

rollback;
select 'account_deletion_auth_completion PASS' as result;

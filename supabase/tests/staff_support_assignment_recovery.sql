-- Run after the checked Support assignment RPCs on a disposable database.
begin;

do $$
declare
  v_function regprocedure;
begin
  foreach v_function in array array[
    'public.get_support_ticket_assignment_state(uuid)'::regprocedure,
    'public.assign_support_ticket_if_current(uuid,uuid,uuid,uuid)'::regprocedure
  ] loop
    if has_function_privilege('anon', v_function, 'execute')
        or has_function_privilege('service_role', v_function, 'execute')
        or not has_function_privilege('authenticated', v_function, 'execute') then
      raise exception 'Unexpected assignment RPC grants: %', v_function;
    end if;
  end loop;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('8f200000-0000-0000-0000-000000000001', 'assignment-manager-a@example.test', now()),
  ('8f200000-0000-0000-0000-000000000002', 'assignment-manager-b@example.test', now()),
  ('8f200000-0000-0000-0000-000000000003', 'assignment-reviewer-a@example.test', now()),
  ('8f200000-0000-0000-0000-000000000004', 'assignment-reviewer-b@example.test', now()),
  ('8f200000-0000-0000-0000-000000000005', 'assignment-requester@example.test', now());

insert into cosign_private.staff_accounts (user_id)
select id from auth.users
where id in (
  '8f200000-0000-0000-0000-000000000001', '8f200000-0000-0000-0000-000000000002',
  '8f200000-0000-0000-0000-000000000003', '8f200000-0000-0000-0000-000000000004'
);
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('8f200000-0000-0000-0000-000000000001', 'staff_access:manage'),
  ('8f200000-0000-0000-0000-000000000002', 'staff_access:manage'),
  ('8f200000-0000-0000-0000-000000000003', 'support_tickets:review'),
  ('8f200000-0000-0000-0000-000000000004', 'support_tickets:review');

insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject
) values
  ('8f200000-0000-0000-0000-000000000101', '8f200000-0000-0000-0000-000000000005',
    '8f200000-0000-0000-0000-000000000201', 'technical', '1.0.0', 'Recover a reassigned case'),
  ('8f200000-0000-0000-0000-000000000102', '8f200000-0000-0000-0000-000000000005',
    '8f200000-0000-0000-0000-000000000202', 'technical', '1.0.0', 'Recover an unassigned case');

set local role authenticated;
do $$
declare
  v_first_case constant uuid := '8f200000-0000-0000-0000-000000000101';
  v_second_case constant uuid := '8f200000-0000-0000-0000-000000000102';
  v_manager_a constant uuid := '8f200000-0000-0000-0000-000000000001';
  v_manager_b constant uuid := '8f200000-0000-0000-0000-000000000002';
  v_reviewer_a constant uuid := '8f200000-0000-0000-0000-000000000003';
  v_reviewer_b constant uuid := '8f200000-0000-0000-0000-000000000004';
  v_baseline record;
  v_result record;
  v_assigned_revision uuid;
begin
  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
  perform pg_catalog.set_config('request.jwt.claim.sub', v_manager_b::text, true);
  perform * from public.assign_support_ticket(
    v_first_case, v_reviewer_a, '8f200000-0000-0000-0000-000000000301'
  );

  perform pg_catalog.set_config('request.jwt.claim.sub', v_manager_a::text, true);
  select * into strict v_baseline from public.get_support_ticket_assignment_state(v_first_case);
  if v_baseline.ticket_id is distinct from v_first_case or v_baseline.revision is null
      or v_baseline.assignee_user_id is distinct from v_reviewer_a then
    raise exception 'Checked read missed the active legacy assignment';
  end if;
  perform pg_catalog.set_config('cosign.test.assignment_initial_revision', v_baseline.revision::text, true);

  select * into strict v_result from public.assign_support_ticket_if_current(
    v_first_case, v_reviewer_b, v_baseline.revision, '8f200000-0000-0000-0000-000000000302'
  );
  if v_result.outcome is distinct from 'applied' or v_result.ticket_id is distinct from v_first_case
      or v_result.assignee_user_id is distinct from v_reviewer_b
      or v_result.revision is null or v_result.revision = v_baseline.revision then
    raise exception 'Checked save did not apply the exact change with a new revision';
  end if;
  v_assigned_revision := v_result.revision;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_manager_b::text, true);
  perform * from public.assign_support_ticket(
    v_first_case, v_reviewer_a, '8f200000-0000-0000-0000-000000000303'
  );
  select * into strict v_result from public.get_support_ticket_assignment_state(v_first_case);
  if v_result.ticket_id is distinct from v_first_case or v_result.assignee_user_id is distinct from v_reviewer_a
      or v_result.revision is null or v_result.revision in (v_baseline.revision, v_assigned_revision) then
    raise exception 'Reassigning to the original reviewer reused an old revision';
  end if;
  perform pg_catalog.set_config('cosign.test.assignment_current_revision', v_result.revision::text, true);

  select * into strict v_baseline from public.get_support_ticket_assignment_state(v_second_case);
  if v_baseline.ticket_id is distinct from v_second_case or v_baseline.assignee_user_id is not null
      or v_baseline.revision is not null then
    raise exception 'Untouched ticket did not have an unassigned initial state';
  end if;
  select * into strict v_result from public.assign_support_ticket_if_current(
    v_second_case, v_reviewer_b, null, '8f200000-0000-0000-0000-000000000304'
  );
  if v_result.outcome is distinct from 'applied' or v_result.ticket_id is distinct from v_second_case
      or v_result.assignee_user_id is distinct from v_reviewer_b or v_result.revision is null then
    raise exception 'Checked save rejected the initial null revision';
  end if;
  v_assigned_revision := v_result.revision;
  select * into strict v_result from public.assign_support_ticket_if_current(
    v_second_case, null, v_assigned_revision, '8f200000-0000-0000-0000-000000000305'
  );
  if v_result.outcome is distinct from 'applied' or v_result.ticket_id is distinct from v_second_case
      or v_result.assignee_user_id is not null or v_result.revision is null
      or v_result.revision = v_assigned_revision then
    raise exception 'Explicit null failed to unassign or advance the revision';
  end if;
  perform pg_catalog.set_config('cosign.test.assignment_unassigned_revision', v_result.revision::text, true);
end;
$$;
reset role;

select pg_catalog.set_config('cosign.test.assignment_audit_before', (
  select count(*)::text from public.audit_events
  where subject_id in ('8f200000-0000-0000-0000-000000000101', '8f200000-0000-0000-0000-000000000102')
), true);

set local role authenticated;
do $$
declare
  v_first_case constant uuid := '8f200000-0000-0000-0000-000000000101';
  v_second_case constant uuid := '8f200000-0000-0000-0000-000000000102';
  v_manager_a constant uuid := '8f200000-0000-0000-0000-000000000001';
  v_reviewer_a constant uuid := '8f200000-0000-0000-0000-000000000003';
  v_reviewer_b constant uuid := '8f200000-0000-0000-0000-000000000004';
  v_requester constant uuid := '8f200000-0000-0000-0000-000000000005';
  v_initial constant uuid := current_setting('cosign.test.assignment_initial_revision')::uuid;
  v_current constant uuid := current_setting('cosign.test.assignment_current_revision')::uuid;
  v_unassigned constant uuid := current_setting('cosign.test.assignment_unassigned_revision')::uuid;
  v_committed_request constant uuid := '8f200000-0000-0000-0000-000000000302';
  v_result record;
  v_denied_actor uuid;
begin
  perform pg_catalog.set_config('request.jwt.claim.sub', v_manager_a::text, true);

  select * into strict v_result from public.assign_support_ticket_if_current(
    v_first_case, v_reviewer_b, v_initial, v_committed_request
  );
  if v_result.outcome is distinct from 'replayed' or v_result.ticket_id is distinct from v_first_case
      or v_result.assignee_user_id is distinct from v_reviewer_a or v_result.revision is distinct from v_current then
    raise exception 'Exact replay failed to report the authoritative post-reassignment state';
  end if;

  for attempt in 1..2 loop
    select * into strict v_result from public.assign_support_ticket_if_current(
      v_first_case, null, v_initial, '8f200000-0000-0000-0000-000000000401'
    );
    if v_result.outcome is distinct from 'changed' or v_result.ticket_id is distinct from v_first_case
        or v_result.assignee_user_id is distinct from v_reviewer_a or v_result.revision is distinct from v_current then
      raise exception 'The original revision unassigned a case after its assignee changed and changed back';
    end if;
  end loop;
  select * into strict v_result from public.assign_support_ticket_if_current(
    v_second_case, v_reviewer_a, null, '8f200000-0000-0000-0000-000000000402'
  );
  if v_result.outcome is distinct from 'changed' or v_result.ticket_id is distinct from v_second_case
      or v_result.assignee_user_id is not null or v_result.revision is distinct from v_unassigned then
    raise exception 'An untouched null revision matched a case that was assigned and unassigned';
  end if;

  begin
    perform * from public.assign_support_ticket_if_current(v_first_case, null, v_initial, v_committed_request);
    raise exception 'A committed request ID accepted a different assignee';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform * from public.assign_support_ticket_if_current(v_first_case, v_reviewer_b, v_current, v_committed_request);
    raise exception 'A committed request ID accepted a different revision';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform * from public.assign_support_ticket_if_current(v_second_case, v_reviewer_b, v_initial, v_committed_request);
    raise exception 'A committed request ID accepted a different case';
  exception when invalid_parameter_value then null;
  end;

  foreach v_denied_actor in array array[v_manager_a, v_reviewer_a, v_requester] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_denied_actor::text, true);
    perform pg_catalog.set_config('request.jwt.claim.aal', case when v_denied_actor = v_manager_a then 'aal1' else 'aal2' end, true);
    begin
      perform * from public.get_support_ticket_assignment_state(v_first_case);
      raise exception 'Assignment read allowed without AAL2 staff management for %', v_denied_actor;
    exception when insufficient_privilege then null;
    end;
    begin
      perform * from public.assign_support_ticket_if_current(v_first_case, v_reviewer_b, v_initial, v_committed_request);
      raise exception 'Assignment retry allowed without AAL2 staff management for %', v_denied_actor;
    exception when insufficient_privilege then null;
    end;
  end loop;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where subject_id in ('8f200000-0000-0000-0000-000000000101', '8f200000-0000-0000-0000-000000000102'))
      <> current_setting('cosign.test.assignment_audit_before')::bigint then
    raise exception 'Replays, changed baselines, or denied calls wrote assignment audits';
  end if;
  if (select count(*) from public.audit_events
      where subject_id = '8f200000-0000-0000-0000-000000000101'
        and request_id = '8f200000-0000-0000-0000-000000000302') <> 1 then
    raise exception 'The successful checked assignment did not have exactly one request audit';
  end if;
end;
$$;

-- Revoking a Staff account also clears its assignment through a separate writer.
set local role authenticated;
do $$
declare
  v_ticket constant uuid := '8f200000-0000-0000-0000-000000000101';
  v_prior_revision constant uuid := current_setting('cosign.test.assignment_current_revision')::uuid;
  v_result record;
begin
  perform pg_catalog.set_config('request.jwt.claim.sub', '8f200000-0000-0000-0000-000000000002', true);
  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
  perform * from public.set_cosign_staff_access(
    '8f200000-0000-0000-0000-000000000003', false, array[]::text[],
    '8f200000-0000-0000-0000-000000000501'
  );
  select * into strict v_result from public.assign_support_ticket_if_current(
    v_ticket, '8f200000-0000-0000-0000-000000000004', v_prior_revision,
    '8f200000-0000-0000-0000-000000000502'
  );
  if v_result.outcome is distinct from 'changed' or v_result.ticket_id is distinct from v_ticket
      or v_result.assignee_user_id is not null or v_result.revision is null
      or v_result.revision = v_prior_revision then
    raise exception 'Staff access revocation did not invalidate an open assignment snapshot';
  end if;
end;
$$;
reset role;

rollback;
select 'PASS staff Support assignment exact retries, stale baselines, and AAL2 management' as result;

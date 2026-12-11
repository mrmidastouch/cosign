-- Run only after 20261103000400_scoped_staff_support_access.sql in the
-- disposable local PostgreSQL migration harness.
insert into auth.users (id, email, email_confirmed_at) values
  ('8f000000-0000-0000-0000-000000000001', 'manager@example.test', now()),
  ('8f000000-0000-0000-0000-000000000002', 'assigned@example.test', now()),
  ('8f000000-0000-0000-0000-000000000003', 'unassigned@example.test', now()),
  ('8f000000-0000-0000-0000-000000000004', 'requester@example.test', now()),
  ('8f000000-0000-0000-0000-000000000005', 'unconfirmed@example.test', null);

insert into cosign_private.staff_accounts (user_id) values
  ('8f000000-0000-0000-0000-000000000001'),
  ('8f000000-0000-0000-0000-000000000002'),
  ('8f000000-0000-0000-0000-000000000003');
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('8f000000-0000-0000-0000-000000000001', 'staff_access:manage'),
  ('8f000000-0000-0000-0000-000000000002', 'support_tickets:review'),
  ('8f000000-0000-0000-0000-000000000003', 'support_tickets:review');

insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject
) values
  ('8f000000-0000-0000-0000-000000000101', '8f000000-0000-0000-0000-000000000004',
    '8f000000-0000-0000-0000-000000000201', 'technical', '1.0.0', 'Assigned test case'),
  ('8f000000-0000-0000-0000-000000000102', '8f000000-0000-0000-0000-000000000004',
    '8f000000-0000-0000-0000-000000000202', 'technical', '1.0.0', 'Unassigned test case');

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_found uuid;
  v_failed boolean := false;
begin
  select count(*) into v_count from public.list_cosign_staff_access()
  where user_id in (
    '8f000000-0000-0000-0000-000000000001',
    '8f000000-0000-0000-0000-000000000002',
    '8f000000-0000-0000-0000-000000000003'
  );
  if v_count <> 3 then
    raise exception 'Manager did not receive the staff roster (count=%)', v_count;
  end if;

  select user_id into v_found
  from public.find_cosign_account_for_staff_access('assigned@example.test');
  if v_found <> '8f000000-0000-0000-0000-000000000002' then
    raise exception 'Confirmed account lookup returned the wrong identity';
  end if;
  select count(*) into v_count
  from public.find_cosign_account_for_staff_access('unconfirmed@example.test');
  if v_count <> 0 then raise exception 'Unconfirmed account was discoverable'; end if;

  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array['support_tickets:review'], '8f000000-0000-0000-0000-000000000301'
  );
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array['support_tickets:review'], '8f000000-0000-0000-0000-000000000301'
  );

  begin
    perform * from public.set_cosign_staff_access(
      '8f000000-0000-0000-0000-000000000005', true,
      array['support_tickets:review'], '8f000000-0000-0000-0000-000000000302'
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Unconfirmed account received staff access'; end if;

  v_failed := false;
  begin
    perform * from public.set_cosign_staff_access(
      '8f000000-0000-0000-0000-000000000001', true,
      array['support_tickets:review'], '8f000000-0000-0000-0000-000000000303'
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Last staff manager was allowed to lock out access'; end if;

  perform * from public.assign_support_ticket(
    '8f000000-0000-0000-0000-000000000101',
    '8f000000-0000-0000-0000-000000000002',
    '8f000000-0000-0000-0000-000000000401'
  );
  perform * from public.assign_support_ticket(
    '8f000000-0000-0000-0000-000000000101',
    '8f000000-0000-0000-0000-000000000002',
    '8f000000-0000-0000-0000-000000000401'
  );
  select count(*) into v_count from public.list_support_ticket_assignments(
    array['8f000000-0000-0000-0000-000000000101'::uuid]
  );
  if v_count <> 1 then raise exception 'Manager could not read the active assignment'; end if;
  select count(*) into v_count from public.list_support_tickets('all', null, null, 26)
  where ticket_id in (
    '8f000000-0000-0000-0000-000000000101',
    '8f000000-0000-0000-0000-000000000102'
  );
  if v_count <> 2 then raise exception 'Manager could not view the complete support queue'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_failed boolean := false;
begin
  select count(*) into v_count from public.list_support_tickets('all', null, null, 26)
  where ticket_id = '8f000000-0000-0000-0000-000000000101';
  if v_count <> 1 then raise exception 'Assigned staff saw a case outside their assignment'; end if;
  select count(*) into v_count from public.list_support_ticket_messages(
    '8f000000-0000-0000-0000-000000000101', null, null, 26
  );
  if v_count <> 0 then raise exception 'Unexpected messages in the synthetic assigned case'; end if;
  perform * from public.reply_to_support_ticket(
    '8f000000-0000-0000-0000-000000000101', 1, 'Assigned case reply',
    '8f000000-0000-0000-0000-000000000501'
  );
  begin
    perform * from public.list_support_ticket_messages(
      '8f000000-0000-0000-0000-000000000102', null, null, 26
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Assigned staff read an unassigned case'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_failed boolean := false;
begin
  select count(*) into v_count from public.list_support_tickets('all', null, null, 26);
  if v_count <> 0 then raise exception 'Unassigned reviewer saw private cases'; end if;
  begin
    perform * from public.reply_to_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'Unauthorized reply',
      '8f000000-0000-0000-0000-000000000502'
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Unassigned reviewer replied to a private case'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
begin
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', false, array[]::text[],
    '8f000000-0000-0000-0000-000000000601'
  );
  select count(*) into v_count from public.list_support_ticket_assignments(
    array['8f000000-0000-0000-0000-000000000101'::uuid]
  );
  if v_count <> 0 then raise exception 'Revoked staff retained a case assignment'; end if;
end;
$$;
reset role;
do $$
begin
  if not exists (
    select 1 from public.audit_events
    where action in ('support_ticket_assigned', 'support_ticket_assignment_revoked')
      and subject_type = 'support_ticket'
      and subject_id = '8f000000-0000-0000-0000-000000000101'
  ) then raise exception 'Assignment changes were not audited'; end if;
end;
$$;

-- AAL2 and current assignment are checked independently on every private
-- queue/detail/mutation route. These access changes and the valid transition
-- below are transaction-scoped so later fixtures retain the baseline state.
begin;
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array['support_tickets:review'], '8f000000-0000-0000-0000-000000000701'
  );
  perform * from public.assign_support_ticket(
    '8f000000-0000-0000-0000-000000000101',
    '8f000000-0000-0000-0000-000000000002',
    '8f000000-0000-0000-0000-000000000702'
  );
end;
$$;
reset role;

-- An assigned reviewer still needs AAL2 for queue, detail, reply, and status.
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_failed boolean;
begin
  v_failed := false;
  begin
    perform * from public.list_support_tickets('all', null, null, 26);
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 reviewer read the support queue'; end if;

  v_failed := false;
  begin
    perform * from public.list_support_ticket_messages(
      '8f000000-0000-0000-0000-000000000101', null, null, 26
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 reviewer read case details'; end if;

  v_failed := false;
  begin
    perform * from public.reply_to_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'AAL1 must not reply',
      '8f000000-0000-0000-0000-000000000703'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 reviewer replied to a case'; end if;

  v_failed := false;
  begin
    perform * from public.transition_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'resolved',
      '8f000000-0000-0000-0000-000000000704'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 reviewer changed case status'; end if;
end;
$$;
reset role;

-- AAL2 allows the currently assigned reviewer to read and transition. The
-- original reply left the fixture at version 2; this state update rolls back.
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_status text;
  v_version integer;
begin
  select count(*) into v_count from public.list_support_tickets('all', null, null, 26)
  where ticket_id = '8f000000-0000-0000-0000-000000000101';
  if v_count <> 1 then raise exception 'AAL2 assigned reviewer could not read queue'; end if;
  select count(*) into v_count from public.list_support_ticket_messages(
    '8f000000-0000-0000-0000-000000000101', null, null, 26
  );
  if v_count <> 1 then raise exception 'AAL2 assigned reviewer could not read detail'; end if;
  select status, version into v_status, v_version
  from public.transition_support_ticket(
    '8f000000-0000-0000-0000-000000000101', 2, 'resolved',
    '8f000000-0000-0000-0000-000000000705'
  );
  if v_status <> 'resolved' or v_version <> 3 then
    raise exception 'AAL2 assigned transition returned unexpected state';
  end if;
end;
$$;
reset role;

-- Revoking the assignment closes all case routes immediately, even when the
-- reviewer still has an active Staff account and review capability.
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  perform * from public.assign_support_ticket(
    '8f000000-0000-0000-0000-000000000101', null,
    '8f000000-0000-0000-0000-000000000706'
  );
end;
$$;
reset role;
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_failed boolean;
begin
  select count(*) into v_count from public.list_support_tickets('all', null, null, 26)
  where ticket_id = '8f000000-0000-0000-0000-000000000101';
  if v_count <> 0 then raise exception 'Reviewer retained queue access after unassignment'; end if;

  v_failed := false;
  begin
    perform * from public.list_support_ticket_messages(
      '8f000000-0000-0000-0000-000000000101', null, null, 26
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Reviewer read details after unassignment'; end if;

  v_failed := false;
  begin
    perform * from public.reply_to_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'Unassigned must not reply',
      '8f000000-0000-0000-0000-000000000707'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Reviewer replied after unassignment'; end if;

  v_failed := false;
  begin
    perform * from public.transition_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'resolved',
      '8f000000-0000-0000-0000-000000000708'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Reviewer changed status after unassignment'; end if;
end;
$$;
reset role;

-- A stale/revoked Staff role fails closed on the same routes, even if a stale
-- assignment row or capability were presented by a client.
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', false,
    array[]::text[], '8f000000-0000-0000-0000-000000000709'
  );
end;
$$;
reset role;
select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare
  v_failed boolean;
begin
  v_failed := false;
  begin
    perform * from public.list_support_tickets('all', null, null, 26);
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Revoked Staff read the support queue'; end if;

  v_failed := false;
  begin
    perform * from public.list_support_ticket_messages(
      '8f000000-0000-0000-0000-000000000101', null, null, 26
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Revoked Staff read case details'; end if;

  v_failed := false;
  begin
    perform * from public.reply_to_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'Revoked must not reply',
      '8f000000-0000-0000-0000-000000000710'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Revoked Staff replied to a case'; end if;

  v_failed := false;
  begin
    perform * from public.transition_support_ticket(
      '8f000000-0000-0000-0000-000000000101', 2, 'resolved',
      '8f000000-0000-0000-0000-000000000711'
    );
  exception when insufficient_privilege then v_failed := true;
  end;
  if not v_failed then raise exception 'Revoked Staff changed case status'; end if;
end;
$$;
reset role;
rollback;
select 'scoped_staff_support_access_aal2_routes PASS' as result;

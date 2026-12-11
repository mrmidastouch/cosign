-- Rollback-only tests for the read-only live Staff Support scope receipt.
begin;

do $$
declare
  v_function oid := 'public.get_my_staff_support_ticket_scope(uuid[])'::regprocedure;
begin
  if has_function_privilege('anon', v_function, 'execute')
      or has_function_privilege('service_role', v_function, 'execute')
      or not has_function_privilege('authenticated', v_function, 'execute') then
    raise exception 'staff support scope function grants are incorrect';
  end if;
  if not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = v_function
      and p.provolatile = 's'
      and p.prosecdef
      and p.prorettype = 'jsonb'::regtype
      and 'search_path=""' = any(coalesce(p.proconfig, array[]::text[]))
  ) then
    raise exception 'staff support scope function is not stable, definer, jsonb, and search-path closed';
  end if;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('8f100000-0000-0000-0000-000000000001', 'manager@example.test', now()),
  ('8f100000-0000-0000-0000-000000000002', 'second-manager@example.test', now()),
  ('8f100000-0000-0000-0000-000000000003', 'assigned@example.test', now()),
  ('8f100000-0000-0000-0000-000000000004', 'unassigned@example.test', now()),
  ('8f100000-0000-0000-0000-000000000005', 'requester@example.test', now());

insert into cosign_private.staff_accounts (user_id) values
  ('8f100000-0000-0000-0000-000000000001'),
  ('8f100000-0000-0000-0000-000000000002'),
  ('8f100000-0000-0000-0000-000000000003'),
  ('8f100000-0000-0000-0000-000000000004');
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('8f100000-0000-0000-0000-000000000001', 'staff_access:manage'),
  ('8f100000-0000-0000-0000-000000000001', 'support_tickets:review'),
  ('8f100000-0000-0000-0000-000000000002', 'staff_access:manage'),
  ('8f100000-0000-0000-0000-000000000003', 'support_tickets:review'),
  ('8f100000-0000-0000-0000-000000000004', 'support_tickets:review');

insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject
) values
  ('8f100000-0000-0000-0000-000000000101', '8f100000-0000-0000-0000-000000000005',
    '8f100000-0000-0000-0000-000000000201', 'technical', '1.0.0', 'Assigned test case'),
  ('8f100000-0000-0000-0000-000000000102', '8f100000-0000-0000-0000-000000000005',
    '8f100000-0000-0000-0000-000000000202', 'technical', '1.0.0', 'Second test case');
insert into cosign_private.staff_support_ticket_assignments (
  ticket_id, staff_user_id, assigned_by_user_id
) values
  ('8f100000-0000-0000-0000-000000000101', '8f100000-0000-0000-0000-000000000001',
    '8f100000-0000-0000-0000-000000000002'),
  ('8f100000-0000-0000-0000-000000000102', '8f100000-0000-0000-0000-000000000003',
    '8f100000-0000-0000-0000-000000000002');

-- Manager, assigned staff, unknown IDs, duplicates, empty scope, and input
-- validation. The baseline is captured after setup so reads must not add audit.
select pg_catalog.set_config(
  'cosign.test.staff_scope_audit_before',
  (select pg_catalog.count(*)::text from public.audit_events), false);
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_result jsonb;
  v_failed boolean;
begin
  v_result := public.get_my_staff_support_ticket_scope(array[
    '8f100000-0000-0000-0000-000000000102'::uuid,
    '8f100000-0000-0000-0000-000000000101'::uuid,
    '8f100000-0000-0000-0000-000000000101'::uuid,
    '8f100000-0000-0000-0000-000000000103'::uuid
  ]);
  if v_result <> pg_catalog.jsonb_build_object(
      'ticket_ids', array[
        '8f100000-0000-0000-0000-000000000101'::uuid,
        '8f100000-0000-0000-0000-000000000102'::uuid
      ],
      'can_manage_assignments', true
  ) then
    raise exception 'AAL2 manager did not receive only the expected exact ticket ID set and manager flag';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000003', false);
  v_result := public.get_my_staff_support_ticket_scope(array[
    '8f100000-0000-0000-0000-000000000102'::uuid,
    '8f100000-0000-0000-0000-000000000101'::uuid,
    '8f100000-0000-0000-0000-000000000102'::uuid,
    '8f100000-0000-0000-0000-000000000103'::uuid
  ]);
  if v_result <> pg_catalog.jsonb_build_object(
      'ticket_ids', array['8f100000-0000-0000-0000-000000000102'::uuid],
      'can_manage_assignments', false
  ) then
    raise exception 'Assigned staff saw an unassigned/unknown ticket or wrong manager flag';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000004', false);
  v_result := public.get_my_staff_support_ticket_scope(array[
    '8f100000-0000-0000-0000-000000000101'::uuid,
    '8f100000-0000-0000-0000-000000000103'::uuid
  ]);
  if v_result <> pg_catalog.jsonb_build_object(
      'ticket_ids', array[]::uuid[], 'can_manage_assignments', false
  ) then
    raise exception 'Unassigned staff received a ticket or incorrect empty scope';
  end if;
  if public.get_my_staff_support_ticket_scope(array[]::uuid[]) <> pg_catalog.jsonb_build_object(
      'ticket_ids', array[]::uuid[], 'can_manage_assignments', false
  ) then
    raise exception 'Empty scope was not a capability-only read';
  end if;

  v_failed := false;
  begin
    perform public.get_my_staff_support_ticket_scope(null::uuid[]);
  exception when invalid_parameter_value then
    v_failed := sqlerrm = 'invalid_support_ticket_scope';
  end;
  if not v_failed then raise exception 'Null ticket ID array was not rejected'; end if;

  v_failed := false;
  begin
    perform public.get_my_staff_support_ticket_scope(array[
      '8f100000-0000-0000-0000-000000000101'::uuid, null::uuid
    ]);
  exception when invalid_parameter_value then
    v_failed := sqlerrm = 'invalid_support_ticket_scope';
  end;
  if not v_failed then raise exception 'Null ticket ID element was not rejected'; end if;

  v_failed := false;
  begin
    perform public.get_my_staff_support_ticket_scope(
      pg_catalog.array_fill('8f100000-0000-0000-0000-000000000101'::uuid, array[101]));
  exception when invalid_parameter_value then
    v_failed := sqlerrm = 'invalid_support_ticket_scope';
  end;
  if not v_failed then raise exception 'More than 100 ticket IDs were not rejected'; end if;
end;
$$;
reset role;
do $$
begin
  if (select pg_catalog.count(*) from public.audit_events)
      <> current_setting('cosign.test.staff_scope_audit_before')::bigint then
    raise exception 'scope revalidation wrote an audit event';
  end if;
end;
$$;

-- A manager downgrade may retain the review capability and an exact active
-- assignment. The response must expose that case but remove roster authority.
set role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000002', false);
select * from public.set_cosign_staff_access(
  '8f100000-0000-0000-0000-000000000001', true,
  array['support_tickets:review'], '8f100000-0000-0000-0000-000000000301'
);
reset role;
select pg_catalog.set_config(
  'cosign.test.staff_scope_audit_before',
  (select pg_catalog.count(*)::text from public.audit_events), false);
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  if public.get_my_staff_support_ticket_scope(array[
      '8f100000-0000-0000-0000-000000000101'::uuid,
      '8f100000-0000-0000-0000-000000000102'::uuid
  ]) <> pg_catalog.jsonb_build_object(
      'ticket_ids', array['8f100000-0000-0000-0000-000000000101'::uuid],
      'can_manage_assignments', false
  ) then
    raise exception 'Downgraded manager lost assigned review scope or retained manager visibility';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select pg_catalog.count(*) from public.audit_events)
      <> current_setting('cosign.test.staff_scope_audit_before')::bigint then
    raise exception 'downgraded-scope revalidation wrote an audit event';
  end if;
end;
$$;

-- Assignment revocation takes effect immediately for the same authenticated
-- identity/session. The now-unassigned downgraded manager keeps review access
-- but must receive an empty ticket set and a false manager flag.
set role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000002', false);
select * from public.assign_support_ticket(
  '8f100000-0000-0000-0000-000000000101', null,
  '8f100000-0000-0000-0000-000000000401'
);
reset role;
select pg_catalog.set_config(
  'cosign.test.staff_scope_audit_before',
  (select pg_catalog.count(*)::text from public.audit_events), false);
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  if public.get_my_staff_support_ticket_scope(array[
      '8f100000-0000-0000-0000-000000000101'::uuid
  ]) <> pg_catalog.jsonb_build_object(
      'ticket_ids', array[]::uuid[], 'can_manage_assignments', false
  ) then
    raise exception 'Revoked assignment remained visible in the same session';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select pg_catalog.count(*) from public.audit_events)
      <> current_setting('cosign.test.staff_scope_audit_before')::bigint then
    raise exception 'post-revocation scope revalidation wrote an audit event';
  end if;
end;
$$;

-- Removing the review privilege closes the function immediately, even while
-- the assignment row remains. AAL1 and anonymous callers are also denied.
set role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000002', false);
select * from public.set_cosign_staff_access(
  '8f100000-0000-0000-0000-000000000003', true,
  array[]::text[], '8f100000-0000-0000-0000-000000000302'
);
reset role;
select pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000003', false);
select pg_catalog.set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.get_my_staff_support_ticket_scope(array[
      '8f100000-0000-0000-0000-000000000102'::uuid
    ]);
  exception when insufficient_privilege then
    v_failed := sqlerrm = 'staff_operation_unavailable';
  end;
  if not v_failed then raise exception 'Revoked support review privilege remained usable'; end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', '8f100000-0000-0000-0000-000000000004', false);
  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal1', false);
  v_failed := false;
  begin
    perform public.get_my_staff_support_ticket_scope(array[]::uuid[]);
  exception when insufficient_privilege then
    v_failed := sqlerrm = 'staff_operation_unavailable';
  end;
  if not v_failed then raise exception 'AAL1 Staff session was not rejected'; end if;
end;
$$;
reset role;

set role anon;
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.get_my_staff_support_ticket_scope(array[]::uuid[]);
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Anonymous caller executed Staff scope function'; end if;
end;
$$;
reset role;

rollback;
select 'staff_support_scope_revalidation PASS' as result;

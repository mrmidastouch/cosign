-- Run after 20261105000100_staff_audit_trail_read.sql and the scoped staff
-- access regression in the disposable migration chain.

begin;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array['support_tickets:review', 'audit_trail:read'],
    '8f000000-0000-0000-0000-000000000701'
  );
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array['support_tickets:review', 'audit_trail:read'],
    '8f000000-0000-0000-0000-000000000701'
  );
end;
$$;
reset role;

insert into public.audit_events (
  actor_user_id, action, subject_type, subject_id, request_id, details
) values (
  '8f000000-0000-0000-0000-000000000002', 'synthetic_audit_marker',
  'synthetic_subject', '8f000000-0000-0000-0000-000000000801',
  '8f000000-0000-0000-0000-000000000802',
  '{"private_detail":"must_not_be_returned"}'::jsonb
);

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_event_id text;
  v_actor uuid;
  v_action text;
  v_subject uuid;
  v_request uuid;
  v_count integer;
  v_failed boolean := false;
begin
  select event_id, actor_user_id, action, subject_id, request_id
    into v_event_id, v_actor, v_action, v_subject, v_request
  from public.list_staff_audit_events(null, 'synthetic_audit_marker', 'synthetic_subject', 26)
  limit 1;
  if v_event_id is null or v_actor <> '8f000000-0000-0000-0000-000000000002'
      or v_action <> 'synthetic_audit_marker'
      or v_subject <> '8f000000-0000-0000-0000-000000000801'
      or v_request <> '8f000000-0000-0000-0000-000000000802' then
    raise exception 'Audit trail omitted or corrupted the allowed projection';
  end if;

  select count(*) into v_count
  from public.list_staff_audit_events(null, 'missing_action', null, 26);
  if v_count <> 0 then raise exception 'Exact action filter was not applied'; end if;

  select count(*) into v_count
  from public.list_staff_audit_events(null, 'staff_audit_trail_read', null, 26);
  if v_count < 1 then raise exception 'Audited page reads cannot be reviewed'; end if;

  begin
    perform * from public.list_staff_audit_events(null, 'wildcard%', null, 26);
  exception when invalid_parameter_value then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Wildcard action filter was accepted'; end if;

  v_failed := false;
  begin
    perform * from public.list_staff_audit_events(null, null, null, 27);
  exception when invalid_parameter_value then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Oversized audit page was accepted'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform * from public.list_staff_audit_events(null, null, null, 26);
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Staff without audit capability read the trail'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform * from public.list_staff_audit_events(null, null, null, 26);
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 staff read the audit trail'; end if;
end;
$$;
reset role;

do $$
begin
  if has_table_privilege('authenticated', 'public.audit_events', 'select') then
    raise exception 'Authenticated clients can directly read audit events';
  end if;
  if not exists (
    select 1 from public.audit_events
    where action = 'staff_audit_trail_read'
      and subject_type = 'staff_audit_trail'
      and actor_user_id = '8f000000-0000-0000-0000-000000000002'
  ) then
    raise exception 'Audit trail read was not itself audited';
  end if;
  if exists (
    select 1
    from pg_catalog.pg_proc procedure
    join pg_catalog.pg_namespace namespace on namespace.oid = procedure.pronamespace
    cross join lateral pg_catalog.unnest(procedure.proargnames) as argument_name(name)
    where namespace.nspname = 'public'
      and procedure.proname = 'list_staff_audit_events'
      and argument_name.name = 'details'
  ) then
    raise exception 'Private audit details appear in the function output signature';
  end if;
end;
$$;
rollback;

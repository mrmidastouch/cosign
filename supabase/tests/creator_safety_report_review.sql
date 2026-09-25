-- Run after migrations through 20260926090000 in an empty local database.
do $$
begin
  if has_function_privilege('anon',
      'public.list_creator_safety_reports(text,timestamptz,uuid,integer)', 'execute')
      or has_function_privilege('anon',
        'public.transition_creator_safety_report(uuid,integer,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_creator_safety_reports(text,timestamptz,uuid,integer)', 'execute')
      or not has_function_privilege('authenticated',
        'public.transition_creator_safety_report(uuid,integer,text,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.require_staff_capability(text)', 'execute')
      or has_table_privilege('authenticated',
        'cosign_private.staff_capabilities', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.creator_safety_reports', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.creator_safety_report_review_requests', 'select') then
    raise exception 'staff report grants expose private capabilities or reports';
  end if;
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.staff_capabilities'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.creator_safety_reports'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.creator_safety_report_review_requests'::regclass) then
    raise exception 'staff report RLS is not enabled';
  end if;
end;
$$;

insert into auth.users (id)
values ('c0000000-0000-0000-0000-000000000099');
insert into cosign_private.creator_safety_reports (
  id, request_id, reporter_user_id, target_user_id, category, details, state, created_at
) values (
  'c5000000-0000-0000-0000-000000000002',
  'c3000000-0000-0000-0000-000000000021',
  'c0000000-0000-0000-0000-000000000043',
  'c0000000-0000-0000-0000-000000000041',
  'spam', 'Repeated unsolicited requests', 'reviewing', now() - interval '1 minute'
);
select set_config('request.jwt.claim.sub', '', false);
insert into cosign_private.staff_capabilities (user_id, capability)
values ('c0000000-0000-0000-0000-000000000099',
  'creator_safety_reports:review');

select set_config('request.jwt.claim.sub',
  'c0000000-0000-0000-0000-000000000041', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'non-staff account read the private report queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
  begin
    perform * from public.transition_creator_safety_report(
      'c5000000-0000-0000-0000-000000000002', 1, 'resolved',
      'c3000000-0000-0000-0000-000000000022');
    raise exception 'non-staff account changed a report';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'c0000000-0000-0000-0000-000000000099', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'single-factor staff session read the private queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'c0000000-0000-0000-0000-000000000099', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_open record;
  v_reviewing record;
  v_updated record;
  v_retry record;
begin
  select * into v_open from public.list_creator_safety_reports('open', null, null, 26);
  if v_open.report_id is null or v_open.reporter_handle <> 'alice_creator'
      or v_open.target_handle <> 'bea_creator'
      or v_open.category <> 'harassment'
      or v_open.details <> 'Repeated unwanted messages'
      or v_open.version <> 1 then
    raise exception 'staff queue returned wrong or incomplete private report details';
  end if;
  if (select count(*) from public.list_creator_safety_reports('reviewing')) <> 1
      or (select count(*) from public.list_creator_safety_reports('all')) <> 2 then
    raise exception 'staff queue state filters returned an incorrect page';
  end if;
  select * into v_reviewing
    from public.list_creator_safety_reports('reviewing', null, null, 26);

  select * into v_updated from public.transition_creator_safety_report(
    v_open.report_id, 1, 'reviewing', 'c3000000-0000-0000-0000-000000000023');
  select * into v_retry from public.transition_creator_safety_report(
    v_open.report_id, 1, 'reviewing', 'c3000000-0000-0000-0000-000000000023');
  if v_updated.state <> 'reviewing' or v_updated.version <> 2
      or v_retry.state <> v_updated.state or v_retry.version <> v_updated.version then
    raise exception 'report triage or exact retry failed';
  end if;
  begin
    perform * from public.transition_creator_safety_report(
      v_open.report_id, 1, 'resolved', 'c3000000-0000-0000-0000-000000000023');
    raise exception 'report request key accepted a different payload';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_safety_report_request_reused' then raise; end if;
  end;
  begin
    perform * from public.transition_creator_safety_report(
      v_open.report_id, 1, 'resolved', 'c3000000-0000-0000-0000-000000000024');
    raise exception 'stale report triage was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'creator_safety_report_changed' then raise; end if;
  end;

  select * into v_updated from public.transition_creator_safety_report(
    v_open.report_id, 2, 'resolved', 'c3000000-0000-0000-0000-000000000025');
  if v_updated.state <> 'resolved' or v_updated.version <> 3 then
    raise exception 'reviewed report did not reach resolved triage state';
  end if;
  select * into v_updated from public.transition_creator_safety_report(
    v_reviewing.report_id, 1, 'resolved', 'c3000000-0000-0000-0000-000000000026');
  if v_updated.state <> 'resolved' or v_updated.version <> 2
      or (select count(*) from public.list_creator_safety_reports('open')) <> 0
      or (select count(*) from public.list_creator_safety_reports('resolved')) <> 2 then
    raise exception 'report state filters did not follow the confirmed triage';
  end if;
  begin
    perform * from public.transition_creator_safety_report(
      v_open.report_id, 3, 'reviewing', 'c3000000-0000-0000-0000-000000000027');
    raise exception 'resolved report was reopened without an appeals contract';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_safety_report_transition_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
delete from cosign_private.staff_capabilities
where user_id = 'c0000000-0000-0000-0000-000000000099'
  and capability = 'creator_safety_reports:review';
select set_config('request.jwt.claim.sub',
  'c0000000-0000-0000-0000-000000000099', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'revoked staff capability remained active';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where actor_user_id = 'c0000000-0000-0000-0000-000000000099'
        and action = 'creator_safety_report_viewed') < 6
      or (select count(*) from public.audit_events
        where actor_user_id = 'c0000000-0000-0000-0000-000000000099'
          and action = 'creator_safety_report_queue_read') < 5
      or (select count(*) from public.audit_events
        where actor_user_id = 'c0000000-0000-0000-0000-000000000099'
          and action = 'creator_safety_report_triaged') <> 3
      or (select count(*) from public.audit_events
        where subject_type = 'staff_capability'
          and subject_id = 'c0000000-0000-0000-0000-000000000099'
          and actor_user_id is null
          and details ->> 'capability' = 'creator_safety_reports:review'
          and action in ('staff_capability_granted', 'staff_capability_revoked')) <> 2
      or exists (select 1 from public.audit_events
        where action = 'creator_safety_report_triaged'
          and details ? 'report_details') then
    raise exception 'staff report reads/actions are missing or over-logged';
  end if;
end;
$$;
select 'creator_safety_report_review PASS' as result;

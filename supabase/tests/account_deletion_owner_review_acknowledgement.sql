-- Owner-facing acknowledgement of review is a read-only projection. The
-- synthetic requests, authorized review and cancellation all roll back.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('7f960000-0000-4000-8000-000000000001', 'deletion-review-owner@example.test', now()),
  ('7f960000-0000-4000-8000-000000000002', 'deletion-review-staff@example.test', now()),
  ('7f960000-0000-4000-8000-000000000003', 'deletion-review-no-capability@example.test', now()),
  ('7f960000-0000-4000-8000-000000000006', 'deletion-review-unrelated@example.test', now());

insert into cosign_private.staff_accounts (user_id) values
  ('7f960000-0000-4000-8000-000000000002'),
  ('7f960000-0000-4000-8000-000000000003');
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('7f960000-0000-4000-8000-000000000002', 'account_deletion:review');

do $$
declare
  v_owner constant uuid := '7f960000-0000-4000-8000-000000000001';
  v_staff constant uuid := '7f960000-0000-4000-8000-000000000002';
  v_no_capability constant uuid := '7f960000-0000-4000-8000-000000000003';
  v_request constant uuid := '7f960000-0000-4000-8000-000000000004';
  v_replacement constant uuid := '7f960000-0000-4000-8000-000000000005';
  v_unrelated constant uuid := '7f960000-0000-4000-8000-000000000006';
  v_confirmation constant text := 'DELETE MY COSIGN ACCOUNT';
  v_owner_claims constant text := pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'aal', 'aal1',
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', pg_catalog.floor(extract(epoch from pg_catalog.clock_timestamp()))::bigint
    ))
  )::text;
  v_actor record;
  v_acknowledgement record;
  v_retry record;
  v_status_before jsonb;
  v_status_after jsonb;
  v_request_before jsonb;
  v_policy_before jsonb;
  v_policy_gates_before jsonb;
  v_audits_before bigint;
begin
  if not has_function_privilege('authenticated', 'public.get_my_account_deletion_status()', 'execute')
      or has_function_privilege('anon', 'public.get_my_account_deletion_status()', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.account_deletion_review_acknowledgements',
        'select,insert,update,delete') then
    raise exception 'owner status or private acknowledgement grants changed';
  end if;
  select to_jsonb(control) into strict v_policy_before
    from cosign_private.account_lifecycle_policy_control control where control.singleton;
  select jsonb_agg(to_jsonb(gate) order by gate.gate_key) into v_policy_gates_before
    from cosign_private.account_lifecycle_policy_gates gate;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
  perform set_config('request.jwt.claims', v_owner_claims, true);
  set local role authenticated;
  perform public.request_my_account_deletion(v_request);
  perform public.confirm_my_account_deletion(v_request, v_confirmation);
  reset role;

  select to_jsonb(request) into strict v_request_before
    from cosign_private.account_deletion_requests request where request.request_id = v_request;
  select count(*) into v_audits_before from public.audit_events;
  set local role authenticated;
  v_status_before := public.get_my_account_deletion_status();
  if v_status_before #>> '{request,request_id}' is distinct from v_request::text
      or v_status_before #>> '{request,status}' is distinct from 'confirmed_pending_review'
      or v_status_before #>> '{request,can_cancel}' is distinct from 'true'
      or v_status_before #>> '{request,cancellation_deadline_at}' is not null
      or v_status_before ->> 'deletion_execution_enabled' is distinct from 'false'
      or v_status_before ->> 'policy_approved' is distinct from 'false'
      or (v_status_before -> 'request') ? 'staff_review_acknowledged_at' then
    raise exception 'unacknowledged owner request did not stay deadline-free and unchanged';
  end if;

  for v_actor in select * from (values (v_staff, 'aal1'), (v_no_capability, 'aal2')) actor(id, aal)
  loop
    perform set_config('request.jwt.claim.sub', v_actor.id::text, true);
    perform set_config('request.jwt.claim.aal', v_actor.aal, true);
    perform set_config('request.jwt.claims', jsonb_build_object(
      'sub', v_actor.id, 'role', 'authenticated', 'aal', v_actor.aal
    )::text, true);
    begin
      perform public.acknowledge_account_deletion_request_review(v_request);
      raise exception 'insufficient Staff authorization acknowledged the request';
    exception when insufficient_privilege then
      if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
    end;
  end loop;
  reset role;
  if (select count(*) from public.audit_events) <> v_audits_before
      or exists (select 1 from cosign_private.account_deletion_review_acknowledgements
        where request_id = v_request) then
    raise exception 'owner status or denied Staff action changed audit or acknowledgement state';
  end if;

  perform set_config('request.jwt.claim.sub', v_staff::text, true);
  perform set_config('request.jwt.claim.aal', 'aal2', true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_staff, 'role', 'authenticated', 'aal', 'aal2'
  )::text, true);
  set local role authenticated;
  select * into strict v_acknowledgement from public.acknowledge_account_deletion_request_review(v_request);
  select * into strict v_retry from public.acknowledge_account_deletion_request_review(v_request);
  if v_acknowledgement.request_id is distinct from v_request
      or v_acknowledgement.acknowledged_at is null
      or v_acknowledgement.already_acknowledged is distinct from false
      or v_retry.already_acknowledged is distinct from true
      or v_retry.acknowledged_at is distinct from v_acknowledgement.acknowledged_at then
    raise exception 'first acknowledgement or exact Staff retry returned an unexpected receipt';
  end if;
  reset role;
  if (select count(*) from public.audit_events) <> v_audits_before + 2
      or (select count(*) from public.audit_events where subject_id = v_request and actor_user_id = v_staff
        and action = 'account_deletion_request_review_acknowledged') <> 1
      or (select count(*) from public.audit_events where subject_id = v_request and actor_user_id = v_staff
        and action = 'account_deletion_request_review_acknowledgement_retried') <> 1 then
    raise exception 'first acknowledgement and retry did not create their exact two audit rows';
  end if;

  -- Revocation writes its own Staff access audit. Status and denied calls
  -- below must leave the audit trail unchanged from the post-revocation count.
  delete from cosign_private.staff_capabilities
    where user_id = v_staff and capability = 'account_deletion:review';
  select count(*) into v_audits_before from public.audit_events;
  set local role authenticated;
  begin
    perform public.acknowledge_account_deletion_request_review(v_request);
    raise exception 'revoked Staff retained acknowledgement access';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_unrelated::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_unrelated, 'role', 'authenticated', 'aal', 'aal2'
  )::text, true);
  if public.get_my_account_deletion_status() -> 'request' is distinct from 'null'::jsonb then
    raise exception 'an unrelated account received the owner request';
  end if;
  reset role;

  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'anon', true);
  perform set_config('request.jwt.claim.aal', '', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
  begin
    perform public.get_my_account_deletion_status();
    raise exception 'anonymous account deletion status read succeeded';
  exception when insufficient_privilege then
    null;
  end;
  reset role;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
  perform set_config('request.jwt.claims', v_owner_claims, true);
  set local role authenticated;
  v_status_after := public.get_my_account_deletion_status();
  if (v_status_after #>> '{request,staff_review_acknowledged_at}')::timestamptz
        is distinct from v_acknowledgement.acknowledged_at
      or (v_status_after #- '{request,staff_review_acknowledged_at}') is distinct from v_status_before
      or public.get_my_account_deletion_status() is distinct from v_status_after then
    raise exception 'owner status did not add only the exact review timestamp';
  end if;
  reset role;
  if (select count(*) from public.audit_events) <> v_audits_before
      or (select to_jsonb(request) from cosign_private.account_deletion_requests request
        where request.request_id = v_request) is distinct from v_request_before then
    raise exception 'status read added audit or review acknowledgement changed the deletion request';
  end if;

  set local role authenticated;
  perform public.cancel_my_account_deletion(v_request);
  v_status_after := public.get_my_account_deletion_status();
  if v_status_after #>> '{request,request_id}' is distinct from v_request::text
      or v_status_after #>> '{request,status}' is distinct from 'cancelled'
      or (v_status_after -> 'request') ? 'staff_review_acknowledged_at' then
    raise exception 'cancelled owner request retained its acknowledgement in status';
  end if;
  perform public.request_my_account_deletion(v_replacement);
  perform public.confirm_my_account_deletion(v_replacement, v_confirmation);
  reset role;

  select count(*) into v_audits_before from public.audit_events;
  set local role authenticated;
  v_status_after := public.get_my_account_deletion_status();
  if v_status_after #>> '{request,request_id}' is distinct from v_replacement::text
      or v_status_after #>> '{request,status}' is distinct from 'confirmed_pending_review'
      or (v_status_after -> 'request') ? 'staff_review_acknowledged_at' then
    raise exception 'replacement owner request inherited an earlier acknowledgement';
  end if;
  reset role;
  if (select count(*) from public.audit_events) <> v_audits_before
      or (select acknowledgement.acknowledged_at from cosign_private.account_deletion_review_acknowledgements acknowledgement
        where acknowledgement.request_id = v_request) is distinct from v_acknowledgement.acknowledged_at
      or (select to_jsonb(control) from cosign_private.account_lifecycle_policy_control control
        where control.singleton) is distinct from v_policy_before
      or (select jsonb_agg(to_jsonb(gate) order by gate.gate_key)
        from cosign_private.account_lifecycle_policy_gates gate) is distinct from v_policy_gates_before
      or exists (select 1 from cosign_private.account_deletion_requests
        where request_id in (v_request, v_replacement) and (scheduled_at is not null
          or cancellation_deadline_at is not null or deletion_started_at is not null or completed_at is not null))
      or not exists (select 1 from auth.users where id = v_owner) then
    raise exception 'receipt history, policy, scheduling or account survival changed';
  end if;
end;
$$;

rollback;
select 'account_deletion_owner_review_acknowledgement PASS' as result;

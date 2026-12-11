-- Run after 20261113001300_support_ticket_owner_review.sql in the disposable
-- migration harness. All identities and ticket content are synthetic.
do $$
begin
  if has_table_privilege('authenticated',
        'cosign_private.support_ticket_owner_review_requests', 'select,insert,update,delete')
      or has_table_privilege('anon',
        'cosign_private.support_ticket_owner_review_requests', 'select')
      or has_function_privilege('anon',
        'public.transition_support_ticket_owner_review(uuid,integer,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.transition_support_ticket_owner_review(uuid,integer,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_support_ticket_owner_review_states(uuid[])', 'execute')
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.support_ticket_owner_review_requests'::regclass) then
    raise exception 'support owner-review grants or RLS are unsafe';
  end if;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('8f000000-0000-0000-0000-000000000011', 'owner-review-requester@example.test', now()),
  ('8f000000-0000-0000-0000-000000000012', 'owner-review-assigned@example.test', now()),
  ('8f000000-0000-0000-0000-000000000013', 'owner-review-unassigned@example.test', now()),
  ('8f000000-0000-0000-0000-000000000014', 'owner-review-outsider@example.test', now());

insert into cosign_private.staff_accounts (user_id) values
  ('8f000000-0000-0000-0000-000000000012'),
  ('8f000000-0000-0000-0000-000000000013');
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('8f000000-0000-0000-0000-000000000012', 'support_tickets:review'),
  ('8f000000-0000-0000-0000-000000000013', 'support_tickets:review');

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000011', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_ticket_id uuid;
  v_ticket record;
  v_retry record;
  v_state record;
  v_failed boolean := false;
begin
  select * into v_ticket from public.create_support_ticket(
    '8f000000-0000-0000-0000-000000000101', 'technical',
    'Owner review test case', 'A synthetic support case for the review transition.', 'iOS QA'
  );
  if v_ticket.ticket_id is null or v_ticket.version <> 1 or v_ticket.status <> 'open' then
    raise exception 'support owner-review fixture ticket was not created';
  end if;
  v_ticket_id := v_ticket.ticket_id;
  perform pg_catalog.set_config('cosign.test.support_owner_review_ticket', v_ticket_id::text, false);

  select * into v_state from public.list_support_ticket_owner_review_states(
    array[v_ticket_id]
  );
  if v_state.owner_review_state <> 'none' or v_state.version <> 1 then
    raise exception 'requester did not receive the initial owner-review state';
  end if;

  select * into v_ticket from public.transition_support_ticket_owner_review(
    v_ticket_id, 1, 'requested', '8f000000-0000-0000-0000-000000000201'
  );
  select * into v_retry from public.transition_support_ticket_owner_review(
    v_ticket_id, 1, 'requested', '8f000000-0000-0000-0000-000000000201'
  );
  if v_ticket.owner_review_state <> 'requested' or v_ticket.version <> 2
      or v_retry.owner_review_state <> v_ticket.owner_review_state
      or v_retry.version <> v_ticket.version then
    raise exception 'requester owner-review transition or exact retry failed';
  end if;

  begin
    perform * from public.transition_support_ticket_owner_review(
      v_ticket_id, 1, 'reviewed', '8f000000-0000-0000-0000-000000000202'
    );
    raise exception 'requester was allowed to complete a staff-only review';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;

  begin
    perform * from public.transition_support_ticket_owner_review(
      v_ticket_id, 2, 'requested', '8f000000-0000-0000-0000-000000000201'
    );
    raise exception 'owner-review request ID was reused with a different payload';
  exception when invalid_parameter_value then
    if sqlerrm <> 'support_ticket_owner_review_request_reused' then raise; end if;
  end;

  select * into v_state from public.list_support_ticket_owner_review_states(
    array[v_ticket_id]
  );
  if v_state.owner_review_state <> 'requested' or v_state.version <> 2 then
    raise exception 'requester did not read back the requested review state';
  end if;
end;
$$;
reset role;

insert into cosign_private.staff_support_ticket_assignments (
  ticket_id, staff_user_id, assigned_by_user_id
) values (
  current_setting('cosign.test.support_owner_review_ticket')::uuid,
  '8f000000-0000-0000-0000-000000000012',
  '8f000000-0000-0000-0000-000000000014'
);

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000013', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_ticket_id uuid := current_setting('cosign.test.support_owner_review_ticket')::uuid;
  v_failed boolean := false;
begin
  begin
    perform * from public.transition_support_ticket_owner_review(
      v_ticket_id, 2, 'reviewed', '8f000000-0000-0000-0000-000000000203'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'support_ticket_unavailable' then raise; end if;
    v_failed := true;
  end;
  if not v_failed then raise exception 'unassigned staff completed another case review'; end if;

  begin
    perform * from public.list_support_ticket_owner_review_states(array[v_ticket_id]);
    raise exception 'unassigned staff read another case review state';
  exception when insufficient_privilege then
    if sqlerrm <> 'support_ticket_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000012', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_ticket_id uuid := current_setting('cosign.test.support_owner_review_ticket')::uuid;
  v_result record;
  v_retry record;
  v_failed boolean := false;
begin
  select * into v_result from public.transition_support_ticket_owner_review(
    v_ticket_id, 2, 'reviewed', '8f000000-0000-0000-0000-000000000204'
  );
  select * into v_retry from public.transition_support_ticket_owner_review(
    v_ticket_id, 2, 'reviewed', '8f000000-0000-0000-0000-000000000204'
  );
  if v_result.owner_review_state <> 'reviewed' or v_result.version <> 3
      or v_retry.owner_review_state <> v_result.owner_review_state
      or v_retry.version <> v_result.version then
    raise exception 'assigned staff review completion or exact retry failed';
  end if;

  begin
    perform * from public.transition_support_ticket_owner_review(
      v_ticket_id, 2, 'reviewed', '8f000000-0000-0000-0000-000000000205'
    );
  exception when serialization_failure then
    v_failed := true;
  end;
  if not v_failed then raise exception 'stale owner-review version was accepted'; end if;

  select * into v_result from public.list_support_ticket_owner_review_states(array[v_ticket_id]);
  if v_result.owner_review_state <> 'reviewed' or v_result.version <> 3 then
    raise exception 'assigned staff did not read back the completed review state';
  end if;

  begin
    perform * from public.list_support_ticket_owner_review_states(
      array[v_ticket_id, '8f000000-0000-0000-0000-000000000999'::uuid]
    );
    raise exception 'owner-review state read hid a missing requested ticket';
  exception when insufficient_privilege then
    if sqlerrm <> 'support_ticket_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000014', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_ticket_id uuid := current_setting('cosign.test.support_owner_review_ticket')::uuid;
begin
  begin
    perform * from public.list_support_ticket_owner_review_states(array[v_ticket_id]);
    raise exception 'unrelated account read another requester’s review state';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare
  v_ticket_id uuid := current_setting('cosign.test.support_owner_review_ticket')::uuid;
  v_requests integer;
  v_requested integer;
  v_reviewed integer;
begin
  select pg_catalog.count(*) into v_requests
    from cosign_private.support_ticket_owner_review_requests;
  select pg_catalog.count(*) into v_requested from public.audit_events
    where action = 'support_ticket_owner_review_requested'
      and subject_type = 'support_ticket' and subject_id = v_ticket_id;
  select pg_catalog.count(*) into v_reviewed from public.audit_events
    where action = 'support_ticket_owner_review_completed'
      and subject_type = 'support_ticket' and subject_id = v_ticket_id;
  if v_requests <> 2 or v_requested <> 1 or v_reviewed <> 1 then
    raise exception 'owner-review retries or audited transitions were not idempotent';
  end if;
  if exists (
    select 1 from public.audit_events event
    where event.subject_type = 'support_ticket' and event.subject_id = v_ticket_id
      and event.action in (
        'support_ticket_owner_review_requested', 'support_ticket_owner_review_completed'
      ) and event.details ?| array['message', 'body', 'email', 'handle']
  ) then
    raise exception 'owner-review audit event contains support message or identity data';
  end if;
end;
$$;


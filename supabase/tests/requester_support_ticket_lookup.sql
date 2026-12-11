begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e3a0000-0000-4000-8000-000000000001', 'lookup-owner@example.test', now()),
  ('8e3a0000-0000-4000-8000-000000000002', 'lookup-peer@example.test', now()),
  ('8e3a0000-0000-4000-8000-000000000004', 'lookup-assigned-staff@example.test', now());

insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject, created_at, updated_at
) values (
  '8e3a0000-0000-4000-8000-000000000003', '8e3a0000-0000-4000-8000-000000000001',
  gen_random_uuid(), 'technical', 'qa-fixture', 'Older case',
  now() - interval '1 day', now() - interval '1 day'
);

-- The update trigger uses the transaction timestamp. Deterministic IDs keep
-- the target beyond the first history page even after status changes.
insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject
)
select ('8e3a0000-0000-4000-8000-' || lpad((entry + 100)::text, 12, '0'))::uuid,
  '8e3a0000-0000-4000-8000-000000000001', gen_random_uuid(), 'technical', 'qa-fixture', 'Newer case ' || entry
from generate_series(1, 26) entry;

insert into cosign_private.staff_accounts (user_id)
values ('8e3a0000-0000-4000-8000-000000000004');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('8e3a0000-0000-4000-8000-000000000004', 'support_tickets:review');
insert into cosign_private.staff_support_ticket_assignments (ticket_id, staff_user_id, assigned_by_user_id)
values ('8e3a0000-0000-4000-8000-000000000003', '8e3a0000-0000-4000-8000-000000000004',
  '8e3a0000-0000-4000-8000-000000000004');

do $$
begin
  if has_function_privilege('anon', 'public.get_my_support_ticket(uuid)', 'execute') then
    raise exception 'anonymous support case lookup is available';
  end if;
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub', '8e3a0000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.aal', 'aal1', true);
do $$
declare
  v_older_case constant uuid := '8e3a0000-0000-4000-8000-000000000003';
begin
  if exists (select from public.list_my_support_tickets() where ticket_id = v_older_case)
      or not exists (select from public.get_my_support_ticket(v_older_case)
        where ticket_id = v_older_case and subject = 'Older case' and status = 'open' and version = 1) then
    raise exception 'the requester could not open the exact older case';
  end if;

  perform * from public.transition_support_ticket_owner_review(
    v_older_case, 1, 'requested', '8e3a0000-0000-4000-8000-000000000201'
  );
end;
$$;

select set_config('request.jwt.claim.sub', '8e3a0000-0000-4000-8000-000000000004', true);
select set_config('request.jwt.claim.aal', 'aal2', true);
do $$
declare
  v_older_case constant uuid := '8e3a0000-0000-4000-8000-000000000003';
  v_transition record;
begin
  -- The assigned reviewer can update the case through the Staff RPC.
  -- The requester lookup must still give that account no rows.
  if exists (select from public.get_my_support_ticket(v_older_case)) then
    raise exception 'assigned AAL2 staff used the requester case lookup';
  end if;
  select * into strict v_transition from public.transition_support_ticket(
    v_older_case, 2, 'awaiting_user', '8e3a0000-0000-4000-8000-000000000202'
  );
  if v_transition.status <> 'awaiting_user' or v_transition.version <> 3 then
    raise exception 'the assigned reviewer did not update the case to the expected revision';
  end if;
  perform * from public.transition_support_ticket_owner_review(
    v_older_case, 3, 'reviewed', '8e3a0000-0000-4000-8000-000000000203'
  );
end;
$$;

select set_config('request.jwt.claim.sub', '8e3a0000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.aal', 'aal1', true);
do $$
declare
  v_older_case constant uuid := '8e3a0000-0000-4000-8000-000000000003';
  v_case record;
  v_review record;
begin
  select * into strict v_case from public.get_my_support_ticket(v_older_case);
  select * into strict v_review from public.list_support_ticket_owner_review_states(array[v_older_case]);
  if exists (select from public.list_my_support_tickets() where ticket_id = v_older_case)
      or v_case.version is distinct from 4 or v_case.status is distinct from 'awaiting_user'
      or v_case.subject is distinct from 'Older case' or v_case.updated_at is distinct from now()
      or v_case.created_at is distinct from now() - interval '1 day'
      or v_review.ticket_id is distinct from v_older_case or v_review.owner_review_state is distinct from 'reviewed'
      or v_review.version is distinct from v_case.version or v_review.updated_at is distinct from v_case.updated_at then
    raise exception 'exact lookup or requester review metadata did not match the latest older case revision';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '8e3a0000-0000-4000-8000-000000000002', true);
do $$
begin
  if exists (select from public.get_my_support_ticket('8e3a0000-0000-4000-8000-000000000003')) then
    raise exception 'unrelated account read the exact private support case';
  end if;
end;
$$;

rollback;
select 'requester_support_ticket_lookup PASS' as result;

-- Unresolved private support cases block account-deletion confirmation and
-- worker readiness; newly opened cases remain possible during the grace
-- period, and cannot race into an account after erasure begins. This fixture
-- runs only in the disposable local PostgreSQL migration suite and rolls back.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, confirmed_at,
  email_confirmed_at, last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009921',
  'deletion-support-hold@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  pg_catalog.now(), '[]'::jsonb, '{}'::jsonb, '{}'::jsonb, null, null, null
);
insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, confirmed_at,
  email_confirmed_at, last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009926',
  'deletion-review-staff@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  pg_catalog.now(), '[]'::jsonb, '{}'::jsonb, '{}'::jsonb, null, null, null
);

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009921', true
);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009921","role":"authenticated"}',
  true
);
insert into cosign_private.staff_accounts (user_id)
values ('00000000-0000-0000-0000-000000009926');
insert into cosign_private.staff_capabilities (user_id, capability)
values
  ('00000000-0000-0000-0000-000000009926', 'account_deletion:review'),
  ('00000000-0000-0000-0000-000000009926', 'product_analytics:read');
set local role authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009921';
  v_request constant uuid := '00000000-0000-0000-0000-000000009922';
  v_ticket uuid;
  v_status jsonb;
  v_now bigint := pg_catalog.floor(
    pg_catalog.date_part('epoch', pg_catalog.clock_timestamp())
  )::bigint;
  v_blocked boolean := false;
begin
  select ticket_id into v_ticket
    from public.create_support_ticket(
      '00000000-0000-0000-0000-000000009923', 'account',
      'Deletion request question',
      'I need help understanding my account deletion request.', 'iOS QA'
    );
  perform pg_catalog.set_config('cosign.test.deletion_support_ticket', v_ticket::text, true);

  v_status := public.get_my_account_deletion_status();
  if v_status #>> '{preflight,unresolved_support_ticket_count}' <> '1'
      or v_status #>> '{preflight,eligible}' <> 'false' then
    raise exception 'open support case was not exposed as a deletion blocker';
  end if;

  v_status := public.request_my_account_deletion(v_request);
  if v_status #>> '{request,status}' <> 'requested' then
    raise exception 'support-case hold prevented a non-destructive request';
  end if;

  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now
    ))
  )::text, true);
  begin
    perform public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  exception when others then
    if sqlerrm = 'account_deletion_preflight_blocked' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'open support case did not block deletion confirmation';
  end if;

  v_status := public.get_my_account_deletion_status();
  if v_status #>> '{request,status}' <> 'requested' then
    raise exception 'blocked confirmation changed the request status';
  end if;
end;
$$;

reset role;
update cosign_private.support_tickets
  set status = 'resolved'
  where id = current_setting('cosign.test.deletion_support_ticket')::uuid;

set local role authenticated;
do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009921';
  v_request constant uuid := '00000000-0000-0000-0000-000000009922';
  v_status jsonb;
  v_second_ticket uuid;
  v_review record;
begin
  v_status := public.get_my_account_deletion_status();
  if v_status #>> '{preflight,unresolved_support_ticket_count}' <> '0'
      or v_status #>> '{preflight,eligible}' <> 'true' then
    raise exception 'resolved support case continued to block deletion';
  end if;

  v_status := public.confirm_my_account_deletion(v_request, 'DELETE MY COSIGN ACCOUNT');
  if v_status #>> '{request,status}' <> 'confirmed_pending_review' then
    raise exception 'clear-preflight deletion request did not remain review-only';
  end if;

  -- New support cases stay available through the cancellation period. The
  -- worker must see them in its preflight before it can enter deletion.
  select ticket_id into v_second_ticket
    from public.create_support_ticket(
      '00000000-0000-0000-0000-000000009924', 'technical',
      'Follow-up before deletion',
      'Please keep this support case available during the cancellation period.', 'iOS QA'
    );
  perform pg_catalog.set_config('cosign.test.deletion_support_ticket_second', v_second_ticket::text, true);
  v_status := public.get_my_account_deletion_status();
  if v_status #>> '{preflight,unresolved_support_ticket_count}' <> '1'
      or v_status #>> '{preflight,eligible}' <> 'false' then
    raise exception 'grace-period support case did not block worker preflight';
  end if;

  -- The read-only staff queue must expose the same current hold without
  -- returning owner identity or support-message content.
  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009926', true
  );
  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal2', true);
  select * into v_review
    from public.list_account_deletion_review_queue(null, null, 26)
    where request_id = v_request;
  if not found or v_review.unresolved_support_ticket_count <> 1
      or v_review.eligible is true
      or v_review.request_id <> v_request then
    raise exception 'staff review queue omitted the current support-case hold';
  end if;

  perform pg_catalog.set_config(
    'request.jwt.claim.sub', v_owner::text, true
  );
  perform pg_catalog.set_config('request.jwt.claim.aal', 'aal1', true);
end;
$$;

reset role;
-- Simulate the worker's processing claim without enabling the worker or
-- touching Storage/Auth. The row state is transaction-local and rolls back.
update cosign_private.account_deletion_requests
  set status = 'processing',
      confirmed_at = pg_catalog.now() - interval '31 days',
      scheduled_at = pg_catalog.now() - interval '2 days',
      cancellation_deadline_at = pg_catalog.now() - interval '1 day',
      deletion_started_at = pg_catalog.now(),
      worker_lease_until = pg_catalog.now() + interval '5 minutes'
  where request_id = '00000000-0000-0000-0000-000000009922';

reset role;
update cosign_private.support_tickets
  set status = 'resolved'
  where id = current_setting('cosign.test.deletion_support_ticket_second')::uuid;

do $$
declare
  v_first_ticket uuid := current_setting('cosign.test.deletion_support_ticket')::uuid;
  v_blocked boolean;
begin
  -- Resolution is allowed after processing starts so the operational case
  -- can finish; reopening it is rejected.
  v_blocked := false;
  begin
    update cosign_private.support_tickets
      set status = 'open'
      where id = v_first_ticket;
  exception when others then
    if sqlerrm = 'support_ticket_account_deletion_processing' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'a resolved case reopened after erasure processing began';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009921';
  v_blocked boolean := false;
begin
  v_blocked := false;
  begin
    perform * from public.create_support_ticket(
      '00000000-0000-0000-0000-000000009925', 'technical',
      'New case after processing',
      'A support case cannot be introduced after erasure processing begins.', 'iOS QA'
    );
  exception when others then
    if sqlerrm = 'support_ticket_account_deletion_processing' then
      v_blocked := true;
    else
      raise;
    end if;
  end;
  if not v_blocked then
    raise exception 'new unresolved support case was created after processing began';
  end if;

  if v_owner <> auth.uid() then
    raise exception 'support-case fixture lost its authenticated owner context';
  end if;
end;
$$;

reset role;
rollback;

select 'account_deletion_support_ticket_hold PASS' as result;

-- Disposable regression for the unresolved cancellation-period gate.
-- Even if worker switches are toggled inside this rolled-back fixture, the
-- pending owner decision must prevent a request with no deadline from moving.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, confirmed_at,
  last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009901', 'deletion-schedule@example.test',
  'secret-password-hash', pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  pg_catalog.now(), '[]'::jsonb, '{}'::jsonb, '{}'::jsonb, null, null, null
);

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at,
  cancellation_deadline_at, confirmation_version
) values (
  '00000000-0000-0000-0000-000000009902',
  '00000000-0000-0000-0000-000000009901', 'confirmed_pending_review',
  pg_catalog.now(), pg_catalog.now(), null, 'disposable-regression'
);

-- Remove unrelated policy holds only inside this transaction, leaving the
-- duration decision pending. The global worker switches also remain off in
-- real configurations; enabling them here proves the duration gate is enough.
update cosign_private.account_lifecycle_policy_gates
  set disposition = 'not_applicable',
      reviewer_reference = 'disposable account-deletion scheduler regression',
      approved_at = pg_catalog.now()
  where gate_key <> 'deletion_cancellation_duration';
update cosign_private.account_lifecycle_policy_gates
  set disposition = 'pending', approved_at = null,
      reviewer_reference = 'Owner has not selected a duration'
  where gate_key = 'deletion_cancellation_duration';
update cosign_private.account_lifecycle_policy_control
  set deletion_execution_enabled = true,
      deletion_worker_ready = true,
      deletion_erasure_ready = true,
      policy_version = 'disposable-account-deletion-regression';

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if public.schedule_ready_account_deletions() <> 0 then
    raise exception 'pending duration gate allowed the deletion scheduler to advance work';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.request_id = '00000000-0000-0000-0000-000000009902'
      and request.status = 'confirmed_pending_review'
      and request.cancellation_deadline_at is null
      and request.scheduled_at is null
  ) then
    raise exception 'scheduler changed the reversible, deadline-free request';
  end if;
end;
$$;

rollback;

select 'account_deletion_schedule PASS' as result;

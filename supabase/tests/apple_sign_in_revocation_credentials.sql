-- Synthetic OAuth identities and ciphertext-shaped test data only. No Auth
-- administrator calls, Apple calls, or Storage operations are performed.
begin;
set local timezone = 'UTC';

insert into auth.users (id) values
  ('d8100000-0000-4000-8000-000000000001'), ('d8100000-0000-4000-8000-000000000002'),
  ('d8100000-0000-4000-8000-000000000003'), ('d8100000-0000-4000-8000-000000000004'),
  ('d8100000-0000-4000-8000-000000000005');
insert into auth.identities (provider_id, user_id, provider) values
  ('native-apple-one', 'd8100000-0000-4000-8000-000000000001', 'apple'),
  ('native-apple-two', 'd8100000-0000-4000-8000-000000000002', 'apple'),
  ('native-apple-four', 'd8100000-0000-4000-8000-000000000004', 'apple'),
  ('google-only-five', 'd8100000-0000-4000-8000-000000000005', 'google');

do $$
declare
  v_rpc text;
begin
  foreach v_rpc in array array[
    'public.store_apple_sign_in_revocation_credential(uuid,text,uuid,text)',
    'public.get_claimed_account_deletion_apple_revocation(uuid,uuid,uuid)',
    'public.complete_claimed_account_deletion_apple_revocation(uuid,uuid,uuid,uuid)'
  ] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
        or has_function_privilege('authenticated', v_rpc, 'execute')
        or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Apple revocation RPC grants changed for %', v_rpc;
    end if;
  end loop;
  if has_table_privilege('service_role', 'cosign_private.apple_sign_in_revocation_credentials', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.apple_sign_in_revocation_credentials', 'select,insert,update,delete')
      or has_table_privilege('anon', 'cosign_private.apple_sign_in_revocation_credentials', 'select,insert,update,delete')
      or not exists (select 1 from pg_catalog.pg_constraint
        where conrelid = 'cosign_private.apple_sign_in_revocation_credentials'::regclass
          and confrelid = 'auth.users'::regclass and confdeltype = 'c') then
    raise exception 'Apple credential table exposed direct access or lost its Auth cascade';
  end if;
end;
$$;

select set_config('request.jwt.claim.role', '', true);
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role service_role;
do $$
declare
  v_owner constant uuid := 'd8100000-0000-4000-8000-000000000001';
  v_other constant uuid := 'd8100000-0000-4000-8000-000000000002';
  v_generation constant uuid := 'd8300000-0000-4000-8000-000000000001';
  v_replacement constant uuid := 'd8300000-0000-4000-8000-000000000002';
  v_token text := 'v1.' || repeat('a', 16) || '.' || repeat('b', 24);
  v_other_token text := 'v1.' || repeat('a', 16) || '.' || repeat('c', 5483);
  v_invalid text;
begin
  begin
    perform public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_generation, v_token);
    raise exception 'ordinary Auth claim could write the Apple credential';
  exception when insufficient_privilege then
    if sqlerrm <> 'apple_revocation_service_required' then raise; end if;
  end;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  foreach v_invalid in array array['', 'native-apple-one ', 'non-ASCII-é', repeat('a', 513)] loop
    begin
      perform public.store_apple_sign_in_revocation_credential(v_owner, v_invalid, v_generation, v_token);
      raise exception 'malformed Apple subject was accepted';
    exception when invalid_parameter_value then
      if sqlerrm <> 'invalid_apple_revocation_credential' then raise; end if;
    end;
  end loop;
  foreach v_invalid in array array['ordinary-refresh-token', 'v1.short.' || repeat('a', 40),
    'v1.' || repeat('a', 16) || '.' || repeat('a', 6000)] loop
    begin
      perform public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_generation, v_invalid);
      raise exception 'malformed credential envelope was accepted';
    exception when invalid_parameter_value then
      if sqlerrm <> 'invalid_apple_revocation_credential' then raise; end if;
    end;
  end loop;
  foreach v_invalid in array array['native-apple-two', 'NATIVE-APPLE-ONE', 'google-only-five'] loop
    begin
      perform public.store_apple_sign_in_revocation_credential(v_owner, v_invalid, v_generation, v_token);
      raise exception 'Apple credential linked to the wrong platform, subject, or owner';
    exception when insufficient_privilege then
      if sqlerrm <> 'apple_revocation_identity_unavailable' then raise; end if;
    end;
  end loop;
  begin
    perform public.store_apple_sign_in_revocation_credential(
      'd8100000-0000-4000-8000-000000000005', 'google-only-five', v_generation, v_token
    );
    raise exception 'an exact Google identity was accepted as Apple';
  exception when insufficient_privilege then
    if sqlerrm <> 'apple_revocation_identity_unavailable' then raise; end if;
  end;
  if public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_generation, v_token) is distinct from true then
    raise exception 'verified Apple credential could not be stored';
  end if;
  if public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_generation, v_token) is distinct from true
      or public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_generation, v_other_token) is distinct from false then
    raise exception 'exact replay was rejected or the existing generation could change';
  end if;
  if public.store_apple_sign_in_revocation_credential(v_owner, 'native-apple-one', v_replacement, v_other_token) is distinct from true
      or public.store_apple_sign_in_revocation_credential(
        v_other, 'native-apple-two', 'd8300000-0000-4000-8000-000000000003', v_token
      ) is distinct from true then
    raise exception 'credential rotation or separate owner storage failed';
  end if;
end;
$$;
reset role;

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at, scheduled_at,
  cancellation_deadline_at, cancellation_policy_version, cancellation_days,
  deletion_started_at, worker_lease_until, erasure_phase, worker_lease_token,
  storage_cleanup_completed_at
)
select fixture.request_id, fixture.owner_user_id, case when fixture.lease_token is null then 'scheduled' else 'processing' end,
  now() - interval '40 days', now() - interval '40 days', now() - interval '9 days',
  now() - interval '10 days', 'local-apple-revocation-fixture', 30,
  case when fixture.lease_token is not null then now() - interval '1 hour' end,
  now() + fixture.lease_window, fixture.phase, fixture.lease_token,
  case when fixture.phase = 'relational' then now() - interval '1 minute' end
from (values
  ('d8200000-0000-4000-8000-000000000001'::uuid, 'd8100000-0000-4000-8000-000000000001'::uuid,
    'd8400000-0000-4000-8000-000000000001'::uuid, interval '10 minutes', 'storage'),
  ('d8200000-0000-4000-8000-000000000002', 'd8100000-0000-4000-8000-000000000002',
    'd8400000-0000-4000-8000-000000000002', interval '10 minutes', 'relational'),
  ('d8200000-0000-4000-8000-000000000003', 'd8100000-0000-4000-8000-000000000003',
    'd8400000-0000-4000-8000-000000000003', interval '10 minutes', 'storage'),
  ('d8200000-0000-4000-8000-000000000004', 'd8100000-0000-4000-8000-000000000004',
    null, null, 'storage'),
  ('d8200000-0000-4000-8000-000000000005', 'd8100000-0000-4000-8000-000000000005',
    'd8400000-0000-4000-8000-000000000005', interval '-1 minute', 'storage')
) fixture(request_id, owner_user_id, lease_token, lease_window, phase);

set local role service_role;
do $$
declare
  v_owner constant uuid := 'd8100000-0000-4000-8000-000000000001';
  v_request constant uuid := 'd8200000-0000-4000-8000-000000000001';
  v_lease constant uuid := 'd8400000-0000-4000-8000-000000000001';
  v_candidate record;
begin
  if public.claim_account_deletion_erasure_work() is not null then
    raise exception 'migration enabled account-deletion execution';
  end if;
  begin
    perform public.get_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner);
    raise exception 'worker could reveal encrypted credentials before policy approval';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'account_deletion_policy_not_approved' then raise; end if;
  end;
  for v_candidate in select * from (values
    (v_owner, 'native-apple-one'),
    ('d8100000-0000-4000-8000-000000000004'::uuid, 'native-apple-four')
  ) candidate(owner_id, subject) loop
    begin
      perform public.store_apple_sign_in_revocation_credential(v_candidate.owner_id, v_candidate.subject,
        'd8300000-0000-4000-8000-000000000004', 'v1.' || repeat('a', 16) || '.' || repeat('d', 24));
      raise exception 'credential accepted after scheduling or processing started';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'apple_revocation_account_deletion_in_progress' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

-- Approve only the rollback transaction's synthetic worker policy.
update cosign_private.account_lifecycle_policy_gates
set disposition = case when gate_key = 'deletion_cancellation_duration' then 'approved' else 'not_applicable' end,
  reviewer_reference = 'rollback-only fixture', approved_at = now(), approved_by_user_id = null;
update cosign_private.account_lifecycle_policy_control
set policy_version = 'local-apple-revocation-fixture', deletion_cancellation_days = 30,
  deletion_execution_enabled = true, deletion_worker_ready = true, deletion_erasure_ready = true
where singleton;

set local role service_role;
do $$
declare
  v_owner constant uuid := 'd8100000-0000-4000-8000-000000000001';
  v_other constant uuid := 'd8100000-0000-4000-8000-000000000002';
  v_request constant uuid := 'd8200000-0000-4000-8000-000000000001';
  v_lease constant uuid := 'd8400000-0000-4000-8000-000000000001';
  v_latest constant uuid := 'd8300000-0000-4000-8000-000000000002';
  v_result jsonb;
  v_candidate record;
begin
  v_result := public.get_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner);
  if v_result is distinct from pg_catalog.jsonb_build_object(
      'credential_id', v_latest, 'apple_subject', 'native-apple-one',
      'encrypted_refresh_token', 'v1.' || repeat('a', 16) || '.' || repeat('c', 5483)
    ) then
    raise exception 'leased read did not return exactly the latest saved credential';
  end if;
  for v_candidate in select * from (values
    (v_request, v_lease, v_other),
    (v_request, 'd8400000-0000-4000-8000-000000000002'::uuid, v_owner),
    ('d8200000-0000-4000-8000-000000000005', 'd8400000-0000-4000-8000-000000000005',
      'd8100000-0000-4000-8000-000000000005')
  ) candidate(request_id, lease, owner_id) loop
    begin
      perform public.get_claimed_account_deletion_apple_revocation(v_candidate.request_id, v_candidate.lease, v_candidate.owner_id);
      raise exception 'expired/cross-owner lease received a read result';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'account_deletion_worker_lease_lost' then raise; end if;
    end;
    begin
      perform public.complete_claimed_account_deletion_apple_revocation(
        v_candidate.request_id, v_candidate.lease, v_candidate.owner_id, v_latest);
      raise exception 'expired/cross-owner lease received a write result';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'account_deletion_worker_lease_lost' then raise; end if;
    end;
  end loop;

  begin
    perform 1 from public.list_account_deletion_storage_work(v_request, v_lease);
    raise exception 'legacy worker could list Storage with provider revocation pending';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'account_deletion_apple_revocation_pending' then raise; end if;
  end;
  begin
    perform public.finish_account_deletion_storage_phase(v_request, v_lease);
    raise exception 'legacy worker could leave Storage with provider revocation pending';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'account_deletion_apple_revocation_pending' then raise; end if;
  end;
  begin
    perform public.prepare_account_deletion_relational_erasure(
      'd8200000-0000-4000-8000-000000000002', 'd8400000-0000-4000-8000-000000000002', v_other
    );
    raise exception 'legacy worker could begin relational cleanup with provider revocation pending';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'account_deletion_apple_revocation_pending' then raise; end if;
  end;

  if public.complete_claimed_account_deletion_apple_revocation(
      v_request, v_lease, v_owner, 'd8300000-0000-4000-8000-000000000001'
    ) is distinct from false
      or public.get_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner) is distinct from v_result then
    raise exception 'stale generation cleared the newly stored credential';
  end if;
  if public.complete_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner, v_latest) is distinct from true then
    raise exception 'exact provider completion was rejected';
  end if;
  if public.get_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner) is not null
      or public.complete_claimed_account_deletion_apple_revocation(v_request, v_lease, v_owner, v_latest) is distinct from false then
    raise exception 'provider completion could not settle safely after a lost response';
  end if;
  if public.finish_account_deletion_storage_phase(v_request, v_lease) is distinct from true then
    raise exception 'Storage could not finish after the provider credential was retired';
  end if;
  if public.get_claimed_account_deletion_apple_revocation(
      'd8200000-0000-4000-8000-000000000002', 'd8400000-0000-4000-8000-000000000002', v_other
    ) ->> 'apple_subject' is distinct from 'native-apple-two' then
    raise exception 'provider completion changed another owner''s credential';
  end if;
  if public.get_claimed_account_deletion_apple_revocation(
      'd8200000-0000-4000-8000-000000000003', 'd8400000-0000-4000-8000-000000000003',
      'd8100000-0000-4000-8000-000000000003'
    ) is not null or public.finish_account_deletion_storage_phase(
      'd8200000-0000-4000-8000-000000000003', 'd8400000-0000-4000-8000-000000000003'
    ) is distinct from true then
    raise exception 'existing account without a saved provider credential could not proceed';
  end if;
end;
$$;
reset role;

rollback;
select 'apple_sign_in_revocation_credentials PASS' as result;

-- Run after 20261102000800_brand_contract_countersign.sql against the empty,
-- disposable database assembled by test-campaign-migrations.sh.
-- The policy below is synthetic and exists only in that disposable database.

do $$
begin
  if (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'deal_contract_legal_policies') is not true
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_legal_policies', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_lifecycle_config', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_lifecycle_artifacts', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_signature_evidence', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_brand_signature_evidence', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_lifecycle_events', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_contract_lifecycle_requests', 'select,insert,update,delete')
      or has_function_privilege('anon',
        'public.get_deal_contract_lifecycle_status(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_deal_contract_lifecycle_status(uuid)', 'execute')
      or has_function_privilege('anon',
        'public.send_deal_contract_for_creator_review(uuid,integer,text,text,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.send_deal_contract_for_creator_review(uuid,integer,text,text,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.send_and_sign_deal_contract_for_creator_review(uuid,integer,text,text,text,text,boolean,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.send_and_sign_deal_contract_for_creator_review(uuid,integer,text,text,text,text,boolean,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.mark_creator_deal_contract_reviewed(uuid,integer,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.mark_creator_deal_contract_reviewed(uuid,integer,text,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.sign_current_deal_contract(uuid,integer,text,text,text,text,text,boolean,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.sign_current_deal_contract(uuid,integer,text,text,text,text,text,boolean,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.start_signed_deal(uuid,integer,text,public.cosign_deal_stage,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.start_signed_deal(uuid,integer,text,public.cosign_deal_stage,uuid)', 'execute') then
    raise exception 'contract lifecycle RLS, direct access, or RPC grants are wrong';
  end if;
  if exists (select 1 from cosign_private.deal_contract_legal_policies)
      or exists (select 1 from cosign_private.deal_contract_lifecycle_config) then
    raise exception 'migration unexpectedly installed or enabled legal policy';
  end if;
end;
$$;

select set_config('cosign.test.contract_lifecycle_deal', (
  select deal.id::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), false);

-- Direct state edits cannot invent a signature or bypass signed_pre_start.
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  begin
    update public.contract_versions set state = 'signed',
      signed_at = pg_catalog.clock_timestamp()
      where deal_id = v_deal
        and version = (select current_contract_version from public.deals where id = v_deal);
    raise exception 'unsigned contract was marked signed directly';
  exception when sqlstate '55000' then
    if sqlerrm <> 'invalid_contract_lifecycle_transition' then raise; end if;
  end;
  begin
    update public.deals set stage = 'signed_pre_start' where id = v_deal;
    raise exception 'deal was started without a current signature';
  exception when sqlstate '55000' then
    if sqlerrm <> 'signed_pre_start_requires_current_creator_signature' then raise; end if;
  end;
end;
$$;

-- Brand sees draft terms. Creator cannot read the draft or send it.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  s record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not found or s.lifecycle_enabled or s.can_send
      or s.blocker_code <> 'legal_approval_required'
      or s.commercial_terms is null or s.terms_sha256 is null
      or s.legal_template is not null then
    raise exception 'Brand draft status did not fail closed';
  end if;
  begin
    perform * from public.send_and_sign_deal_contract_for_creator_review(
      d, s.contract_version, 'test-contract-policy-v1', s.terms_sha256,
      'typed_name', 'Brand Test 26', true,
      'f3000000-0000-0000-0000-000000000001'
    );
    raise exception 'Brand sent a draft without legal approval';
  exception when sqlstate '55000' then
    if sqlerrm <> 'contract_lifecycle_legal_approval_required' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare
  s record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not found or s.commercial_terms is not null or s.terms_sha256 is not null
      or s.can_send or s.legal_template is not null then
    raise exception 'Creator read an unsent Brand draft';
  end if;
  begin
    perform * from public.send_and_sign_deal_contract_for_creator_review(
      d, s.contract_version, 'test-contract-policy-v1', pg_catalog.repeat('0', 64),
      'typed_name', 'Brand Test 26', true,
      'f3000000-0000-0000-0000-000000000002'
    );
    raise exception 'Creator sent the Brand contract';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- This accepted application starts with campaign terms only. Add a valid draft
-- schedule through the existing Brand contract operation before testing send.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
  current_version integer := (
    select deal.current_contract_version from public.deals deal where deal.id = d
  );
  saved record;
begin
  select * into saved from public.save_brand_contract_draft_terms(
    d, current_version, 'f3000000-0000-0000-0000-000000000008', 'weekly', ''
  );
  if saved.contract_version <> current_version + 1
      or saved.contract_state <> 'draft_generated'
      or saved.payment_schedule <> 'weekly' then
    raise exception 'Brand did not prepare a sendable current draft';
  end if;
end;
$$;
reset role;

-- Install test-only content in this disposable database. No migration seed or
-- hosted policy/configuration is created.
set role service_role;
insert into cosign_private.deal_contract_legal_policies (
  policy_version, legal_template_version, legal_template,
  legal_template_sha256, consent_statement, consent_statement_sha256,
  signature_kind, retention_policy_version, legal_review_reference,
  approved_by_user_id, approved_at
) values (
  'test-contract-policy-v1', 'test-legal-template-v1',
  'TEST ONLY: synthetic agreement text for disposable database verification.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: synthetic agreement text for disposable database verification.', 'UTF8'
  )), 'hex'),
  'TEST ONLY: I agree to sign this synthetic contract.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: I agree to sign this synthetic contract.', 'UTF8'
  )), 'hex'),
  'typed_name', 'test-retention-v1', 'DISPOSABLE DATABASE TEST ONLY',
  '00000000-0000-0000-0000-000000000026', pg_catalog.clock_timestamp()
);
insert into cosign_private.deal_contract_lifecycle_config (
  singleton, enabled, active_policy_version
) values (true, true, 'test-contract-policy-v1');
reset role;

-- Brand send uses the exact current draft hash/version and returns the same
-- result on retry. A stale version or changed payload is rejected.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  s record;
  sent record;
  retried record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not s.lifecycle_enabled or not s.can_send
      or s.signing_policy_version <> 'test-contract-policy-v1'
      or s.terms_sha256 is null then
    raise exception 'approved policy did not enable Brand send';
  end if;
  begin
    perform * from public.send_and_sign_deal_contract_for_creator_review(
      d, s.contract_version - 1, 'test-contract-policy-v1', s.terms_sha256,
      'typed_name', 'Brand Test 26', true,
      'f3000000-0000-0000-0000-000000000003'
    );
    raise exception 'Brand sent a stale contract version';
  exception when serialization_failure then
    if sqlerrm <> 'deal_contract_version_changed' then raise; end if;
  end;
  select * into sent from public.send_and_sign_deal_contract_for_creator_review(
    d, s.contract_version, 'test-contract-policy-v1', s.terms_sha256,
    'typed_name', 'Brand Test 26', true,
    'f3000000-0000-0000-0000-000000000001'
  );
  select * into retried from public.send_and_sign_deal_contract_for_creator_review(
    d, s.contract_version, 'test-contract-policy-v1', s.terms_sha256,
    'typed_name', 'Brand Test 26', true,
    'f3000000-0000-0000-0000-000000000001'
  );
  if sent.contract_state <> 'sent' or retried.contract_state <> 'sent' then
    raise exception 'Brand send or exact retry failed';
  end if;
  begin
    perform * from public.send_and_sign_deal_contract_for_creator_review(
      d, s.contract_version, 'test-contract-policy-v1', pg_catalog.repeat('0', 64),
      'typed_name', 'Different Brand Name', true,
      'f3000000-0000-0000-0000-000000000001'
    );
    raise exception 'changed payload reused the send request ID';
  exception when unique_violation then
    if sqlerrm <> 'deal_contract_lifecycle_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;
do $$
declare
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  if (select count(*) from cosign_private.deal_contract_lifecycle_events
      where deal_id = d and event_type = 'contract_sent') <> 1
      or (select count(*) from cosign_private.deal_contract_brand_signature_evidence
        where deal_id = d
          and signer_user_id = '00000000-0000-0000-0000-000000000026') <> 1
      or (select count(*) from cosign_private.deal_contract_lifecycle_events
        where deal_id = d and event_type = 'brand_signed') <> 1 then
    raise exception 'Brand send retry wrote duplicate lifecycle events';
  end if;
end;
$$;

-- New sends use the current policy, but an already-sent contract remains bound
-- to its immutable approved policy version for review, signature, and start.
set role service_role;
insert into cosign_private.deal_contract_legal_policies (
  policy_version, legal_template_version, legal_template,
  legal_template_sha256, consent_statement, consent_statement_sha256,
  signature_kind, retention_policy_version, legal_review_reference,
  approved_by_user_id, approved_at
) values (
  'test-contract-policy-v2', 'test-legal-template-v2',
  'TEST ONLY: next synthetic agreement text for a disposable database.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: next synthetic agreement text for a disposable database.', 'UTF8'
  )), 'hex'),
  'TEST ONLY: I agree to sign the next synthetic contract.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: I agree to sign the next synthetic contract.', 'UTF8'
  )), 'hex'),
  'typed_name', 'test-retention-v2', 'DISPOSABLE DATABASE TEST ONLY',
  '00000000-0000-0000-0000-000000000026', pg_catalog.clock_timestamp()
);
update cosign_private.deal_contract_lifecycle_config
  set active_policy_version = 'test-contract-policy-v2',
      updated_at = pg_catalog.clock_timestamp()
  where singleton;
reset role;

-- A dispute blocks review. After it is cleared, the Creator reviews, signs,
-- and receives signed_pre_start for the exact immutable version.
update public.deals set stage = 'brand_dispute'
  where id = current_setting('cosign.test.contract_lifecycle_deal')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare
  s record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if s.can_review or s.can_sign
      or s.blocker_code <> 'lifecycle_transition_unavailable' then
    raise exception 'disputed contract remained actionable';
  end if;
  begin
    perform * from public.mark_creator_deal_contract_reviewed(
      d, s.contract_version, 'test-contract-policy-v1',
      'f3000000-0000-0000-0000-000000000004'
    );
    raise exception 'Creator reviewed a disputed contract';
  exception when serialization_failure then
    if sqlerrm <> 'deal_contract_version_changed' then raise; end if;
  end;
end;
$$;
reset role;
update public.deals set stage = 'contract_pending'
  where id = current_setting('cosign.test.contract_lifecycle_deal')::uuid;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare
  s record;
  review record;
  review_retry record;
  signed record;
  signed_retry record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not s.can_review or not s.lifecycle_enabled
      or s.signing_policy_version <> 'test-contract-policy-v1'
      or s.commercial_terms is null or s.legal_template is null
      or s.legal_template_sha256 is null
      or s.signing_policy_version <> 'test-contract-policy-v1' then
    raise exception 'Creator did not receive the sent contract';
  end if;
  select * into review from public.mark_creator_deal_contract_reviewed(
    d, s.contract_version, 'test-contract-policy-v1',
    'f3000000-0000-0000-0000-000000000005'
  );
  select * into review_retry from public.mark_creator_deal_contract_reviewed(
    d, s.contract_version, 'test-contract-policy-v1',
    'f3000000-0000-0000-0000-000000000005'
  );
  if review.contract_state <> 'creator_review'
      or review_retry.contract_state <> 'creator_review' then
    raise exception 'Creator review or exact retry failed';
  end if;

  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not s.can_sign or s.signature_kind <> 'typed_name'
      or s.consent_statement is null then
    raise exception 'Creator signature action lacks approved policy data';
  end if;
  select * into signed from public.sign_current_deal_contract(
    d, s.contract_version, s.signing_policy_version, s.terms_sha256,
    s.legal_template_sha256, 'typed_name', 'Creator Test 91', true,
    'f3000000-0000-0000-0000-000000000006'
  );
  select * into signed_retry from public.sign_current_deal_contract(
    d, s.contract_version, s.signing_policy_version, s.terms_sha256,
    s.legal_template_sha256, 'typed_name', 'Creator Test 91', true,
    'f3000000-0000-0000-0000-000000000006'
  );
  if signed.contract_state <> 'signed'
      or signed.deal_stage <> 'signed_pre_start' or signed.signed_at is null
      or signed_retry.signed_at <> signed.signed_at
      or (select stage from public.deals where id = d) <> 'signed_pre_start' then
    raise exception 'Creator signature or exact retry failed';
  end if;
  begin
    perform * from public.sign_current_deal_contract(
      d, s.contract_version, s.signing_policy_version, s.terms_sha256,
      s.legal_template_sha256, 'typed_name', 'Changed signature', true,
      'f3000000-0000-0000-0000-000000000006'
    );
    raise exception 'changed signature reused the sign request ID';
  exception when unique_violation then
    if sqlerrm <> 'deal_contract_lifecycle_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;
do $$
declare
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  if (select count(*) from cosign_private.deal_contract_signature_evidence
      where deal_id = d) <> 1
      or (select count(*) from cosign_private.deal_contract_lifecycle_events
        where deal_id = d and event_type = 'creator_signed') <> 1 then
    raise exception 'Creator signature retry wrote duplicate evidence or events';
  end if;
end;
$$;

-- Either party may start a signed deal. Start is idempotent and creates no
-- payment obligation or provider claim.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  s record;
  started record;
  retried record;
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  select * into s from public.get_deal_contract_lifecycle_status(d);
  if not s.can_start or s.deal_stage <> 'signed_pre_start' then
    raise exception 'Brand could not start the signed deal';
  end if;
  select * into started from public.start_signed_deal(
    d, s.contract_version, s.signing_policy_version, 'signed_pre_start',
    'f3000000-0000-0000-0000-000000000007'
  );
  select * into retried from public.start_signed_deal(
    d, s.contract_version, s.signing_policy_version, 'signed_pre_start',
    'f3000000-0000-0000-0000-000000000007'
  );
  if started.deal_stage <> 'in_progress' or retried.deal_stage <> 'in_progress'
      or (select stage from public.deals where id = d) <> 'in_progress' then
    raise exception 'signed deal start, audit, or provider-neutral boundary failed';
  end if;
end;
$$;
reset role;
do $$
declare
  d uuid := current_setting('cosign.test.contract_lifecycle_deal')::uuid;
begin
  if (select count(*) from cosign_private.deal_contract_lifecycle_events
      where deal_id = d) <> 5
      or (select count(*) from public.audit_events where subject_id = d
        and action in (
          'brand_signed_and_sent_deal_contract', 'creator_reviewed_deal_contract',
          'creator_signed_current_deal_contract', 'deal_started_after_signed_contract'
        )) <> 4
      or exists (select 1 from public.deal_payment_obligations where deal_id = d) then
    raise exception 'lifecycle audit or provider-neutral boundary failed';
  end if;
end;
$$;

select 'deal_contract_lifecycle PASS' as result;


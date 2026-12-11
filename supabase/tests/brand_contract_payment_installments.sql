-- Run after the 20261104000700–20261104001000 payment schedule migrations
-- in the empty disposable database assembled by test-campaign-migrations.sh.
-- All users, campaign activity, and contracts below exist only in that DB.

set timezone = 'Pacific/Kiritimati';
select set_config(
  'cosign.test.utc_today',
  ((pg_catalog.clock_timestamp() at time zone 'UTC')::date)::text,
  false
);

do $$
begin
  if has_function_privilege('anon',
        'public.save_brand_contract_draft_payment_plan(uuid,integer,uuid,text,jsonb,text)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.save_brand_contract_draft_payment_plan(uuid,integer,uuid,text,jsonb,text)',
        'execute')
      or has_table_privilege('authenticated',
        'cosign_private.brand_contract_draft_payment_plan_requests', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.brand_contract_draft_payment_plan_requests', 'insert') then
    raise exception 'installment draft RPC grants are wrong';
  end if;
end;
$$;

-- Create an independent synthetic Creator/deal so this regression does not
-- reuse the lifecycle fixture that earlier tests send and countersign.
begin;
set constraints deals_current_contract_version_fk deferred;
insert into auth.users (id)
values ('00000000-0000-0000-0000-000000000100');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000100', 'creator',
  'installment_test_creator', 'Installment Test Creator',
  '00000000-0000-0000-0000-000000000100', pg_catalog.clock_timestamp()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000100',
  '10000000-0000-0000-0000-000000000100'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
)
select
  '96000000-0000-0000-0000-000000000100', source.campaign_id,
  source.campaign_version, '00000000-0000-0000-0000-000000000100',
  '10000000-0000-0000-0000-000000000100', 'accepted',
  'Disposable installment allocation fixture'
from public.deals source
where source.application_id = 'a9300000-0000-0000-0000-000000000091';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select
  '97000000-0000-0000-0000-000000000100', application.id,
  application.campaign_id, application.campaign_version,
  source.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'contract_pending', 1,
  '00000000-0000-0000-0000-000000000026'
from public.campaign_applications application
join public.deals source
  on source.application_id = 'a9300000-0000-0000-0000-000000000091'
where application.id = '96000000-0000-0000-0000-000000000100';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, created_by_user_id
) values (
  '97000000-0000-0000-0000-000000000100', 1, 'draft_generated',
  pg_catalog.jsonb_build_object(
    'flat_pay_minor', 10001,
    'currency_code', 'USD',
    'commission_terms', null,
    'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'weekly')
  ), '00000000-0000-0000-0000-000000000026'
);
commit;

-- Exercise approval and payment setup as an explicitly scoped Brand editor,
-- matching the permissions a workspace owner assigns to a reviewer.
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000102');
insert into public.brand_memberships (workspace_id, user_id, role)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000102', 'editor'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000100';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_edit_campaigns,
  can_review_applications, can_approve_deliverables, can_message_creators,
  can_view_budget, can_manage_spend, can_invite_members, updated_by_user_id
)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000102',
  true, false, false, true, false, true, true, false,
  '00000000-0000-0000-0000-000000000026'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000100';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000102',
  deal.campaign_id, '00000000-0000-0000-0000-000000000026'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000100';

-- Replace any campaign-seeded rows with two known work items. No submission or
-- approval is created; these rows only exercise payment-plan allocation.
delete from public.deal_deliverables
where deal_id = '97000000-0000-0000-0000-000000000100';
insert into public.deal_deliverables (
  id, deal_id, campaign_item_id, position, title
) values
  ('99000000-0000-0000-0000-000000000100',
   '97000000-0000-0000-0000-000000000100',
   '98000000-0000-0000-0000-000000000100', 1, 'First approved milestone'),
  ('99000000-0000-0000-0000-000000000101',
   '97000000-0000-0000-0000-000000000100',
   '98000000-0000-0000-0000-000000000101', 2, 'Second approved milestone');

select set_config('cosign.test.installment_deal',
  '97000000-0000-0000-0000-000000000100', false);
select set_config('cosign.test.installment_deliverable_one',
  '99000000-0000-0000-0000-000000000100', false);
select set_config('cosign.test.installment_deliverable_two',
  '99000000-0000-0000-0000-000000000101', false);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_item_one uuid := current_setting('cosign.test.installment_deliverable_one')::uuid;
  v_item_two uuid := current_setting('cosign.test.installment_deliverable_two')::uuid;
  v_terms jsonb;
  v_saved record;
  v_retry record;
  v_first_due date := current_setting('cosign.test.utc_today')::date + 7;
  v_plan jsonb;
  v_bad_plan jsonb;
begin
  v_plan := pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object(
      'sequence', 1, 'amount_minor', 5000,
      'due_on', pg_catalog.to_char(v_first_due, 'YYYY-MM-DD'),
      'deliverable_ids', pg_catalog.jsonb_build_array(v_item_one::text)
    ),
    pg_catalog.jsonb_build_object(
      'sequence', 2, 'amount_minor', 5001,
      'due_on', pg_catalog.to_char(v_first_due + 7, 'YYYY-MM-DD'),
      'deliverable_ids', pg_catalog.jsonb_build_array(v_item_two::text)
    )
  );

  select * into v_saved from public.save_brand_contract_draft_payment_plan(
    v_deal, 1, 'b6100000-0000-0000-0000-000000000001',
    'weekly', v_plan, '  Pay after each approved milestone.  '
  );
  if v_saved.contract_version <> 2
      or v_saved.contract_state <> 'draft_generated'
      or v_saved.payment_schedule <> 'weekly'
      or v_saved.payment_installments <> v_plan
      or v_saved.additional_terms <> 'Pay after each approved milestone.' then
    raise exception 'installment draft save returned unexpected terms';
  end if;

  select * into v_retry from public.save_brand_contract_draft_payment_plan(
    v_deal, 1, 'b6100000-0000-0000-0000-000000000001',
    'weekly', v_plan, 'Pay after each approved milestone.'
  );
  if v_retry.contract_version <> v_saved.contract_version
      or v_retry.payment_installments <> v_plan then
    raise exception 'exact installment save retry created a new version';
  end if;

  v_bad_plan := pg_catalog.jsonb_set(
    v_plan, '{1,amount_minor}', pg_catalog.to_jsonb(5002), false
  );
  begin
    perform * from public.save_brand_contract_draft_payment_plan(
      v_deal, 2, 'b6100000-0000-0000-0000-000000000002',
      'weekly', v_bad_plan, ''
    );
    raise exception 'installment amounts that do not equal the signed total were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_payment_installments' then raise; end if;
  end;

  v_bad_plan := pg_catalog.jsonb_set(
    v_plan, '{1,due_on}',
    pg_catalog.to_jsonb(pg_catalog.to_char(v_first_due + 8, 'YYYY-MM-DD')), false
  );
  begin
    perform * from public.save_brand_contract_draft_payment_plan(
      v_deal, 2, 'b6100000-0000-0000-0000-000000000003',
      'weekly', v_bad_plan, ''
    );
    raise exception 'installment dates outside the signed cadence were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_payment_installments' then raise; end if;
  end;

  begin
    perform * from public.save_brand_contract_draft_payment_plan(
      v_deal, 1, 'b6100000-0000-0000-0000-000000000001',
      'weekly', v_plan, 'Changed terms under a reused key'
    );
    raise exception 'changed installment content reused an idempotency key';
  exception when unique_violation then
    if sqlerrm <> 'brand_contract_draft_request_conflict' then raise; end if;
  end;

  begin
    perform * from public.save_brand_contract_draft_payment_plan(
      v_deal, 1, 'b6100000-0000-0000-0000-000000000004',
      'weekly', v_plan, ''
    );
    raise exception 'stale installment draft version was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'brand_contract_draft_version_changed' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_plan jsonb := pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object(
      'sequence', 1, 'amount_minor', 5000,
      'due_on', pg_catalog.to_char(current_setting('cosign.test.utc_today')::date + 7, 'YYYY-MM-DD'),
      'deliverable_ids', pg_catalog.jsonb_build_array(
        '99000000-0000-0000-0000-000000000100'
      )
    ),
    pg_catalog.jsonb_build_object(
      'sequence', 2, 'amount_minor', 5001,
      'due_on', pg_catalog.to_char(current_setting('cosign.test.utc_today')::date + 14, 'YYYY-MM-DD'),
      'deliverable_ids', pg_catalog.jsonb_build_array(
        '99000000-0000-0000-0000-000000000101'
      )
    )
  );
begin
  begin
    perform * from public.save_brand_contract_draft_payment_plan(
      current_setting('cosign.test.installment_deal')::uuid, 2,
      'b6100000-0000-0000-0000-000000000005', 'weekly', v_plan, ''
    );
    raise exception 'Creator saved a Brand installment plan';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_contract public.contract_versions%rowtype;
  v_cycle_count integer;
  v_total bigint;
  v_min_sequence integer;
  v_max_sequence integer;
  v_first_due date;
  v_last_due date;
  v_audit_count integer;
  v_audit_details jsonb;
begin
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal and contract.version = 2;
  if v_contract.state <> 'draft_generated'
      or (v_contract.commercial_terms ->> 'flat_pay_minor')::bigint <> 10001
      or v_contract.commercial_terms #>> '{draft_terms,payment_schedule}' <> 'weekly'
      or v_contract.commercial_terms #>> '{draft_terms,additional_terms}' <>
        'Pay after each approved milestone.' then
    raise exception 'installment save changed signed/base contract terms or draft state';
  end if;

  select count(*)::integer, sum(cycle.amount_minor)::bigint,
      min(cycle.installment_sequence), max(cycle.installment_sequence),
      min(cycle.installment_due_on), max(cycle.installment_due_on)
    into v_cycle_count, v_total, v_min_sequence, v_max_sequence,
      v_first_due, v_last_due
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal
  ) cycle;
  if v_cycle_count <> 2 or v_total <> 10001
      or v_min_sequence <> 1 or v_max_sequence <> 2
      or v_first_due <> current_setting('cosign.test.utc_today')::date + 7
      or v_last_due <> current_setting('cosign.test.utc_today')::date + 14
      or exists (
        select 1 from cosign_private.resolve_supported_deal_payment_cycles(
          v_contract.commercial_terms, v_deal
        ) cycle
        where (cycle.installment_sequence = 1 and cycle.deliverable_ids <>
            array['99000000-0000-0000-0000-000000000100'::uuid])
          or (cycle.installment_sequence = 2 and cycle.deliverable_ids <>
            array['99000000-0000-0000-0000-000000000101'::uuid])
      ) then
    raise exception 'signed installment schedule did not resolve to its exact cycle amounts, dates, and work';
  end if;

  select count(*)::integer, (pg_catalog.array_agg(event.details))[1]
    into v_audit_count, v_audit_details
  from public.audit_events event
  where event.subject_type = 'deal' and event.subject_id = v_deal
    and event.action = 'brand_contract_payment_plan_saved'
    and event.request_id = 'b6100000-0000-0000-0000-000000000001';
  if v_audit_count <> 1
      or v_audit_details ->> 'payment_count' <> '2'
      or v_audit_details ? 'additional_terms'
      or v_audit_details ? 'payment_installments' then
    raise exception 'installment audit is missing aggregate facts or contains private terms';
  end if;
end;
$$;

-- Install an explicitly test-only legal policy so the signed-contract and
-- installment lifecycle can be exercised without enabling any hosted policy.
set role service_role;
insert into cosign_private.deal_contract_legal_policies (
  policy_version, legal_template_version, legal_template,
  legal_template_sha256, consent_statement, consent_statement_sha256,
  signature_kind, retention_policy_version, legal_review_reference,
  approved_by_user_id, approved_at
) values (
  'installment-test-policy-v1', 'installment-test-legal-v1',
  'TEST ONLY: synthetic installment agreement for disposable database regression.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: synthetic installment agreement for disposable database regression.', 'UTF8'
  )), 'hex'),
  'TEST ONLY: I agree to sign this synthetic installment agreement.',
  pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    'TEST ONLY: I agree to sign this synthetic installment agreement.', 'UTF8'
  )), 'hex'),
  'typed_name', 'installment-test-retention-v1', 'DISPOSABLE DATABASE TEST ONLY',
  '00000000-0000-0000-0000-000000000026', pg_catalog.clock_timestamp()
);
insert into cosign_private.deal_contract_lifecycle_config (
  singleton, enabled, active_policy_version
) values (true, true, 'installment-test-policy-v1')
on conflict (singleton) do update set
  enabled = excluded.enabled,
  active_policy_version = excluded.active_policy_version;
reset role;

-- Send and countersign the synthetic schedule through the same RPCs the app
-- uses. No real legal policy or user identity is involved.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_status record;
  v_sent record;
begin
  select * into v_status from public.get_deal_contract_lifecycle_status(v_deal);
  if not v_status.can_send or v_status.contract_version <> 2
      or v_status.signing_policy_version <> 'installment-test-policy-v1' then
    raise exception 'supported installment contract was not ready for Brand signature';
  end if;
  select * into v_sent from public.send_and_sign_deal_contract_for_creator_review(
    v_deal, v_status.contract_version, v_status.signing_policy_version,
    v_status.terms_sha256, 'typed_name', 'Installment Test Brand', true,
    'b6100000-0000-0000-0000-000000000010'
  );
  if v_sent.contract_state <> 'sent' then
    raise exception 'supported installment contract did not send';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_status record;
  v_review record;
  v_signed record;
begin
  select * into v_status from public.get_deal_contract_lifecycle_status(v_deal);
  if not v_status.can_review or v_status.contract_state <> 'sent' then
    raise exception 'Creator could not review the sent installment contract';
  end if;
  select * into v_review from public.mark_creator_deal_contract_reviewed(
    v_deal, v_status.contract_version, v_status.signing_policy_version,
    'b6100000-0000-0000-0000-000000000011'
  );
  select * into v_status from public.get_deal_contract_lifecycle_status(v_deal);
  if not v_status.can_sign then
    raise exception 'Creator signature action was not available after review';
  end if;
  select * into v_signed from public.sign_current_deal_contract(
    v_deal, v_status.contract_version, v_status.signing_policy_version,
    v_status.terms_sha256, v_status.legal_template_sha256,
    'typed_name', 'Installment Test Creator', true,
    'b6100000-0000-0000-0000-000000000012'
  );
  if v_signed.contract_state <> 'signed'
      or v_signed.deal_stage <> 'signed_pre_start' then
    raise exception 'Creator countersignature did not activate the signed installment contract';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_status record;
  v_started record;
begin
  select * into v_status from public.get_deal_contract_lifecycle_status(v_deal);
  select * into v_started from public.start_signed_deal(
    v_deal, v_status.contract_version, v_status.signing_policy_version,
    'signed_pre_start', 'b6100000-0000-0000-0000-000000000013'
  );
  if v_started.deal_stage <> 'in_progress' then
    raise exception 'countersigned installment deal did not start';
  end if;
end;
$$;
reset role;

-- Approving the first milestone creates only its non-final obligation. The
-- last payment remains absent until the Brand approves overall completion.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_item uuid := current_setting('cosign.test.installment_deliverable_one')::uuid;
  v_result record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 0, 'b6100000-0000-0000-0000-000000000014',
    'https://example.test/first-approved-milestone'
  );
  if v_result.state <> 'submitted' or v_result.current_version <> 1 then
    raise exception 'Creator could not submit the first installment deliverable';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000102', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_item uuid := current_setting('cosign.test.installment_deliverable_one')::uuid;
  v_review record;
  v_approved record;
  v_reader text;
  v_preflight jsonb;
  v_cycles jsonb;
  v_snapshots jsonb := '{}'::jsonb;
begin
  select * into v_review from public.begin_deal_deliverable_review(
    v_deal, v_item, 1, 'b6100000-0000-0000-0000-000000000015'
  );
  select * into v_approved from public.approve_deal_deliverable(
    v_deal, v_item, 1, 'b6100000-0000-0000-0000-000000000016'
  );
  if v_review.state <> 'in_review' or v_approved.state <> 'approved' then
    raise exception 'first installment deliverable was not approved';
  end if;
  foreach v_reader in array array[
    '00000000-0000-0000-0000-000000000100', -- Creator
    '00000000-0000-0000-0000-000000000102'  -- Brand reviewer with budget access
  ] loop
    perform set_config('request.jwt.claim.sub', v_reader, true);
    select pg_catalog.to_jsonb(preflight) into strict v_preflight
    from public.get_deal_payment_preflight(v_deal) preflight;
    select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(cycle) order by cycle.installment_sequence)
      into v_cycles
    from public.list_deal_payment_cycles(v_deal) cycle;

    if pg_catalog.jsonb_array_length(v_cycles) is distinct from 2
        or v_cycles->0->>'installment_sequence' is distinct from '1'
        or v_cycles->0->>'obligation_id' is null
        or v_preflight->'obligation_id' is distinct from v_cycles->0->'obligation_id'
        or v_preflight->'contract_version' is distinct from v_cycles->0->'contract_version'
        or v_cycles->1->>'installment_sequence' is distinct from '2'
        or v_cycles->1->'obligation_id' is distinct from 'null'::jsonb
        or v_cycles->1->>'cycle_state' is distinct from 'work_in_progress'
        or v_cycles->1->'approved_deliverable_count' is distinct from '0'::jsonb then
      raise exception 'first approved milestone did not expose only its own obligation for %', v_reader;
    end if;
    v_snapshots := v_snapshots || pg_catalog.jsonb_build_object(
      v_reader, pg_catalog.jsonb_build_object('preflight', v_preflight, 'cycles', v_cycles)
    );
  end loop;
  perform set_config('cosign.test.installment_approval_snapshots', v_snapshots::text, false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_item uuid := current_setting('cosign.test.installment_deliverable_two')::uuid;
  v_result record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 0, 'b6100000-0000-0000-0000-000000000017',
    'https://example.test/second-approved-milestone'
  );
  if v_result.state <> 'submitted' then
    raise exception 'Creator could not submit the final installment deliverable';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000102', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_item uuid := current_setting('cosign.test.installment_deliverable_two')::uuid;
  v_review record;
  v_approved record;
  v_reader text;
  v_preflight jsonb;
  v_cycles jsonb;
  v_before jsonb;
  v_snapshots jsonb := current_setting('cosign.test.installment_approval_snapshots')::jsonb;
begin
  select * into v_review from public.begin_deal_deliverable_review(
    v_deal, v_item, 1, 'b6100000-0000-0000-0000-000000000018'
  );
  select * into v_approved from public.approve_deal_deliverable(
    v_deal, v_item, 1, 'b6100000-0000-0000-0000-000000000019'
  );
  if v_review.state <> 'in_review' or v_approved.state <> 'approved' then
    raise exception 'final installment deliverable was not approved';
  end if;
  foreach v_reader in array array[
    '00000000-0000-0000-0000-000000000100',
    '00000000-0000-0000-0000-000000000102'
  ] loop
    perform set_config('request.jwt.claim.sub', v_reader, true);
    v_before := v_snapshots->v_reader;
    select pg_catalog.to_jsonb(preflight) into strict v_preflight
    from public.get_deal_payment_preflight(v_deal) preflight;
    select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(cycle) order by cycle.installment_sequence)
      into v_cycles
    from public.list_deal_payment_cycles(v_deal) cycle;

    if v_preflight is distinct from v_before->'preflight'
        or v_cycles->0 is distinct from v_before->'cycles'->0 then
      raise exception 'final work approval changed the first payment preflight or cycle for %', v_reader;
    end if;
    if pg_catalog.jsonb_array_length(v_cycles) is distinct from 2
        or v_cycles->1 is distinct from (
          (v_before->'cycles'->1) || pg_catalog.jsonb_build_object(
            'cycle_state', 'awaiting_approval', 'approved_deliverable_count', 1
          )
        ) then
      raise exception 'final cycle did not await completion approval without an obligation for %', v_reader;
    end if;
  end loop;
end;
$$;
reset role;

select 'installment_payment_records_cycle_transition PASS' as result;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_result record;
begin
  select * into v_result from public.mark_deal_completion(
    v_deal, 'in_progress', 'b6100000-0000-0000-0000-000000000020'
  );
  if v_result.resulting_stage <> 'creator_marked_complete' then
    raise exception 'Creator could not mark all installment work complete';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000102', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_deal')::uuid;
  v_result record;
  v_cycle record;
  v_cycle_count integer := 0;
begin
  select * into v_result from public.approve_deal_completion(
    v_deal, 'creator_marked_complete', 'b6100000-0000-0000-0000-000000000021'
  );
  if v_result.resulting_stage <> 'payment_due'
      or v_result.payment_blocker is not null
      or v_result.obligation_id is null then
    raise exception 'Brand completion approval did not materialize all signed cycles';
  end if;

  perform * from public.create_deal_payment_obligation(
    v_deal, v_result.contract_version, 'b6100000-0000-0000-0000-000000000022'
  );
  for v_cycle in select * from public.list_deal_payment_cycles(v_deal) loop
    v_cycle_count := v_cycle_count + 1;
    if v_cycle.installment_sequence = 1 then
      if v_cycle.amount_minor <> 5000
          or v_cycle.due_on <> current_setting('cosign.test.utc_today')::date + 7
          or v_cycle.obligation_id is null then
        raise exception 'first payment cycle did not retain signed amount/date/obligation';
      end if;
    elsif v_cycle.installment_sequence = 2 then
      if v_cycle.amount_minor <> 5001
          or v_cycle.due_on <> current_setting('cosign.test.utc_today')::date + 14
          or v_cycle.obligation_id is null then
        raise exception 'final payment cycle did not retain signed amount/date/obligation';
      end if;
    else
      raise exception 'unexpected installment sequence returned';
    end if;
  end loop;
  if v_cycle_count <> 2 then
    raise exception 'deal payment cycle list did not return exactly two cycles';
  end if;
end;
$$;
reset role;

select 'brand_contract_payment_installments PASS' as result;

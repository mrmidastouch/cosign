-- Discard all fixtures. Use the real draft, Brand signature, and Creator
-- countersignature RPCs so the expected PDF record has valid integrity evidence.
begin;
set constraints all deferred;
select pg_catalog.set_config('request.jwt.claim.sub', '', true);
select pg_catalog.set_config('request.jwt.claim.role', '', true);
select pg_catalog.set_config('request.jwt.claims', '', true);

do $$
declare
  v_deal uuid := pg_catalog.gen_random_uuid();
  v_campaign uuid := pg_catalog.gen_random_uuid();
  v_application uuid := pg_catalog.gen_random_uuid();
  v_first_brief_item uuid := pg_catalog.gen_random_uuid();
  v_second_brief_item uuid := pg_catalog.gen_random_uuid();
  v_extra_brief_item uuid := pg_catalog.gen_random_uuid();
  v_first_deliverable uuid;
  v_second_deliverable uuid;
  v_workspace uuid;
  v_owner uuid;
  v_budget_editor uuid := pg_catalog.gen_random_uuid();
  v_outsider uuid := pg_catalog.gen_random_uuid();
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_source public.deals%rowtype;
  v_status record;
  v_receipt record;
  v_due date := (pg_catalog.clock_timestamp() at time zone 'UTC')::date + 7;
  v_expected_titles jsonb;
  v_legacy_record jsonb;
  v_copy jsonb;
  v_audit_count bigint;
  v_obligation_count bigint;
  v_submission_count bigint;
  v_notification_count bigint;
  v_deal_before jsonb;
begin
  if not has_function_privilege('authenticated', 'public.get_signed_deal_contract_copy(uuid,integer)', 'execute')
      or has_function_privilege('anon', 'public.get_signed_deal_contract_copy(uuid,integer)', 'execute')
      or has_function_privilege('service_role', 'public.get_signed_deal_contract_copy(uuid,integer)', 'execute') then
    raise exception 'Signed PDF copy must be limited to authenticated callers';
  end if;

  select deal.* into strict v_source from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  v_workspace := v_source.brand_workspace_id;
  select membership.user_id into strict v_owner
  from public.brand_memberships membership
  where membership.workspace_id = v_workspace and membership.role = 'owner' and membership.revoked_at is null;

  insert into public.campaigns (id, brand_workspace_id, kind, visibility, created_by_user_id, create_request_id)
  values (v_campaign, v_workspace, 'ugc', 'invite_only', v_owner, pg_catalog.gen_random_uuid());
  insert into public.campaign_versions (
    campaign_id, version, kind, title, flat_pay_minor, currency_code, deliverable_items
  ) values (
    v_campaign, 1, 'ugc', 'Disposable signed PDF fixture', 10001, 'USD',
    pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('id', v_first_brief_item, 'title', 'Published product demo', 'instructions', 'Private instructions A'),
      pg_catalog.jsonb_build_object('id', v_second_brief_item, 'title', 'Published final edit', 'instructions', 'Private instructions B'),
      pg_catalog.jsonb_build_object('id', v_extra_brief_item, 'title', 'Unassigned workflow item', 'instructions', 'Private instructions C')
    )
  );
  insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
  values (v_campaign, 1, 'instagram', 'new_account');
  update public.campaigns set state = 'published', published_version = 1, published_at = pg_catalog.now()
  where id = v_campaign;

  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id,
    creator_profile_id, state, pitch)
  select v_application, v_campaign, 1, v_creator, creator.profile_id, 'accepted', 'Disposable signed PDF work'
  from public.creator_accounts creator where creator.user_id = v_creator;
  insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id)
  select v_deal, application.id, v_campaign, 1, v_workspace, v_creator, application.creator_profile_id,
    'contract_pending', 1, v_owner from public.campaign_applications application where application.id = v_application;
  insert into public.contract_versions (deal_id, version, state, commercial_terms, created_by_user_id)
  values (v_deal, 1, 'draft_generated', pg_catalog.jsonb_build_object(
    'campaign_id', v_campaign, 'campaign_version', 1,
    'flat_pay_minor', 10001, 'currency_code', 'USD', 'commission_terms', null
  ), v_owner);
  set constraints all immediate;

  select id into strict v_first_deliverable from public.deal_deliverables
  where deal_id = v_deal and campaign_item_id = v_first_brief_item;
  select id into strict v_second_deliverable from public.deal_deliverables
  where deal_id = v_deal and campaign_item_id = v_second_brief_item;
  -- Re-seed this item after signing to exercise a workflow row outside the
  -- signed installments, even though it has an otherwise valid pinned title.
  delete from public.deal_deliverables where deal_id = v_deal and campaign_item_id = v_extra_brief_item;
  update cosign_private.deal_contract_lifecycle_config
  set enabled = true, active_policy_version = 'installment-test-policy-v1' where singleton;

  perform pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
  perform pg_catalog.set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_receipt from public.save_brand_contract_draft_payment_plan(
    v_deal, 1, pg_catalog.gen_random_uuid(), 'weekly', pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('sequence', 1, 'amount_minor', 5000, 'due_on', v_due,
        'deliverable_ids', array[v_first_deliverable]),
      pg_catalog.jsonb_build_object('sequence', 2, 'amount_minor', 5001, 'due_on', v_due + 7,
        'deliverable_ids', array[v_first_deliverable, v_second_deliverable])
    ), 'Disposable installment fixture terms.'
  );
  if v_receipt.contract_version <> 2 then raise exception 'The installment fixture did not save version 2'; end if;
  select * into strict v_status from public.get_deal_contract_lifecycle_status(v_deal);
  perform * from public.send_and_sign_deal_contract_for_creator_review(
    v_deal, 2, v_status.signing_policy_version, v_status.terms_sha256,
    'typed_name', 'Disposable PDF Brand', true, pg_catalog.gen_random_uuid()
  );
  perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
  perform * from public.mark_creator_deal_contract_reviewed(
    v_deal, 2, v_status.signing_policy_version, pg_catalog.gen_random_uuid()
  );
  select * into strict v_status from public.get_deal_contract_lifecycle_status(v_deal);
  select * into strict v_receipt from public.sign_current_deal_contract(
    v_deal, 2, v_status.signing_policy_version, v_status.terms_sha256, v_status.legal_template_sha256,
    'typed_name', 'Disposable PDF Creator', true, pg_catalog.gen_random_uuid()
  );
  if v_receipt.contract_state <> 'signed' then raise exception 'The installment fixture did not sign'; end if;
  reset role;
  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);

  insert into auth.users (id) values (v_budget_editor), (v_outsider);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_budget_editor, 'editor');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_view_budget, updated_by_user_id)
  values (v_workspace, v_budget_editor, true, v_owner);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_workspace, v_budget_editor, v_campaign, v_owner);
  v_expected_titles := pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object('deliverable_id', v_first_deliverable, 'title', 'Published product demo'),
    pg_catalog.jsonb_build_object('deliverable_id', v_second_deliverable, 'title', 'Published final edit')
  );

  select count(*) into v_audit_count from public.audit_events;
  select count(*) into v_obligation_count from public.deal_payment_obligations;
  select count(*) into v_submission_count from public.deal_deliverable_submissions;
  select count(*) into v_notification_count from public.in_app_notifications;
  select pg_catalog.to_jsonb(deal) into strict v_deal_before from public.deals deal where deal.id = v_deal;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  select pg_catalog.to_jsonb(evidence) into strict v_legacy_record from public.get_signed_deal_contract_record(v_deal) evidence;
  v_copy := public.get_signed_deal_contract_copy(v_deal, 2);
  if v_copy is distinct from pg_catalog.jsonb_build_object('record', v_legacy_record, 'assigned_deliverables', v_expected_titles) then
    raise exception 'Creator did not receive the exact signed installment evidence without duplicate or private fields';
  end if;
  begin
    perform public.get_signed_deal_contract_copy(v_deal, 1);
    raise exception 'The PDF reader substituted the current agreement for another version';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'signed_contract_version_changed' then raise; end if;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_source.creator_user_id::text, true);
  v_copy := public.get_signed_deal_contract_copy(v_source.id, v_source.current_contract_version);
  select pg_catalog.to_jsonb(evidence) into strict v_legacy_record from public.get_signed_deal_contract_record(v_source.id) evidence;
  if v_copy is distinct from pg_catalog.jsonb_build_object('record', v_legacy_record, 'assigned_deliverables', '[]'::jsonb) then
    raise exception 'The non-installment signed PDF did not preserve exact evidence and an empty title list';
  end if;
  reset role;

  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  update public.deal_deliverables set title = 'Renamed mutable workflow label'
  where id = v_first_deliverable;
  perform cosign_private.seed_deal_deliverables(v_deal);
  if (select count(*) from public.deal_deliverables where deal_id = v_deal) <> 3
      or (select title from public.deal_deliverables where id = v_first_deliverable)
        is distinct from 'Renamed mutable workflow label' then
    raise exception 'The extra workflow item and independent mutable title were not retained';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_budget_editor::text, true);
  set local role authenticated;
  begin
    perform * from public.list_deal_deliverables(v_deal);
    raise exception 'A budget-only editor read the private deliverable workflow';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
  v_copy := public.get_signed_deal_contract_copy(v_deal, 2);
  select pg_catalog.to_jsonb(evidence) into strict v_legacy_record from public.get_signed_deal_contract_record(v_deal) evidence;
  if v_copy is distinct from pg_catalog.jsonb_build_object('record', v_legacy_record, 'assigned_deliverables', v_expected_titles) then
    raise exception 'A budget-only editor lost PDF access or saw mutable/unassigned workflow labels';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform public.get_signed_deal_contract_copy(v_deal, 2);
    raise exception 'An unrelated authenticated user read signed PDF evidence';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
  reset role;

  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  delete from public.brand_workspace_campaign_assignments
  where workspace_id = v_workspace and user_id = v_budget_editor and campaign_id = v_campaign;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_budget_editor::text, true);
  set local role authenticated;
  begin
    perform public.get_signed_deal_contract_copy(v_deal, 2);
    raise exception 'A previously assigned budget member retained signed PDF access';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
  reset role;

  if (select count(*) from public.audit_events) <> v_audit_count
      or (select count(*) from public.deal_payment_obligations) <> v_obligation_count
      or (select count(*) from public.deal_deliverable_submissions) <> v_submission_count
      or (select count(*) from public.in_app_notifications) <> v_notification_count
      or (select pg_catalog.to_jsonb(deal) from public.deals deal where deal.id = v_deal) is distinct from v_deal_before then
    raise exception 'Signed PDF reads changed agreement, payment, submission, audit, or notice state';
  end if;

  perform pg_catalog.set_config('cosign.test.signed_installment_fixture', pg_catalog.jsonb_build_object(
    'deal_id', v_deal, 'campaign_id', v_campaign, 'workspace_id', v_workspace,
    'brand_owner', v_owner, 'budget_editor', v_budget_editor, 'creator', v_creator,
    'outsider', v_outsider, 'extra_brief_item', v_extra_brief_item,
    'second_deliverable', v_second_deliverable, 'first_due_on', v_due
  )::text, true);
end;
$$;

\if :{?test_signed_cycle_work}
\ir deal_payment_cycle_work.sql
\endif
\if :{?test_completion_dispute_receipt}
\ir deal_completion_dispute_receipt.sql
\endif
rollback;
\if :{?test_signed_cycle_work}
select 'PASS signed payment cycle work, pinned labels, integrity and budget scope' as result;
\elif :{?test_completion_dispute_receipt}
select 'deal_completion_dispute_receipt PASS' as result;
\else
select 'PASS signed PDF copy reads exact version, scoped parties, and pinned assigned titles' as result;
\endif

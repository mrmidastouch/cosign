-- Included after the real countersignature in the rolled-back signed fixture.
-- The normal dispute RPCs write the local history. Receipt reads must not.
do $$
declare
  v_fixture jsonb := current_setting('cosign.test.signed_installment_fixture')::jsonb;
  v_deal uuid := (v_fixture->>'deal_id')::uuid;
  v_workspace uuid := (v_fixture->>'workspace_id')::uuid;
  v_campaign uuid := (v_fixture->>'campaign_id')::uuid;
  v_creator uuid := (v_fixture->>'creator')::uuid;
  v_owner uuid := (v_fixture->>'brand_owner')::uuid;
  v_reviewer uuid := (v_fixture->>'budget_editor')::uuid;
  v_outsider uuid := (v_fixture->>'outsider')::uuid;
  v_staff constant uuid := '8f000000-0000-0000-0000-000000000001';
  v_other_deal constant uuid := '97000000-0000-0000-0000-000000000100';
  v_other_campaign uuid;
  v_items uuid[];
  v_item uuid;
  v_case uuid;
  v_file uuid;
  v_response uuid;
  v_resolution uuid;
  v_outcome text;
  v_stage public.cosign_deal_stage;
  v_receipt record;
  v_expected jsonb := '[]'::jsonb;
  v_operation record;
  v_index integer;
  v_disputes_before jsonb;
  v_receipts_before jsonb;
  v_deal_before jsonb;
  v_audit_count bigint;
  v_notice_count bigint;
  v_outbox_count bigint;
  v_obligation_count bigint;
  v_review_count bigint;
  v_actual jsonb;
begin
  if not has_function_privilege('authenticated', 'public.get_my_deal_completion_dispute_receipt(uuid,text,uuid)', 'execute')
      or has_function_privilege('anon', 'public.get_my_deal_completion_dispute_receipt(uuid,text,uuid)', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.deal_completion_dispute_requests', 'select,insert,update,delete') then
    raise exception 'dispute receipt grants expose a private ledger or deny its authenticated projection';
  end if;

  select campaign_id into strict v_other_campaign from public.deals
  where id = v_other_deal and creator_user_id = v_creator and brand_workspace_id = v_workspace;
  update public.brand_workspace_member_access access set can_approve_deliverables = true
  where access.workspace_id = v_workspace and access.user_id = v_reviewer;
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_workspace, v_reviewer, v_campaign, v_owner),
    (v_workspace, v_reviewer, v_other_campaign, v_owner);

  delete from public.deal_deliverables
  where deal_id = v_deal and campaign_item_id = (v_fixture->>'extra_brief_item')::uuid;
  select pg_catalog.array_agg(item.id order by item.position) into v_items
  from public.deal_deliverables item where item.deal_id = v_deal;
  if pg_catalog.cardinality(v_items) is distinct from 2 then
    raise exception 'signed fixture requires two independently disputable work items';
  end if;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_receipt from public.get_deal_contract_lifecycle_status(v_deal);
  perform public.start_signed_deal(
    v_deal, v_receipt.contract_version, v_receipt.signing_policy_version,
    'signed_pre_start', pg_catalog.gen_random_uuid()
  );
  foreach v_item in array v_items loop
    perform set_config('request.jwt.claim.sub', v_creator::text, true);
    perform public.submit_deal_deliverable_link(
      v_deal, v_item, 0, pg_catalog.gen_random_uuid(), 'https://example.test/signed-dispute-work'
    );
    perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
    perform public.begin_deal_deliverable_review(v_deal, v_item, 1, pg_catalog.gen_random_uuid());
    perform public.approve_deal_deliverable(v_deal, v_item, 1, pg_catalog.gen_random_uuid());
  end loop;
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  perform public.submit_my_deal_completion_action(v_deal, 'mark_complete', pg_catalog.gen_random_uuid(), 2);

  -- A Creator-upheld decision keeps completion submitted. The second item
  -- can then be disputed separately and returned to work by Staff.
  for v_index in 1..2 loop
    v_file := pg_catalog.gen_random_uuid();
    v_response := pg_catalog.gen_random_uuid();
    v_resolution := pg_catalog.gen_random_uuid();
    v_outcome := case when v_index = 1 then 'creator_upheld' else 'brand_upheld' end;
    v_stage := case when v_index = 1 then 'creator_marked_complete' else 'in_progress' end;

    perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
    select * into strict v_receipt from public.file_deal_completion_dispute(
      v_deal, 'creator_marked_complete', v_items[v_index], 1, 'scope_mismatch',
      'Synthetic brand statement describes the original scope.', v_file
    );
    v_case := v_receipt.dispute_id;
    if v_receipt.status <> 'open' or v_receipt.deal_stage <> 'brand_dispute' then
      raise exception 'filing did not establish its original receipt status';
    end if;
    v_expected := v_expected || pg_catalog.jsonb_build_object('actor', v_reviewer, 'operation', 'file',
      'request_id', v_file, 'dispute_id', v_case, 'status', 'open', 'stage', 'brand_dispute');

    perform set_config('request.jwt.claim.sub', v_creator::text, true);
    select * into strict v_receipt from public.respond_to_deal_completion_dispute(
      v_case, 1, 'Synthetic creator response describes the signed work.', v_response
    );
    if v_receipt.dispute_id <> v_case or v_receipt.status <> 'creator_responded' then
      raise exception 'response did not establish its original receipt status';
    end if;
    v_expected := v_expected || pg_catalog.jsonb_build_object('actor', v_creator, 'operation', 'respond',
      'request_id', v_response, 'dispute_id', v_case, 'status', 'creator_responded', 'stage', 'brand_dispute');

    perform set_config('request.jwt.claim.sub', v_staff::text, true);
    perform set_config('request.jwt.claim.aal', 'aal2', true);
    select * into strict v_receipt from public.resolve_deal_completion_dispute(
      v_case, 2, v_outcome, 'Synthetic staff resolution from the signed fixture.', v_resolution
    );
    if v_receipt.dispute_id <> v_case or v_receipt.status <> v_outcome or v_receipt.deal_stage <> v_stage then
      raise exception 'Staff did not resolve the correct case to the expected current stage';
    end if;
    v_expected := v_expected || pg_catalog.jsonb_build_object('actor', v_staff, 'operation', 'resolve',
      'request_id', v_resolution, 'dispute_id', v_case, 'status', v_outcome, 'stage', v_stage);
  end loop;
  reset role;

  select pg_catalog.to_jsonb(deal) into strict v_deal_before from public.deals deal where deal.id = v_deal;
  select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(dispute) order by dispute.id) into v_disputes_before
  from cosign_private.deal_completion_disputes dispute where dispute.deal_id = v_deal;
  select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(request) order by request.request_id) into v_receipts_before
  from cosign_private.deal_completion_dispute_requests request where request.deal_id = v_deal;
  select count(*) into v_audit_count from public.audit_events;
  select count(*) into v_notice_count from public.in_app_notifications;
  select count(*) into v_outbox_count from cosign_private.notification_delivery_outbox;
  select count(*) into v_obligation_count from public.deal_payment_obligations;
  select count(*) into v_review_count from public.deal_deliverable_review_events;
  if v_deal_before->>'stage' is distinct from 'in_progress'
      or pg_catalog.jsonb_array_length(v_disputes_before) is distinct from 2
      or pg_catalog.jsonb_array_length(v_receipts_before) is distinct from 6 then
    raise exception 'dispute fixture did not reach both resolutions';
  end if;

  set local role authenticated;
  for v_operation in select * from pg_catalog.jsonb_to_recordset(v_expected) as fixture(
    actor uuid, operation text, request_id uuid, dispute_id uuid, status text, stage text
  ) loop
    perform set_config('request.jwt.claim.sub', v_operation.actor::text, true);
    select pg_catalog.to_jsonb(receipt) into strict v_actual
    from public.get_my_deal_completion_dispute_receipt(v_deal, v_operation.operation, v_operation.request_id) receipt;
    if v_actual is distinct from pg_catalog.jsonb_build_object('dispute_id', v_operation.dispute_id,
      'resulting_status', v_operation.status, 'resulting_stage', v_operation.stage) then
      raise exception 'exact % receipt followed later case state or exposed private data', v_operation.operation;
    end if;
    if exists (select 1 from public.get_my_deal_completion_dispute_receipt(
      v_deal, v_operation.operation, pg_catalog.gen_random_uuid()
    )) or exists (select 1 from public.get_my_deal_completion_dispute_receipt(
      v_other_deal, v_operation.operation, v_operation.request_id
    )) then
      raise exception 'wrong request or deal matched the % receipt', v_operation.operation;
    end if;
  end loop;

  -- The exact Creator actor/deal/request tuple cannot be used for a Brand
  -- filing read. Staff and Brand roles remain separate in the fixture.
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  begin
    perform public.get_my_deal_completion_dispute_receipt(v_deal, 'file', v_response);
    raise exception 'wrong operation accepted the original Creator response tuple';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_dispute_unavailable' then raise; end if;
  end;
  begin
    perform public.get_my_deal_completion_dispute_receipt(v_deal, 'approve', v_resolution);
    raise exception 'invalid operation reached the receipt read';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_completion_dispute_receipt' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if exists (select 1 from public.get_my_deal_completion_dispute_receipt(v_deal, 'file', v_file)) then
    raise exception 'different authorized Brand actor read the filer''s receipt';
  end if;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  for v_operation in select * from (values ('file', v_file), ('respond', v_response)) as fixture(operation, request_id) loop
    begin
      perform public.get_my_deal_completion_dispute_receipt(v_deal, v_operation.operation, v_operation.request_id);
      raise exception 'unrelated account read a private party receipt';
    exception when insufficient_privilege then
      if sqlerrm <> 'deal_completion_dispute_unavailable' then raise; end if;
    end;
  end loop;
  reset role;

  delete from public.brand_workspace_campaign_assignments
  where workspace_id = v_workspace and user_id = v_reviewer and campaign_id = v_campaign;
  perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
  set local role authenticated;
  begin
    perform public.get_my_deal_completion_dispute_receipt(v_deal, 'file', v_file);
    raise exception 'original filer retained receipt access after campaign unassignment';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_dispute_unavailable' then raise; end if;
  end;
  reset role;

  if (select count(*) from public.audit_events) <> v_audit_count
      or (select count(*) from public.in_app_notifications) <> v_notice_count
      or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_count
      or (select count(*) from public.deal_payment_obligations) <> v_obligation_count
      or (select count(*) from public.deal_deliverable_review_events) <> v_review_count
      or (select pg_catalog.to_jsonb(deal) from public.deals deal where deal.id = v_deal) is distinct from v_deal_before
      or (select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(dispute) order by dispute.id)
        from cosign_private.deal_completion_disputes dispute where dispute.deal_id = v_deal) is distinct from v_disputes_before
      or (select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(request) order by request.request_id)
        from cosign_private.deal_completion_dispute_requests request where request.deal_id = v_deal) is distinct from v_receipts_before then
    raise exception 'dispute receipt reads changed deal, dispute, receipt, review, payment, notice, or audit state';
  end if;
end;
$$;

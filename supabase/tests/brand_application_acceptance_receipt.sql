-- Uses the application accepted through the normal RPC by the ordered snapshot fixture.
-- Campaign closure and permission revocation are transaction-scoped and rolled back.
begin;

do $$
begin
  if has_function_privilege('anon', 'public.get_my_brand_application_acceptance_receipt(uuid,uuid,uuid,integer,public.cosign_application_state,uuid)', 'execute')
      or has_function_privilege('service_role', 'public.get_my_brand_application_acceptance_receipt(uuid,uuid,uuid,integer,public.cosign_application_state,uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_brand_application_acceptance_receipt(uuid,uuid,uuid,integer,public.cosign_application_state,uuid)', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.application_decision_requests', 'select') then
    raise exception 'application acceptance receipt grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.accept_receipt_deal', (
  select request.deal_id::text from cosign_private.application_decision_requests request
  where request.actor_user_id = 'b5000000-0000-4000-8000-000000000009'
    and request.request_id = 'ae000000-0000-4000-8000-000000000004'
    and request.application_id = 'ae000000-0000-4000-8000-000000000002'
    and request.operation = 'accept'
), false);
select set_config('cosign.test.accept_receipt_workspace', (
  select campaign.brand_workspace_id::text from public.campaigns campaign
  where campaign.id = 'ae000000-0000-4000-8000-000000000001'
), false);

do $$
begin
  if current_setting('cosign.test.accept_receipt_deal') = ''
      or (select count(*) from public.deals deal
        where deal.id = current_setting('cosign.test.accept_receipt_deal')::uuid
          and deal.application_id = 'ae000000-0000-4000-8000-000000000002'
          and deal.campaign_id = 'ae000000-0000-4000-8000-000000000001'
          and deal.campaign_version = 1) <> 1
      or (select count(*) from cosign_private.application_decision_requests request
        where request.actor_user_id = 'b5000000-0000-4000-8000-000000000009'
          and request.request_id = 'ae000000-0000-4000-8000-000000000004'
          and request.application_id = 'ae000000-0000-4000-8000-000000000002'
          and request.operation = 'accept' and request.expected_state = 'submitted'
          and request.resulting_state = 'accepted'
          and request.deal_id = current_setting('cosign.test.accept_receipt_deal')::uuid) <> 1 then
    raise exception 'normal accept fixture did not bind exactly one deal/request';
  end if;
end;
$$;

-- Close through the normal Brand RPC. A historical receipt remains recoverable.
select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if public.close_campaign_listing(
      'ae000000-0000-4000-8000-000000000001', 2, 'published',
      'ae000000-0000-4000-8000-000000000008'
    ) <> 'filled_or_closed' then
    raise exception 'disposable campaign close did not complete';
  end if;
end;
$$;
reset role;

select set_config('cosign.test.accept_receipt_deals_before', (
  select count(*)::text from public.deals deal
  where deal.application_id = 'ae000000-0000-4000-8000-000000000002'
), false);
select set_config('cosign.test.accept_receipt_requests_before', (
  select count(*)::text from cosign_private.application_decision_requests request
  where request.application_id = 'ae000000-0000-4000-8000-000000000002'
), false);
select set_config('cosign.test.accept_receipt_audits_before', (
  select count(*)::text from public.audit_events audit
  where audit.action = 'campaign_application_accepted'
    and audit.subject_id = 'ae000000-0000-4000-8000-000000000002'
), false);
select set_config('cosign.test.accept_receipt_notices_before', (
  select count(*)::text from cosign_private.deal_accept_notification_outbox notice
  where notice.deal_id = current_setting('cosign.test.accept_receipt_deal')::uuid
), false);

select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', 'b5000000-0000-4000-8000-000000000009', false);
set role authenticated;
do $$
declare
  v_app uuid := 'ae000000-0000-4000-8000-000000000002';
  v_campaign uuid := 'ae000000-0000-4000-8000-000000000001';
  v_workspace uuid := current_setting('cosign.test.accept_receipt_workspace')::uuid;
  v_request uuid := 'ae000000-0000-4000-8000-000000000004';
  v_deal uuid := current_setting('cosign.test.accept_receipt_deal')::uuid;
begin
  if public.get_my_brand_application_acceptance_receipt(
      v_app, v_campaign, v_workspace, 1, 'submitted', v_request
    ) is distinct from v_deal then
    raise exception 'exact accepted deal receipt unavailable after campaign closure';
  end if;
  if public.get_my_brand_application_acceptance_receipt(
      v_app, v_campaign, v_workspace, 1, 'submitted', 'ae000000-0000-4000-8000-000000000005'
    ) is not null
      or public.get_my_brand_application_acceptance_receipt(
      v_app, v_campaign, v_workspace, 2, 'submitted', v_request
    ) is not null
      or public.get_my_brand_application_acceptance_receipt(
      v_app, v_campaign, v_workspace, 1, 'under_review', v_request
    ) is not null
      or public.get_my_brand_application_acceptance_receipt(
      v_app, 'ae000000-0000-4000-8000-000000000099', v_workspace, 1, 'submitted', v_request
    ) is not null
      or public.get_my_brand_application_acceptance_receipt(
      v_app, v_campaign, 'ae000000-0000-4000-8000-000000000099', 1, 'submitted', v_request
    ) is not null then
    raise exception 'mismatched request/campaign/workspace/version/state returned a deal';
  end if;
end;
$$;
reset role;

-- Same exact request fields under another actor return SQL NULL.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
begin
  if public.get_my_brand_application_acceptance_receipt(
      'ae000000-0000-4000-8000-000000000002',
      'ae000000-0000-4000-8000-000000000001',
      current_setting('cosign.test.accept_receipt_workspace')::uuid,
      1, 'submitted', 'ae000000-0000-4000-8000-000000000004'
    ) is not null then
    raise exception 'different actor received acceptance receipt';
  end if;
end;
$$;
reset role;

-- The receipt lookup cannot create a second deal, request, accept audit, or notice.
do $$
begin
  if (select count(*)::text from public.deals deal
      where deal.application_id = 'ae000000-0000-4000-8000-000000000002')
      <> current_setting('cosign.test.accept_receipt_deals_before')
      or (select count(*)::text from cosign_private.application_decision_requests request
        where request.application_id = 'ae000000-0000-4000-8000-000000000002')
        <> current_setting('cosign.test.accept_receipt_requests_before')
      or (select count(*)::text from public.audit_events audit
        where audit.action = 'campaign_application_accepted'
          and audit.subject_id = 'ae000000-0000-4000-8000-000000000002')
        <> current_setting('cosign.test.accept_receipt_audits_before')
      or (select count(*)::text from cosign_private.deal_accept_notification_outbox notice
        where notice.deal_id = current_setting('cosign.test.accept_receipt_deal')::uuid)
        <> current_setting('cosign.test.accept_receipt_notices_before') then
    raise exception 'receipt reads wrote duplicate deal/audit/notice state';
  end if;
end;
$$;

-- Revoke current campaign review access through the owner RPC, then prove the
-- same historical receipt is no longer visible to that reviewer.
select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_result record;
begin
  select * into v_result from public.set_brand_workspace_member_access(
    current_setting('cosign.test.accept_receipt_workspace')::uuid,
    'b5000000-0000-4000-8000-000000000009', 1, 1,
    pg_catalog.jsonb_build_object(
      'can_view_campaigns', true, 'can_edit_campaigns', false,
      'can_review_applications', false, 'can_approve_deliverables', false,
      'can_message_creators', false, 'can_view_budget', false,
      'can_manage_spend', false, 'can_invite_members', false
    ), array[]::uuid[],
    'ae000000-0000-4000-8000-000000000009'
  );
  if v_result.access_version <> 2 then
    raise exception 'reviewer campaign permission revocation failed';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', 'b5000000-0000-4000-8000-000000000009', false);
set role authenticated;
do $$
begin
  if public.get_my_brand_application_acceptance_receipt(
      'ae000000-0000-4000-8000-000000000002',
      'ae000000-0000-4000-8000-000000000001',
      current_setting('cosign.test.accept_receipt_workspace')::uuid,
      1, 'submitted', 'ae000000-0000-4000-8000-000000000004'
    ) is not null then
    raise exception 'revoked reviewer retained acceptance receipt access';
  end if;
end;
$$;
reset role;

rollback;
select 'brand_application_acceptance_receipt PASS' as result;

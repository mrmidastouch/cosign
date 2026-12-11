-- Rollback-only acceptance for exact completion receipts bound to the signed
-- contract version. The supported on-completion fixture creates one local
-- obligation only; no provider event, wallet entry, or payment is made.
begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id) values
  ('dc000000-0000-4000-8000-000000000001'),
  ('dc000000-0000-4000-8000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'dc100000-0000-4000-8000-000000000001', 'creator',
  'completion_receipt_creator', 'Completion Receipt Creator',
  'dc000000-0000-4000-8000-000000000001', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  'dc000000-0000-4000-8000-000000000001',
  'dc100000-0000-4000-8000-000000000001'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state, pitch
)
select 'dc200000-0000-4000-8000-000000000001', campaign.id, 1,
  'dc000000-0000-4000-8000-000000000001',
  'dc100000-0000-4000-8000-000000000001', 'accepted', 'completion receipt fixture'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select 'dc300000-0000-4000-8000-000000000001', application.id,
  application.campaign_id, application.campaign_version, campaign.brand_workspace_id,
  application.creator_user_id, application.creator_profile_id, 'in_progress', 2,
  '00000000-0000-0000-0000-000000000006'
from public.campaign_applications application
join public.campaigns campaign on campaign.id = application.campaign_id
where application.id = 'dc200000-0000-4000-8000-000000000001';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values
  ('dc300000-0000-4000-8000-000000000001', 1, 'signed',
   '{"flat_pay_minor":12000,"currency_code":"USD","commission_terms":null,"draft_terms":{"payment_schedule":"weekly"}}',
   'completion-receipt-test-v1', '00000000-0000-0000-0000-000000000006', now() - interval '2 days', now() - interval '2 days'),
  ('dc300000-0000-4000-8000-000000000001', 2, 'signed',
   '{"flat_pay_minor":12000,"currency_code":"USD","commission_terms":null,"draft_terms":{"payment_schedule":"on_completion"}}',
   'completion-receipt-test-v2', '00000000-0000-0000-0000-000000000006', now(), now());
insert into public.deal_deliverables (
  deal_id, campaign_item_id, position, title, state, current_version, reviewed_version, review_started_at
) values (
  'dc300000-0000-4000-8000-000000000001', 'dc600000-0000-4000-8000-000000000001',
  1, 'Approved work for the signed agreement', 'approved', 1, 1, now()
);

-- Delegate has a narrowly assigned deliverable approval scope for this campaign.
insert into public.brand_memberships (workspace_id, user_id, role)
select campaign.brand_workspace_id, 'dc000000-0000-4000-8000-000000000002', 'member'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_approve_deliverables, updated_by_user_id
)
select campaign.brand_workspace_id, 'dc000000-0000-4000-8000-000000000002', true,
  '00000000-0000-0000-0000-000000000006'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select campaign.brand_workspace_id, 'dc000000-0000-4000-8000-000000000002', campaign.id,
  '00000000-0000-0000-0000-000000000006'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';

-- A pre-existing version-one receipt remains readable after the deal advances
-- to version two; it cannot satisfy same-version evidence for Brand approval.
insert into cosign_private.deal_completion_requests (
  actor_user_id, request_id, operation, deal_id, expected_stage,
  resulting_stage, contract_version
) values (
  'dc000000-0000-4000-8000-000000000001',
  'dc400000-0000-4000-8000-000000000001', 'mark_complete',
  'dc300000-0000-4000-8000-000000000001', 'in_progress',
  'creator_marked_complete', 1
);

-- Confirm the base tables and functions stay private; the receipt APIs are
-- authenticated-only and expose no direct ledger access.
select pg_catalog.set_config('cosign.test.completion_workspace', brand_workspace_id::text, true)
from public.deals where id = 'dc300000-0000-4000-8000-000000000001';
do $$
begin
  if has_table_privilege('authenticated', 'cosign_private.deal_completion_requests', 'select,insert,update,delete')
      or has_table_privilege('anon', 'cosign_private.deal_completion_requests', 'select,insert,update,delete')
      or has_function_privilege('anon', 'public.get_my_deal_completion_receipt(uuid,text,uuid,integer)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_deal_completion_receipt(uuid,text,uuid,integer)', 'execute')
      or has_function_privilege('anon', 'public.submit_my_deal_completion_action(uuid,text,uuid,integer)', 'execute')
      or has_function_privilege('anon', 'public.get_my_deal_completion_status(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_deal_completion_status(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.submit_my_deal_completion_action(uuid,text,uuid,integer)', 'execute') then
    raise exception 'completion receipt API grants are not least-privilege';
  end if;
end;
$$;

-- Old contract version cannot mutate the stage, receipt table, or audit log.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_blocked boolean := false;
begin
  if not exists (select 1 from public.get_my_deal_completion_status('dc300000-0000-4000-8000-000000000001') status
      where status.workspace_id is null and status.deal_stage = 'in_progress'
        and status.contract_version = 2 and status.deliverables_approved and status.can_submit) then
    raise exception 'Creator completion status did not select the current signed agreement';
  end if;
  begin
    perform public.submit_my_deal_completion_action(
      'dc300000-0000-4000-8000-000000000001', 'mark_complete',
      'dc400000-0000-4000-8000-000000000002', 1
    );
  exception when serialization_failure then
    if sqlerrm <> 'deal_completion_contract_changed' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'stale contract version was accepted'; end if;
end;
$$;
reset role;
do $$
begin
  if (select stage from public.deals where id = 'dc300000-0000-4000-8000-000000000001') <> 'in_progress'
      or exists (select 1 from cosign_private.deal_completion_requests
        where actor_user_id = 'dc000000-0000-4000-8000-000000000001'
          and request_id = 'dc400000-0000-4000-8000-000000000002')
      or exists (select 1 from public.audit_events
        where request_id = 'dc400000-0000-4000-8000-000000000002'
          and action in ('deal_completion_marked', 'deal_completion_approved')) then
    raise exception 'stale version rejection mutated stage, receipt, or audit';
  end if;
end;
$$;

-- Brand approval is denied until the creator has confirmed the exact current
-- version; the legacy version-one row above does not count as that evidence.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_blocked boolean := false;
begin
  if not exists (select 1 from public.get_my_deal_completion_status(
      'dc300000-0000-4000-8000-000000000001', current_setting('cosign.test.completion_workspace')::uuid
    ) status where status.contract_version = 2 and not status.can_submit) then
    raise exception 'Brand status approved without current Creator confirmation';
  end if;
  begin
    perform public.get_my_deal_completion_status('dc300000-0000-4000-8000-000000000001');
    raise exception 'Brand reviewer received Creator-scoped status';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
  end;
  begin
    perform public.get_my_deal_completion_status('dc300000-0000-4000-8000-000000000001', gen_random_uuid());
    raise exception 'Brand reviewer received status for a different workspace';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
  end;
  begin
    perform public.submit_my_deal_completion_action(
      'dc300000-0000-4000-8000-000000000001', 'approve_completion',
      'dc500000-0000-4000-8000-000000000001', 2
    );
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_completion_creator_confirmation_required' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'legacy or absent creator evidence approved the current version'; end if;
end;
$$;
reset role;
do $$
begin
  if (select stage from public.deals where id = 'dc300000-0000-4000-8000-000000000001') <> 'in_progress'
      or exists (select 1 from cosign_private.deal_completion_requests
        where actor_user_id = 'dc000000-0000-4000-8000-000000000002'
          and request_id = 'dc500000-0000-4000-8000-000000000001') then
    raise exception 'premature Brand attempt changed deal or receipt';
  end if;
end;
$$;

-- Creator marks the current signed contract. Exact retry returns the original
-- receipt, while wrong operation or version reuse of that request is rejected.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_first record; v_retry record; v_blocked boolean := false;
begin
  select * into v_first from public.submit_my_deal_completion_action(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000003', 2
  );
  select * into v_retry from public.submit_my_deal_completion_action(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000003', 2
  );
  if v_first.request_id <> 'dc400000-0000-4000-8000-000000000003'
      or v_first.contract_version <> 2
      or v_first.resulting_stage <> 'creator_marked_complete'
      or v_retry.resulting_stage <> v_first.resulting_stage then
    raise exception 'Creator completion receipt or exact retry is wrong';
  end if;
  begin
    perform public.submit_my_deal_completion_action(
      'dc300000-0000-4000-8000-000000000001', 'approve_completion',
      'dc400000-0000-4000-8000-000000000003', 2
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'same request ID was reusable for another operation'; end if;
  v_blocked := false;
  begin
    perform public.submit_my_deal_completion_action(
      'dc300000-0000-4000-8000-000000000001', 'mark_complete',
      'dc400000-0000-4000-8000-000000000003', 1
    );
  exception when unique_violation then
    if sqlerrm <> 'deal_completion_request_conflict' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'same request ID was reusable for another version'; end if;
end;
$$;
reset role;

-- The Brand delegate's explicit campaign assignment can approve version two.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_first record; v_retry record;
begin
  if not exists (select 1 from public.get_my_deal_completion_status(
      'dc300000-0000-4000-8000-000000000001', current_setting('cosign.test.completion_workspace')::uuid
    ) status where status.deal_stage = 'creator_marked_complete'
      and status.contract_version = 2 and status.can_submit
      and not (to_jsonb(status) ?| array['amount_minor','currency_code','obligation_id'])) then
    raise exception 'Assigned reviewer could not read completion readiness without budget fields';
  end if;
  begin
    perform public.get_deal_payment_preflight('dc300000-0000-4000-8000-000000000001');
    raise exception 'Completion reviewer also received unrelated payment status';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
  select * into v_first from public.submit_my_deal_completion_action(
    'dc300000-0000-4000-8000-000000000001', 'approve_completion',
    'dc500000-0000-4000-8000-000000000002', 2
  );
  select * into v_retry from public.submit_my_deal_completion_action(
    'dc300000-0000-4000-8000-000000000001', 'approve_completion',
    'dc500000-0000-4000-8000-000000000002', 2
  );
  if v_first.resulting_stage <> 'payment_due'
      or v_first.contract_version <> 2
      or v_first.payment_blocker is not null
      or v_first.obligation_id is null
      or v_retry.resulting_stage <> v_first.resulting_stage
      or v_retry.obligation_id <> v_first.obligation_id then
    raise exception 'Brand approval receipt/retry mismatch: first stage %, version %, blocker %, obligation %, retry stage %, retry obligation %',
      v_first.resulting_stage, v_first.contract_version, v_first.payment_blocker,
      v_first.obligation_id, v_retry.resulting_stage, v_retry.obligation_id;
  end if;
end;
$$;
reset role;

-- Stage advancement does not erase the original Creator receipt. A legacy
-- version-one receipt is also still readable, but never counts as version two.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_receipt record; v_found boolean;
begin
  select * into v_receipt from public.get_my_deal_completion_receipt(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000003', 2
  );
  if not found or v_receipt.resulting_stage <> 'creator_marked_complete'
      or v_receipt.current_stage <> 'payment_due' or v_receipt.contract_version <> 2 then
    raise exception 'exact Creator receipt was lost after deal stage advanced';
  end if;
  select * into v_receipt from public.get_my_deal_completion_receipt(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000001', 1
  );
  if not found or v_receipt.contract_version <> 1 then
    raise exception 'pre-existing legacy completion receipt was not preserved';
  end if;
  select * into v_receipt from public.get_my_deal_completion_receipt(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000003', 1
  );
  if found then raise exception 'receipt lookup returned a mismatched contract version'; end if;
  select * into v_receipt from public.get_my_deal_completion_receipt(
    'dc300000-0000-4000-8000-000000000001', 'mark_complete',
    'dc400000-0000-4000-8000-000000000099', 2
  );
  if found then raise exception 'receipt lookup returned a nonexistent request'; end if;
end;
$$;
reset role;

-- A delegated non-Creator cannot read the Creator receipt. Revoking the exact
-- Brand assignment also denies receipt reads and future mutations.
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_blocked boolean := false;
begin
  begin
    perform * from public.get_my_deal_completion_receipt(
      'dc300000-0000-4000-8000-000000000001', 'mark_complete',
      'dc400000-0000-4000-8000-000000000003', 2
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'Brand delegate read Creator-only receipt'; end if;
end;
$$;
reset role;
update public.brand_workspace_member_access access
  set can_approve_deliverables = false, access_version = access_version + 1
  where access.user_id = 'dc000000-0000-4000-8000-000000000002'
    and access.workspace_id = (select deal.brand_workspace_id from public.deals deal
      where deal.id = 'dc300000-0000-4000-8000-000000000001');
select pg_catalog.set_config('request.jwt.claim.sub', 'dc000000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claims', '{"sub":"dc000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_blocked boolean := false;
begin
  begin
    perform * from public.get_my_deal_completion_receipt(
      'dc300000-0000-4000-8000-000000000001', 'approve_completion',
      'dc500000-0000-4000-8000-000000000002', 2
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'revoked Brand permission retained receipt access'; end if;
  begin
    perform public.get_my_deal_completion_status(
      'dc300000-0000-4000-8000-000000000001', current_setting('cosign.test.completion_workspace')::uuid
    );
    raise exception 'revoked Brand reviewer retained completion status';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
  end;
  v_blocked := false;
  begin
    perform public.submit_my_deal_completion_action(
      'dc300000-0000-4000-8000-000000000001', 'approve_completion',
      'dc500000-0000-4000-8000-000000000003', 2
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'revoked Brand permission mutated deal'; end if;
end;
$$;
reset role;

do $$
begin
  if (select stage from public.deals where id = 'dc300000-0000-4000-8000-000000000001') <> 'payment_due'
      or (select count(*) from cosign_private.deal_completion_requests
        where deal_id = 'dc300000-0000-4000-8000-000000000001'
          and request_id in ('dc400000-0000-4000-8000-000000000003','dc500000-0000-4000-8000-000000000002')) <> 2
      or (select count(*) from public.audit_events
        where subject_id = 'dc300000-0000-4000-8000-000000000001'
          and action in ('deal_completion_marked','deal_completion_approved')) <> 2
      or (select count(*) from public.deal_payment_obligations
        where deal_id = 'dc300000-0000-4000-8000-000000000001'
          and contract_version = 2 and amount_minor = 12000 and currency_code = 'USD') <> 1
      or (select count(*) from cosign_private.deal_payment_events event
        join public.deal_payment_obligations obligation on obligation.id = event.obligation_id
        where obligation.deal_id = 'dc300000-0000-4000-8000-000000000001'
          and event.event_type = 'obligation_created') <> 1
      or exists (select 1 from cosign_private.deal_payment_events event
        join public.deal_payment_obligations obligation on obligation.id = event.obligation_id
        where obligation.deal_id = 'dc300000-0000-4000-8000-000000000001'
          and (event.provider_code is not null
            or event.event_type in ('funds_received', 'funds_cleared', 'funding_returned_to_brand')))
      or exists (select 1 from cosign_private.creator_wallet_ledger_entries
        where deal_id = 'dc300000-0000-4000-8000-000000000001')
      or (select count(*) from public.audit_events audit
        join public.deal_payment_obligations obligation on obligation.id = audit.subject_id
        where obligation.deal_id = 'dc300000-0000-4000-8000-000000000001'
          and obligation.contract_version = 2
          and audit.actor_user_id = 'dc000000-0000-4000-8000-000000000002'
          and audit.action = 'deal_payment_cycle_created') <> 1 then
    raise exception 'completion/payment retry duplicated local obligation or money-side effects';
  end if;
end;
$$;

rollback;
select 'deal_completion_receipts_and_version PASS' as result;

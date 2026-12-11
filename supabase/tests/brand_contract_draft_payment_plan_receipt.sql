-- Run after 20261128001100_brand_draft_spend_blocker_order.sql in
-- the ordered disposable migration database. All writes are rollback-scoped.
begin;
set local timezone = 'UTC';
set constraints deals_current_contract_version_fk deferred;

update cosign_private.deal_contract_lifecycle_config set enabled = false where singleton;

do $$
begin
  if has_function_privilege('anon',
        'public.get_my_brand_contract_draft_payment_plan_receipt(uuid,integer,uuid,text,jsonb,text)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_brand_contract_draft_payment_plan_receipt(uuid,integer,uuid,text,jsonb,text)',
        'execute') then
    raise exception 'draft payment-plan receipt grants are wrong';
  end if;
end;
$$;

-- Use a dedicated synthetic Creator/deal and an assigned Brand editor with
-- both budget permissions. Do not depend on later state of the shared deal
-- fixtures used by send/countersign/payment regressions.
insert into auth.users (id) values
  ('b8200000-0000-4000-8000-000000000001'),
  ('b8200000-0000-4000-8000-000000000005');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'b8200000-0000-4000-8000-000000000002', 'creator',
  'draft_receipt_test_creator', 'Draft Receipt Test Creator',
  'b8200000-0000-4000-8000-000000000001', pg_catalog.clock_timestamp()
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values (
  'b8200000-0000-4000-8000-000000000001',
  'b8200000-0000-4000-8000-000000000002', 'complete'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
)
select
  'b8200000-0000-4000-8000-000000000003', source.campaign_id,
  source.campaign_version, 'b8200000-0000-4000-8000-000000000001',
  'b8200000-0000-4000-8000-000000000002', 'accepted',
  'Disposable payment-plan receipt fixture'
from public.deals source
where source.application_id = 'a9300000-0000-0000-0000-000000000091';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select
  'b8200000-0000-4000-8000-000000000004', application.id,
  application.campaign_id, application.campaign_version,
  source.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'contract_pending', 1,
  '00000000-0000-0000-0000-000000000026'
from public.campaign_applications application
join public.deals source
  on source.application_id = 'a9300000-0000-0000-0000-000000000091'
where application.id = 'b8200000-0000-4000-8000-000000000003';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, created_by_user_id
) values (
  'b8200000-0000-4000-8000-000000000004', 1, 'draft_generated',
  '{"flat_pay_minor":10001,"currency_code":"USD","commission_terms":null,"draft_terms":{"payment_schedule":"weekly"}}'::jsonb,
  '00000000-0000-0000-0000-000000000026'
);

insert into public.brand_memberships (workspace_id, user_id, role)
select deal.brand_workspace_id, 'b8200000-0000-4000-8000-000000000005', 'editor'
from public.deals deal where deal.id = 'b8200000-0000-4000-8000-000000000004';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_edit_campaigns,
  can_review_applications, can_approve_deliverables, can_message_creators,
  can_view_budget, can_manage_spend, can_invite_members, updated_by_user_id
)
select deal.brand_workspace_id, 'b8200000-0000-4000-8000-000000000005',
  true, false, false, true, false, true, true, false,
  '00000000-0000-0000-0000-000000000026'
from public.deals deal where deal.id = 'b8200000-0000-4000-8000-000000000004';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select deal.brand_workspace_id, 'b8200000-0000-4000-8000-000000000005',
  deal.campaign_id, '00000000-0000-0000-0000-000000000026'
from public.deals deal where deal.id = 'b8200000-0000-4000-8000-000000000004';

delete from public.deal_deliverables
where deal_id = 'b8200000-0000-4000-8000-000000000004';
insert into public.deal_deliverables (
  id, deal_id, campaign_item_id, position, title
) values
  ('b8200000-0000-4000-8000-000000000008',
   'b8200000-0000-4000-8000-000000000004',
   'b8200000-0000-4000-8000-000000000006', 1, 'First receipt milestone'),
  ('b8200000-0000-4000-8000-000000000009',
   'b8200000-0000-4000-8000-000000000004',
   'b8200000-0000-4000-8000-000000000007', 2, 'Second receipt milestone');

select set_config('cosign.test.draft_receipt_deal',
  'b8200000-0000-4000-8000-000000000004', true);
select set_config('cosign.test.draft_receipt_utc_today',
  ((pg_catalog.clock_timestamp() at time zone 'UTC')::date)::text, true);
select set_config('cosign.test.draft_receipt_plan', pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object(
    'sequence', 1, 'amount_minor', 5000,
    'due_on', pg_catalog.to_char(current_setting('cosign.test.draft_receipt_utc_today')::date + 7, 'YYYY-MM-DD'),
    'deliverable_ids', pg_catalog.jsonb_build_array('b8200000-0000-4000-8000-000000000008')
  ),
  pg_catalog.jsonb_build_object(
    'sequence', 2, 'amount_minor', 5001,
    'due_on', pg_catalog.to_char(current_setting('cosign.test.draft_receipt_utc_today')::date + 14, 'YYYY-MM-DD'),
    'deliverable_ids', pg_catalog.jsonb_build_array('b8200000-0000-4000-8000-000000000009')
  )
)::text, true);

select set_config('request.jwt.claim.sub',
  'b8200000-0000-4000-8000-000000000005', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.draft_receipt_deal')::uuid;
  v_plan jsonb := current_setting('cosign.test.draft_receipt_plan')::jsonb;
  v_request uuid := 'b8210000-0000-4000-8000-000000000001';
  v_version integer;
  v_receipt integer;
  v_other_plan jsonb;
begin
  select result.contract_version into v_version
  from public.save_brand_contract_draft_payment_plan(
    v_deal, 1, v_request, 'weekly', v_plan,
    '  Pay after each approved milestone.  '
  ) result;
  if v_version is distinct from 2 then
    raise exception 'initial payment-plan save did not append version two';
  end if;

  -- The receipt matches the exact raw saved request while comparing notes in
  -- the same normalized form used by the write RPC.
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, v_request, 'weekly', v_plan,
    '  Pay after each approved milestone.  '
  ) into v_receipt;
  if v_receipt is distinct from 2 then
    raise exception 'exact payment-plan receipt did not return the saved version';
  end if;

  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 2, v_request, 'weekly', v_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt accepted a mismatched expected version';
  end if;
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, v_request, 'monthly', v_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt accepted a mismatched schedule';
  end if;
  v_other_plan := pg_catalog.jsonb_set(
    v_plan, '{1,deliverable_ids}',
    pg_catalog.jsonb_build_array('b8200000-0000-4000-8000-000000000008'), false
  );
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, v_request, 'weekly', v_other_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt accepted mismatched installment allocations';
  end if;
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, v_request, 'weekly', v_plan,
    'Different note under the saved request ID'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt accepted mismatched normalized notes';
  end if;
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, 'b8210000-0000-4000-8000-000000000099', 'weekly', v_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt returned an unknown request ID';
  end if;
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    'ffffffff-ffff-4fff-8fff-ffffffffffff', 1, v_request, 'weekly', v_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt accepted a different deal ID';
  end if;

  -- Save a newer draft version. The first request must still resolve to its
  -- original immutable version after version three becomes current.
  select result.contract_version into v_version
  from public.save_brand_contract_draft_payment_plan(
    v_deal, 2, 'b8210000-0000-4000-8000-000000000002', 'weekly', v_plan,
    'A newer draft note.'
  ) result;
  if v_version is distinct from 3 then
    raise exception 'newer payment-plan draft did not append version three';
  end if;
  if not exists (
    select 1 from public.get_deal_contract_lifecycle_status(v_deal) status
    where status.contract_version = 3 and status.blocker_code = 'legal_approval_required'
      and not status.lifecycle_enabled and not status.can_send
  ) then
    raise exception 'spender should see the current draft while signing remains blocked';
  end if;
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    v_deal, 1, v_request, 'weekly', v_plan,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is distinct from 2 then
    raise exception 'receipt lost its exact saved version after a newer draft';
  end if;
end;
$$;
reset role;

-- A Creator using the same request inputs must not see the Brand receipt.
select set_config('request.jwt.claim.sub',
  'b8200000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_receipt integer;
begin
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    current_setting('cosign.test.draft_receipt_deal')::uuid, 1,
    'b8210000-0000-4000-8000-000000000001', 'weekly',
    current_setting('cosign.test.draft_receipt_plan')::jsonb,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'a non-Brand actor read the saved Brand draft receipt';
  end if;
end;
$$;
reset role;

-- Receipt visibility follows current campaign-scoped budget and spend access,
-- even though the saved request and its historical contract version remain.
update public.brand_workspace_member_access access set can_view_budget = false
from public.deals deal
where deal.id = current_setting('cosign.test.draft_receipt_deal')::uuid
  and access.workspace_id = deal.brand_workspace_id
  and access.user_id = 'b8200000-0000-4000-8000-000000000005';
select set_config('request.jwt.claim.sub',
  'b8200000-0000-4000-8000-000000000005', true);
set local role authenticated;
do $$
declare
  v_receipt integer;
begin
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    current_setting('cosign.test.draft_receipt_deal')::uuid, 1,
    'b8210000-0000-4000-8000-000000000001', 'weekly',
    current_setting('cosign.test.draft_receipt_plan')::jsonb,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt remained visible after budget access was revoked';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access access set can_view_budget = true,
  can_manage_spend = false
from public.deals deal
where deal.id = current_setting('cosign.test.draft_receipt_deal')::uuid
  and access.workspace_id = deal.brand_workspace_id
  and access.user_id = 'b8200000-0000-4000-8000-000000000005';
set local role authenticated;
do $$
declare
  v_receipt integer;
begin
  select public.get_my_brand_contract_draft_payment_plan_receipt(
    current_setting('cosign.test.draft_receipt_deal')::uuid, 1,
    'b8210000-0000-4000-8000-000000000001', 'weekly',
    current_setting('cosign.test.draft_receipt_plan')::jsonb,
    'Pay after each approved milestone.'
  ) into v_receipt;
  if v_receipt is not null then
    raise exception 'receipt remained visible after spend access was revoked';
  end if;
  if not exists (
    select 1 from public.get_deal_contract_lifecycle_status(
      current_setting('cosign.test.draft_receipt_deal')::uuid
    ) status
    where status.contract_version = 3 and status.blocker_code = 'brand_spend_permission_required'
      and not status.lifecycle_enabled and not status.can_send
  ) then
    raise exception 'pending legal policy masked revoked draft spend access';
  end if;
end;
$$;
reset role;

rollback;
select 'brand_contract_draft_payment_plan_receipt PASS' as result;

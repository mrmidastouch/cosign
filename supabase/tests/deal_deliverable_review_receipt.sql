-- Exact Brand deliverable review receipts must be tied to the original
-- reviewer/request payload and current campaign-scoped permission. All deal,
-- submission, review, membership, and audit fixtures roll back.
begin;

select pg_catalog.set_config('cosign.test.review_receipt_deal',
  deal.id::text, true),
  pg_catalog.set_config('cosign.test.review_receipt_workspace',
    deal.brand_workspace_id::text, true),
  pg_catalog.set_config('cosign.test.review_receipt_campaign',
    deal.campaign_id::text, true)
from public.deals deal
where deal.creator_user_id = '00000000-0000-0000-0000-000000000091'
  and exists (
    select 1 from public.deal_deliverables item where item.deal_id = deal.id
  )
order by deal.id limit 1;

do $$
declare
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
  v_creator constant uuid := '00000000-0000-0000-0000-000000000091';
  v_reviewer constant uuid := 'd9500000-0000-4000-8000-000000000001';
  v_other_reviewer constant uuid := 'd9500000-0000-4000-8000-000000000002';
  v_workspace uuid := current_setting('cosign.test.review_receipt_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.review_receipt_campaign')::uuid;
begin
  if v_deal is null or not exists (
      select 1 from public.deals deal
      join public.contract_versions contract
        on contract.deal_id = deal.id
        and contract.version = deal.current_contract_version
      where deal.id = v_deal
        and deal.creator_user_id = v_creator
        and deal.stage = 'in_progress'
        and contract.state = 'signed'
        and contract.signed_at is not null
    ) then
    raise exception 'expected existing Creator deal is not eligible for deliverable review fixtures';
  end if;

  insert into auth.users (id) values (v_reviewer), (v_other_reviewer);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_reviewer, 'editor'), (v_workspace, v_other_reviewer, 'editor');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, can_approve_deliverables,
    updated_by_user_id
  ) values
    (v_workspace, v_reviewer, true, true, '00000000-0000-0000-0000-000000000006'),
    (v_workspace, v_other_reviewer, true, true, '00000000-0000-0000-0000-000000000006');
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values
    (v_workspace, v_reviewer, v_campaign, '00000000-0000-0000-0000-000000000006'),
    (v_workspace, v_other_reviewer, v_campaign, '00000000-0000-0000-0000-000000000006');

  insert into public.deal_deliverables (
    id, deal_id, campaign_item_id, position, title
  ) values (
    'd9600000-0000-4000-8000-000000000001', v_deal,
    'd9600000-0000-4000-8000-000000000002', 50,
    'Review receipt rollback fixture'
  );
end;
$$;

do $$
begin
  if not has_function_privilege(
      'authenticated',
      'public.has_my_deal_deliverable_review_receipt(uuid,uuid,integer,uuid,text,text)',
      'execute'
    ) or has_function_privilege(
      'anon',
      'public.has_my_deal_deliverable_review_receipt(uuid,uuid,integer,uuid,text,text)',
      'execute'
    ) then
    raise exception 'deal deliverable review receipt grants are not authenticated-only';
  end if;
end;
$$;

-- Creator submits version one on the existing signed QA deal.
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000091","role":"authenticated"}', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
  v_item constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_result record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 0, 'd9610000-0000-4000-8000-000000000001',
    'https://creator.example/review-receipt/v1'
  );
  if v_result.state <> 'submitted' or v_result.current_version <> 1 then
    raise exception 'Creator receipt fixture did not submit version one';
  end if;
end;
$$;
reset role;

-- The first authorized Brand reviewer starts review and requests a revision.
select pg_catalog.set_config('request.jwt.claim.sub',
  'd9500000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"d9500000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
  v_item constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_result record;
  v_wrong_deal_result boolean := false;
begin
  if public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 0, 'd9620000-0000-4000-8000-000000000001', 'begin_review'
    ) then
    raise exception 'review-start receipt existed before the mutation';
  end if;
  select * into v_result from public.begin_deal_deliverable_review(
    v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000001'
  );
  if v_result.state <> 'in_review' or v_result.current_version <> 1 then
    raise exception 'Brand did not begin review for version one';
  end if;
  if not public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000001', 'begin_review'
    ) then
    raise exception 'exact review-start receipt was not found';
  end if;

  select * into v_result from public.request_deal_deliverable_revision(
    v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000002',
    'Please improve the caption.'
  );
  if v_result.state <> 'revision_requested' or v_result.current_version <> 1 then
    raise exception 'Brand revision request changed the submission version';
  end if;
  if not public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000002',
      'request_revision', 'Please improve the caption.'
    ) then
    raise exception 'exact revision receipt was not found';
  end if;

  if public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000002',
      'request_revision', 'Please improve the caption in another way.'
    ) or public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000099',
      'request_revision', 'Please improve the caption.'
    ) or public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000002',
      'approve'
    ) or public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000002',
      'request_revision', 'Please improve the caption.'
    ) then
    raise exception 'review receipt accepted a mismatched feedback, request ID, operation, or version';
  end if;
  begin
    v_wrong_deal_result := public.has_my_deal_deliverable_review_receipt(
      'd9690000-0000-4000-8000-000000000099', v_item, 1,
      'd9620000-0000-4000-8000-000000000002', 'request_revision',
      'Please improve the caption.'
    );
  exception when insufficient_privilege then
    -- The supplied deal is outside this reviewer's scope, so the RPC may deny
    -- it with its ordinary 42501 access result instead of returning false.
    v_wrong_deal_result := false;
  end;
  if v_wrong_deal_result or public.has_my_deal_deliverable_review_receipt(
      v_deal, 'd9690000-0000-4000-8000-000000000099', 1,
      'd9620000-0000-4000-8000-000000000002', 'request_revision',
      'Please improve the caption.'
    ) then
    raise exception 'review receipt accepted a mismatched deal or deliverable';
  end if;
end;
$$;
reset role;

-- Creator replaces version one with version two. The old request receipt must
-- still confirm the exact version-one review operation after the newer
-- submission exists.
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000000091","role":"authenticated"}', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
  v_item constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_result record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 1, 'd9610000-0000-4000-8000-000000000002',
    'https://creator.example/review-receipt/v2'
  );
  if v_result.state <> 'resubmitted' or v_result.current_version <> 2 then
    raise exception 'Creator did not create the second submission version';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'd9500000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"d9500000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
  v_item constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_result record;
begin
  if not public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 1, 'd9620000-0000-4000-8000-000000000002',
      'request_revision', 'Please improve the caption.'
    ) then
    raise exception 'older revision receipt was lost after version two was submitted';
  end if;
  if public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000002',
      'request_revision', 'Please improve the caption.'
    ) then
    raise exception 'older revision receipt matched a different expected version';
  end if;

  select * into v_result from public.begin_deal_deliverable_review(
    v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000003'
  );
  if v_result.state <> 'in_review' or v_result.current_version <> 2 then
    raise exception 'Brand did not begin review for version two';
  end if;
  select * into v_result from public.approve_deal_deliverable(
    v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000004'
  );
  if v_result.state <> 'approved' or v_result.current_version <> 2 then
    raise exception 'Brand did not approve the exact reviewed version two';
  end if;
  if not public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000003', 'begin_review'
    ) or not public.has_my_deal_deliverable_review_receipt(
      v_deal, v_item, 2, 'd9620000-0000-4000-8000-000000000004', 'approve'
    ) then
    raise exception 'review-start or approval receipt was missing after successful mutation';
  end if;
end;
$$;
reset role;

-- A different reviewer with the same current campaign-scoped authority cannot
-- claim the first reviewer's committed request.
select pg_catalog.set_config('request.jwt.claim.sub',
  'd9500000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"d9500000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if public.has_my_deal_deliverable_review_receipt(
      current_setting('cosign.test.review_receipt_deal')::uuid,
      'd9600000-0000-4000-8000-000000000001', 2,
      'd9620000-0000-4000-8000-000000000004', 'approve'
    ) then
    raise exception 'different authorized reviewer claimed another actor’s approval receipt';
  end if;
end;
$$;
reset role;

-- Existing membership and campaign assignment remain, but removing explicit
-- deliverable-review authority must stop the same session from probing its
-- saved receipt with the RPC's standard reviewer-denial SQLSTATE.
update public.brand_workspace_member_access
  set can_approve_deliverables = false, access_version = access_version + 1
  where workspace_id = current_setting('cosign.test.review_receipt_workspace')::uuid
    and user_id = 'd9500000-0000-4000-8000-000000000001';
select pg_catalog.set_config('request.jwt.claim.sub',
  'd9500000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"d9500000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare
  v_denied boolean := false;
begin
  begin
    perform public.has_my_deal_deliverable_review_receipt(
      current_setting('cosign.test.review_receipt_deal')::uuid,
      'd9600000-0000-4000-8000-000000000001', 2,
      'd9620000-0000-4000-8000-000000000004', 'approve'
    );
  exception when sqlstate '42501' then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'review receipt remained available after reviewer permission revocation';
  end if;
end;
$$;
reset role;

do $$
declare
  v_item constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_deal uuid := current_setting('cosign.test.review_receipt_deal')::uuid;
begin
  if (select item.state from public.deal_deliverables item
      where item.id = v_item and item.deal_id = v_deal) <> 'approved'
      or (select item.current_version from public.deal_deliverables item
      where item.id = v_item and item.deal_id = v_deal) <> 2
      or (select count(*) from public.deal_deliverable_submissions submission
      where submission.deliverable_id = v_item) <> 2
      or (select count(*) from public.deal_deliverable_review_events event
      where event.deliverable_id = v_item) <> 4 then
    raise exception 'receipt reads or permission revocation changed deliverable workflow state';
  end if;
end;
$$;

rollback;
select 'deal_deliverable_review_receipt PASS' as result;

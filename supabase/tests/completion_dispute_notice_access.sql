-- Run after 20261125001400 on the ordered disposable database.
-- Seed dated case history without invoking contract signing or payments.
begin;

do $$
declare
  v_creator constant uuid := '00000000-0000-0000-0000-000000000001';
  v_reviewer constant uuid := 'f9bd0000-0000-4000-8000-000000000001';
  v_outsider constant uuid := 'f9bd0000-0000-4000-8000-000000000002';
  v_deal public.deals%rowtype;
  v_other_deal uuid;
  v_brand_owner uuid;
  v_deliverable uuid := gen_random_uuid();
  v_old_case uuid := gen_random_uuid();
  v_new_case uuid := gen_random_uuid();
  v_old_open_request uuid := gen_random_uuid();
  v_new_open_request uuid := gen_random_uuid();
  v_response_request uuid := gen_random_uuid();
  v_outcome_request uuid := gen_random_uuid();
  v_old_open_notice uuid := gen_random_uuid();
  v_new_open_notice uuid := gen_random_uuid();
  v_creator_outcome_notice uuid := gen_random_uuid();
  v_brand_response_notice uuid;
  v_brand_outcome_notice uuid;
  v_owner_outcome_notice uuid;
  v_filed_at timestamptz := statement_timestamp() - interval '5 days';
  v_responded_at timestamptz := statement_timestamp() - interval '4 days';
  v_resolved_at timestamptz := statement_timestamp() - interval '3 days';
  v_new_filed_at timestamptz := statement_timestamp() - interval '1 day';
  v_summary constant text := 'The first case required a revision to the original deliverable.';
  v_case record;
  v_notice uuid;
begin
  if has_function_privilege('anon',
    'public.get_my_notified_deal_completion_dispute(uuid,uuid)', 'execute') then
    raise exception 'anonymous sessions can invoke the private completion review lookup';
  end if;

  select deal.* into strict v_deal from public.deals deal
  join public.campaigns campaign on campaign.id = deal.campaign_id
  where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001'
    and deal.creator_user_id = v_creator;
  select id into strict v_other_deal from public.deals
    where id <> v_deal.id and brand_workspace_id = v_deal.brand_workspace_id
    order by id limit 1;
  select user_id into strict v_brand_owner from public.brand_memberships
    where workspace_id = v_deal.brand_workspace_id and role = 'owner' and revoked_at is null;

  insert into auth.users (id) values (v_reviewer), (v_outsider);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_deal.brand_workspace_id, v_reviewer, 'member');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_approve_deliverables, updated_by_user_id
  ) values (v_deal.brand_workspace_id, v_reviewer, true, v_brand_owner);
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values (v_deal.brand_workspace_id, v_reviewer, v_deal.campaign_id, v_brand_owner);
  insert into public.deal_deliverables (
    id, deal_id, campaign_item_id, position, title, state, current_version,
    reviewed_version, review_started_at
  ) values (
    v_deliverable, v_deal.id, gen_random_uuid(), 50, 'Completion review notice fixture',
    'approved', 2, 2, v_new_filed_at
  );
  insert into cosign_private.deal_completion_disputes (
    id, deal_id, creator_user_id, brand_workspace_id, brand_filed_by_user_id,
    contract_version, deliverable_id, deliverable_version, reason_code, brand_statement,
    filed_request_id, filed_at
  ) values (
    v_old_case, v_deal.id, v_creator, v_deal.brand_workspace_id, v_brand_owner,
    v_deal.current_contract_version, v_deliverable, 1, 'scope_mismatch',
    'Please review the original deliverable against the campaign scope.',
    v_old_open_request, v_filed_at
  );

  -- The actual Brand fanout trigger emits the response and resolution notices.
  update cosign_private.deal_completion_disputes set
    status = 'creator_responded', version = 2,
    creator_response = 'My original submission met the first version of the campaign scope.',
    response_request_id = v_response_request, responded_at = v_responded_at
    where id = v_old_case;
  update cosign_private.deal_completion_disputes set
    status = 'brand_upheld', version = 3, outcome = 'brand_upheld',
    resolution_summary = v_summary, resolution_request_id = v_outcome_request,
    resolved_at = v_resolved_at
    where id = v_old_case;
  insert into cosign_private.deal_completion_disputes (
    id, deal_id, creator_user_id, brand_workspace_id, brand_filed_by_user_id,
    contract_version, deliverable_id, deliverable_version, reason_code, brand_statement,
    filed_request_id, filed_at
  ) values (
    v_new_case, v_deal.id, v_creator, v_deal.brand_workspace_id, v_brand_owner,
    v_deal.current_contract_version, v_deliverable, 2, 'quality_concern',
    'Please review the later revision separately from the original case.',
    v_new_open_request, v_new_filed_at
  );
  insert into public.in_app_notifications (
    id, recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
    campaign_id, deal_id, brand_workspace_id, target_path, created_at
  )
  select fixture.id, v_creator, 'creator', fixture.event_type, 'dispute', fixture.request_id,
    v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '/messages', fixture.sent_at
  from (values
    (v_old_open_notice, 'completion_disputed', v_old_open_request, v_filed_at),
    (v_new_open_notice, 'completion_disputed', v_new_open_request, v_new_filed_at),
    (v_creator_outcome_notice, 'dispute_resolved', v_outcome_request, v_resolved_at)
  ) as fixture(id, event_type, request_id, sent_at);
  select id into strict v_brand_response_notice from public.in_app_notifications
    where recipient_user_id = v_reviewer and source_message_id = v_response_request;
  select id into strict v_brand_outcome_notice from public.in_app_notifications
    where recipient_user_id = v_reviewer and source_message_id = v_outcome_request;
  select id into strict v_owner_outcome_notice from public.in_app_notifications
    where recipient_user_id = v_brand_owner and source_message_id = v_outcome_request;

  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  select * into strict v_case from public.get_my_deal_completion_dispute(v_deal.id);
  if v_case.dispute_id <> v_new_case then
    raise exception 'the current case fixture did not advance past the older notice';
  end if;
  select * into strict v_case from public.get_my_notified_deal_completion_dispute(
    v_deal.id, v_new_open_notice);
  if v_case.dispute_id <> v_new_case or v_case.status <> 'open' or not v_case.creator_can_respond then
    raise exception 'the new Creator notice lost its exact active response target';
  end if;
  foreach v_notice in array array[v_old_open_notice, v_creator_outcome_notice] loop
    select * into strict v_case from public.get_my_notified_deal_completion_dispute(v_deal.id, v_notice);
    if v_case.dispute_id <> v_old_case or v_case.deliverable_version <> 1
        or v_case.status <> 'brand_upheld' or v_case.resolution_summary is distinct from v_summary
        or v_case.creator_can_respond then
      raise exception 'the older Creator notice did not open its resolved history';
    end if;
  end loop;
  if exists (select 1 from public.get_my_notified_deal_completion_dispute(v_other_deal, v_old_open_notice))
      or exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, gen_random_uuid()))
      or exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_brand_outcome_notice)) then
    raise exception 'Creator read crossed notice, deal, or recipient identity';
  end if;

  perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
  foreach v_notice in array array[v_brand_response_notice, v_brand_outcome_notice] loop
    select * into strict v_case from public.get_my_notified_deal_completion_dispute(v_deal.id, v_notice);
    if v_case.dispute_id <> v_old_case or v_case.status <> 'brand_upheld'
        or v_case.resolution_summary is distinct from v_summary or v_case.creator_can_respond then
      raise exception 'the assigned Brand reviewer lost the exact original case';
    end if;
  end loop;
  if exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_owner_outcome_notice)) then
    raise exception 'the assigned Brand reviewer opened the owner’s notice';
  end if;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  if exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_old_open_notice))
      or exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_brand_outcome_notice)) then
    raise exception 'an unrelated account accessed another recipient’s case';
  end if;
  reset role;

  -- Keep workspace membership and the notice row while removing campaign access.
  delete from public.brand_workspace_campaign_assignments
    where workspace_id = v_deal.brand_workspace_id and user_id = v_reviewer
      and campaign_id = v_deal.campaign_id;
  perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
  set local role authenticated;
  if exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_brand_response_notice))
      or exists (select 1 from public.get_my_notified_deal_completion_dispute(v_deal.id, v_brand_outcome_notice)) then
    raise exception 'an unassigned Brand reviewer reopened retained notices';
  end if;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  select * into strict v_case from public.get_my_notified_deal_completion_dispute(v_deal.id, v_owner_outcome_notice);
  if v_case.dispute_id <> v_old_case or v_case.status <> 'brand_upheld' then
    raise exception 'Brand owner lost the original resolution after teammate access changed';
  end if;
  reset role;
end;
$$;

rollback;
select 'completion_dispute_notice_access PASS' as result;

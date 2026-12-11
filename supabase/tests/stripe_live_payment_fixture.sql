-- Included inside each rollback-only Stripe live fixture transaction.
create function pg_temp.make_live_payment_fixture(
  p_workspace uuid, p_owner uuid, p_creator uuid, p_due date, p_case text
) returns table (deal_id uuid, campaign_id uuid, obligation_id uuid)
language plpgsql as $$
declare
  v_deal uuid := gen_random_uuid();
  v_campaign uuid := gen_random_uuid();
  v_application uuid := gen_random_uuid();
  v_first_item uuid := gen_random_uuid();
  v_final_item uuid := gen_random_uuid();
  v_first uuid;
  v_final uuid;
  v_obligation uuid;
  v_status record;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  insert into public.campaigns
    (id, brand_workspace_id, kind, visibility, created_by_user_id, create_request_id)
  values (v_campaign, p_workspace, 'ugc', 'invite_only', p_owner, gen_random_uuid());
  insert into public.campaign_versions
    (campaign_id, version, kind, title, flat_pay_minor, currency_code, deliverable_items)
  values (v_campaign, 1, 'ugc', 'Disposable Stripe reservation fixture', 10001, 'USD',
    jsonb_build_array(jsonb_build_object('id', v_first_item, 'title', 'First item', 'instructions', 'Local fixture.'),
      jsonb_build_object('id', v_final_item, 'title', 'Final item', 'instructions', 'Local fixture.')));
  insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
  values (v_campaign, 1, 'instagram', 'new_account');
  update public.campaigns set state = 'published', published_version = 1, published_at = now()
  where id = v_campaign;
  insert into public.campaign_applications
    (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state, pitch)
  select v_application, v_campaign, 1, p_creator, creator.profile_id, 'accepted', 'Disposable payment test'
  from public.creator_accounts creator where creator.user_id = p_creator;
  insert into public.deals
    (id, application_id, campaign_id, campaign_version, brand_workspace_id, creator_user_id, creator_profile_id,
      stage, current_contract_version, accepted_by_user_id)
  select v_deal, application.id, v_campaign, 1, p_workspace, p_creator, application.creator_profile_id,
    'contract_pending', 1, p_owner from public.campaign_applications application where application.id = v_application;
  insert into public.contract_versions (deal_id, version, state, commercial_terms, created_by_user_id)
  values (v_deal, 1, 'draft_generated', jsonb_build_object(
    'campaign_id', v_campaign, 'campaign_version', 1,
    'flat_pay_minor', 10001, 'currency_code', 'USD', 'commission_terms', null
  ), p_owner);
  select item.id into strict v_first from public.deal_deliverables item where item.deal_id = v_deal
    and item.campaign_item_id = v_first_item;
  select item.id into strict v_final from public.deal_deliverables item where item.deal_id = v_deal
    and item.campaign_item_id = v_final_item;

  perform set_config('request.jwt.claim.sub', p_owner::text, true);
  set local role authenticated;
  perform * from public.save_brand_contract_draft_payment_plan(
    v_deal, 1, gen_random_uuid(), 'weekly', jsonb_build_array(
      jsonb_build_object('sequence', 1, 'amount_minor', 5000, 'due_on', p_due,
        'deliverable_ids', array[v_first]),
      jsonb_build_object('sequence', 2, 'amount_minor', 5001, 'due_on', p_due + 7,
        'deliverable_ids', array[v_first, v_final])
    ), 'Disposable Stripe reservation terms.'
  );
  select * into strict v_status from public.get_deal_contract_lifecycle_status(v_deal);
  perform * from public.send_and_sign_deal_contract_for_creator_review(
    v_deal, 2, v_status.signing_policy_version, v_status.terms_sha256,
    'typed_name', 'Disposable Stripe Brand', true, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', p_creator::text, true);
  perform * from public.mark_creator_deal_contract_reviewed(
    v_deal, 2, v_status.signing_policy_version, gen_random_uuid());
  select * into strict v_status from public.get_deal_contract_lifecycle_status(v_deal);
  perform * from public.sign_current_deal_contract(
    v_deal, 2, v_status.signing_policy_version, v_status.terms_sha256, v_status.legal_template_sha256,
    'typed_name', 'Disposable Stripe Creator', true, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', p_owner::text, true);
  perform * from public.start_signed_deal(v_deal, 2, v_status.signing_policy_version,
    'signed_pre_start', gen_random_uuid());

  if p_case = 'canonical' then
    perform set_config('request.jwt.claim.sub', p_creator::text, true);
    perform * from public.submit_deal_deliverable_link(v_deal, v_first, 0, gen_random_uuid(),
      'https://example.test/synthetic-payment-item');
    perform set_config('request.jwt.claim.sub', p_owner::text, true);
    perform * from public.begin_deal_deliverable_review(v_deal, v_first, 1, gen_random_uuid());
    perform * from public.approve_deal_deliverable(v_deal, v_first, 1, gen_random_uuid());
    reset role;
    select obligation.id into strict v_obligation from public.deal_payment_obligations obligation
      where obligation.deal_id = v_deal and obligation.installment_sequence = 1;
  else
    reset role;
    perform set_config('request.jwt.claim.sub', '', true);
    -- Bypass creation only to model an inconsistent legacy materialization.
    -- The signed terms, signatures, and captured artifacts are unmodified.
    if p_case in ('wrong_schedule', 'wrong_due', 'wrong_work') then
      update public.deal_deliverables set state = 'approved', current_version = 1,
        reviewed_version = 1, review_started_at = now() where id = v_first;
    end if;
    insert into public.deal_payment_obligations (
      deal_id, contract_version, amount_minor, currency_code, created_by_user_id,
      installment_sequence, payment_cycle_schedule, installment_due_on, deliverable_ids
    ) values (v_deal, 2, 5000, 'USD', p_owner, 1,
      case when p_case = 'wrong_schedule' then 'biweekly' else 'weekly' end,
      case when p_case = 'wrong_due' then p_due - 1 else p_due end,
      case when p_case = 'wrong_work' then array[]::uuid[] else array[v_first] end
    ) returning id into v_obligation;
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  return query select v_deal, v_campaign, v_obligation;
end;
$$;

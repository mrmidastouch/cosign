begin;
set constraints deals_current_contract_version_fk deferred;

do $$
declare
  v_creator constant uuid := 'b2900000-0000-4000-8000-000000000010';
  v_brand constant uuid := 'b2900000-0000-4000-8000-000000000011';
  v_other_creator constant uuid := 'b2900000-0000-4000-8000-000000000012';
  v_creator_profile constant uuid := 'b2900000-0000-4000-8000-000000000013';
  v_brand_profile constant uuid := 'b2900000-0000-4000-8000-000000000014';
  v_workspace constant uuid := 'b2900000-0000-4000-8000-000000000015';
  v_campaign constant uuid := 'b2900000-0000-4000-8000-000000000016';
  v_application constant uuid := 'b2900000-0000-4000-8000-000000000017';
  v_deal constant uuid := 'b2900000-0000-4000-8000-000000000018';
begin
  insert into auth.users (id) values (v_creator), (v_brand), (v_other_creator);
  insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
    (v_creator_profile, 'creator', 'deliverable_receipt_creator', 'Deliverable receipt Creator', v_creator),
    (v_brand_profile, 'brand', 'deliverable_receipt_brand', 'Deliverable receipt Brand', v_brand);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    values (v_creator, v_creator_profile, 'complete');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
    values (v_workspace, v_brand_profile, v_brand);
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_brand, 'owner');
  insert into public.campaigns (
    id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id
  ) values (v_campaign, v_workspace, 'tiktok_shop', 'invite_only', 'draft', 'closed', v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title)
    values (v_campaign, 1, 'tiktok_shop', 'Deliverable receipt QA');
  insert into public.campaign_shop_details (campaign_id, version) values (v_campaign, 1);
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_creator, v_creator_profile, 'accepted');
  insert into public.deals (
    id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
  ) values (v_deal, v_application, v_campaign, 1, v_workspace, v_creator, v_creator_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
  ) values (v_deal, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}', 'receipt-qa-fixture', v_brand, now(), now());

  perform set_config('cosign.test.deliverable_deal', v_deal::text, true);
  perform set_config('cosign.test.deliverable_creator', v_creator::text, true);
end;
$$;

insert into public.deal_deliverables (id, deal_id, campaign_item_id, position, title)
values
  ('b2900000-0000-4000-8000-000000000001', current_setting('cosign.test.deliverable_deal')::uuid,
   'b2900000-0000-4000-8000-000000000002', 49, 'Local replacement receipt check'),
  ('b2900000-0000-4000-8000-000000000006', current_setting('cosign.test.deliverable_deal')::uuid,
   'b2900000-0000-4000-8000-000000000007', 50, 'Other item on the same deal');

select set_config('request.jwt.claim.sub',
  current_setting('cosign.test.deliverable_creator'), true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := 'b2900000-0000-4000-8000-000000000001';
  v_request uuid := 'b2900000-0000-4000-8000-000000000003';
  v_replacement uuid := 'b2900000-0000-4000-8000-000000000004';
  v_url text := 'https://creator.example/video/First';
  v_result record;
begin
  if public.has_my_deal_deliverable_submission_receipt(v_deal, v_item, 0, v_request, v_url) then
    raise exception 'uncommitted request returned a receipt';
  end if;
  perform public.submit_deal_deliverable_link(v_deal, v_item, 0, v_request, v_url);
  perform public.submit_deal_deliverable_link(
    v_deal, v_item, 1, v_replacement, 'https://creator.example/video/Replacement'
  );
  select * into v_result from public.list_deal_deliverables(v_deal) where deliverable_id = v_item;
  if v_result.current_version is distinct from 2 or jsonb_array_length(v_result.submission_history) <> 1
      or (v_result.submission_history->0->>'request_id')::uuid is distinct from v_replacement then
    raise exception 'normal history exposed a superseded link';
  end if;
  if not public.has_my_deal_deliverable_submission_receipt(v_deal, v_item, 0, v_request, v_url)
      or public.has_my_deal_deliverable_submission_receipt(v_deal, v_item, 1, v_request, v_url)
      or public.has_my_deal_deliverable_submission_receipt(v_deal, v_item, 0, v_replacement, v_url)
      or public.has_my_deal_deliverable_submission_receipt(v_deal, v_item, 0, v_request, lower(v_url))
      or public.has_my_deal_deliverable_submission_receipt(
        'b2900000-0000-4000-8000-000000000005', v_item, 0, v_request, v_url)
      or public.has_my_deal_deliverable_submission_receipt(
        v_deal, 'b2900000-0000-4000-8000-000000000006', 0, v_request, v_url) then
    raise exception 'exact receipt failed to bind the original deal, item, version, request and link';
  end if;
  select * into v_result from public.submit_deal_deliverable_link(v_deal, v_item, 0, v_request, v_url);
  if v_result.current_version is distinct from 1 or v_result.state is distinct from 'submitted' then
    raise exception 'old-backend replay did not return the original acknowledgement';
  end if;
end;
$$;
reset role;

do $$
declare
  v_item uuid := 'b2900000-0000-4000-8000-000000000001';
  v_request uuid := 'b2900000-0000-4000-8000-000000000003';
begin
  if (select count(*) from public.deal_deliverable_submissions where deliverable_id = v_item) <> 2
      or (select count(*) from cosign_private.deal_deliverable_requests where request_id = v_request) <> 1
      or (select count(*) from public.audit_events where request_id = v_request and subject_id = v_item) <> 1
      or has_function_privilege('anon',
        'public.has_my_deal_deliverable_submission_receipt(uuid,uuid,integer,uuid,text)', 'execute') then
    raise exception 'receipt read or replay changed submission history or anonymous access';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  v_actor uuid;
begin
  foreach v_actor in array array[
    'b2900000-0000-4000-8000-000000000011'::uuid,
    'b2900000-0000-4000-8000-000000000012'::uuid
  ] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    if public.has_my_deal_deliverable_submission_receipt(
      current_setting('cosign.test.deliverable_deal')::uuid,
      'b2900000-0000-4000-8000-000000000001', 0,
      'b2900000-0000-4000-8000-000000000003', 'https://creator.example/video/First'
    ) then
      raise exception 'another actor could read a Creator submission receipt';
    end if;
  end loop;
end;
$$;
reset role;
rollback;

select 'deal_deliverable_submission_receipt PASS' as result;

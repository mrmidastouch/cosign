\set ON_ERROR_STOP on

-- Run after scripts/test-campaign-migrations.sh against the disposable
-- cosign_web_acceptance database. All business records below are rolled back.
begin;

do $$
begin
  if current_database() <> 'cosign_web_acceptance' or inet_server_addr() is not null then
    raise exception 'This fixture requires the disposable local acceptance database over a Unix socket';
  end if;
end;
$$;

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000002', true);
set local role authenticated;

do $$
declare
  v_workspace uuid;
  v_campaign uuid;
  v_create uuid := gen_random_uuid();
  v_save uuid := gen_random_uuid();
  v_publish uuid := gen_random_uuid();
  v_version integer;
  v_items jsonb := '[{"id":"eb381218-dfb8-41d5-be28-139ffdb1555a","title":"Caption","instructions":"Write the original caption."}]';
begin
  select w.id into strict v_workspace
  from public.brand_workspaces w join public.profiles p on p.id = w.profile_id
  where p.handle = 'brand_updated';

  v_campaign := public.create_campaign_draft(v_workspace, 'ugc', 'public', v_create);
  if public.create_campaign_draft(v_workspace, 'ugc', 'public', v_create) <> v_campaign then
    raise exception 'Draft creation retry created a different campaign';
  end if;
  v_version := public.save_ugc_campaign_draft_with_creator_requirements(
    p_campaign_id => v_campaign, p_expected_version => 1, p_request_id => v_save,
    p_title => 'Synthetic campaign handoff v2', p_brief => 'Prepare the original caption.',
    p_deliverables_summary => 'One caption', p_flat_pay_minor => 12500, p_currency_code => 'USD',
    p_posting_model => 'Creator posts to an existing account', p_required_platform => 'instagram',
    p_usage_terms => 'Synthetic review only.', p_creator_account_setup => 'existing_account',
    p_account_age_minimum => 'none', p_deliverable_items => v_items
  );
  if v_version <> 2 or public.get_public_campaign_detail(v_campaign) is not null then
    raise exception 'Unpublished draft reached the public reader';
  end if;
  if public.publish_public_campaign(v_campaign, v_version, v_publish) <> v_version
    or public.publish_public_campaign(v_campaign, v_version, v_publish) <> v_version then
    raise exception 'Publication and its exact retry must pin the saved version';
  end if;
  perform set_config('cosign.test.web_handoff_campaign', v_campaign::text, true);
  perform set_config('cosign.test.web_handoff_workspace', v_workspace::text, true);
end;
$$;

reset role;
set local role anon;
do $$
declare
  v_brief jsonb := public.get_public_campaign_detail(
    current_setting('cosign.test.web_handoff_campaign')::uuid, 2);
begin
  if v_brief->>'title' is distinct from 'Synthetic campaign handoff v2'
    or v_brief->'deliverable_items'->0->>'title' is distinct from 'Caption'
    or v_brief->'ugc'->>'creator_account_setup' is distinct from 'existing_account' then
    raise exception 'Anonymous reader did not receive the versioned public terms';
  end if;
end;
$$;

reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000017', true);
set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.web_handoff_campaign')::uuid;
  v_connection uuid;
  v_request uuid := gen_random_uuid();
  v_application uuid;
begin
  select id into strict v_connection from public.creator_social_connections
    where creator_user_id = auth.uid() and platform = 'instagram'
      and ownership_verified_at is not null and state in ('connected', 'healthy');
  v_application := public.submit_campaign_application(v_campaign, 2, array[v_connection],
    'Synthetic fixture application', v_request);
  if public.submit_campaign_application(v_campaign, 2, array[v_connection],
    'Synthetic fixture application', v_request) <> v_application then
    raise exception 'Application retry did not return the original application';
  end if;
  if not exists (select 1 from public.get_creator_application_status(v_campaign, 2)
    where application_id = v_application and application_state = 'submitted') then
    raise exception 'The Creator did not read back the submitted application';
  end if;
  perform set_config('cosign.test.web_handoff_application', v_application::text, true);
end;
$$;

reset role;
select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.web_handoff_campaign')::uuid;
  v_workspace uuid := current_setting('cosign.test.web_handoff_workspace')::uuid;
  v_application uuid := current_setting('cosign.test.web_handoff_application')::uuid;
  v_accept uuid := gen_random_uuid();
  v_deal uuid;
  v_later_version integer;
  v_items jsonb := '[{"id":"87f2dccc-805c-43b1-a473-5c0c50499138","title":"Video","instructions":"Record a new video."}]';
begin
  v_later_version := public.save_ugc_campaign_draft_with_creator_requirements(
    p_campaign_id => v_campaign, p_expected_version => 2, p_request_id => gen_random_uuid(),
    p_title => 'Synthetic campaign handoff v3', p_brief => 'Record a new video.',
    p_deliverables_summary => 'One video', p_flat_pay_minor => 20000, p_currency_code => 'USD',
    p_posting_model => 'Creator posts to an existing account', p_required_platform => 'instagram',
    p_usage_terms => 'Synthetic review only.', p_creator_account_setup => 'existing_account',
    p_account_age_minimum => 'none', p_deliverable_items => v_items
  );
  if v_later_version <> 3 or public.publish_public_campaign(v_campaign, 3, gen_random_uuid()) <> 3 then
    raise exception 'Updated campaign did not advance the published pointer';
  end if;
  if not exists (select 1 from public.get_brand_applicant(v_application, v_campaign)
    where application_id = v_application and campaign_version = 2 and application_state = 'submitted') then
    raise exception 'Earlier application became inaccessible after publication';
  end if;
  if not exists (select 1 from public.list_brand_applicants(v_campaign)
    where application_id = v_application and campaign_version = 2)
    or exists (select 1 from public.list_brand_applicants(v_campaign, 3)
      where application_id = v_application) then
    raise exception 'All-version and published-version applicant queues disagree';
  end if;
  if public.mark_campaign_application_under_review(v_application, v_workspace, 2,
    'submitted', gen_random_uuid()) <> 'under_review' then
    raise exception 'Brand could not open review on the applied version';
  end if;
  v_deal := public.accept_campaign_application(v_application, 'under_review', v_accept);
  if public.accept_campaign_application(v_application, 'under_review', v_accept) <> v_deal then
    raise exception 'Exact acceptance retry did not return the original deal';
  end if;
  if not exists (select 1 from public.get_deal_contract_lifecycle_status(v_deal) as contract
    where contract.contract_state = 'draft_generated'
      and contract.commercial_terms->>'flat_pay_minor' = '12500'
      and contract.commercial_terms->>'campaign_version' = '2') then
    raise exception 'Unsent contract draft did not retain the original compensation';
  end if;
  perform set_config('cosign.test.web_handoff_deal', v_deal::text, true);
end;
$$;

reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000017', true);
set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.web_handoff_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.web_handoff_deal')::uuid;
begin
  if not exists (select 1 from public.get_creator_deal_workspace(v_deal) as deal
    where deal.campaign_version = 2 and deal.title = 'Synthetic campaign handoff v2'
      and deal.deliverable_items->0->>'title' = 'Caption') then
    raise exception 'Creator deal did not retain the applied brief and deliverables';
  end if;
  if public.get_public_campaign_detail(v_campaign, 3)->'deliverable_items'->0->>'title'
      is distinct from 'Video' then
    raise exception 'Public read did not retain the new published brief';
  end if;
  if not exists (select 1 from public.get_deal_contract_lifecycle_status(v_deal) as contract
    where contract.contract_state = 'draft_generated'
      and contract.commercial_terms is null and not contract.can_sign) then
    raise exception 'Unsent Brand contract terms were exposed to the Creator';
  end if;
end;
$$;

rollback;
select 'web_campaign_handoff PASS' as result;

begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e4a0000-0000-4000-8000-000000000001', 'declining-outreach@example.test', now()),
  ('8e4a0000-0000-4000-8000-000000000002', 'expired-outreach@example.test', now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('8e4a0000-0000-4000-8000-000000000011', 'creator', 'outreach_decline_fixture', 'Decline fixture',
    '8e4a0000-0000-4000-8000-000000000001', now()),
  ('8e4a0000-0000-4000-8000-000000000012', 'creator', 'outreach_expire_fixture', 'Expiry fixture',
    '8e4a0000-0000-4000-8000-000000000002', now());

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles
where id in ('8e4a0000-0000-4000-8000-000000000011', '8e4a0000-0000-4000-8000-000000000012');

insert into public.creator_profile_details (profile_id, experience, campaign_types, niches, creative_signature, work_example_urls)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://studio.example/three}'
from public.profiles where id in ('8e4a0000-0000-4000-8000-000000000011', '8e4a0000-0000-4000-8000-000000000012');

do $$
declare
  v_campaign public.campaigns%rowtype;
  v_owner uuid;
  v_creator uuid;
  v_profile uuid;
  v_deal uuid;
  v_request uuid;
  v_action text;
  v_outcome text;
  v_terms jsonb;
  v_test record;
begin
  select campaign.* into strict v_campaign from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand' and campaign.kind = 'ugc'
    and campaign.visibility = 'public' and campaign.state = 'published';

  select user_id into strict v_owner from public.brand_memberships
  where workspace_id = v_campaign.brand_workspace_id and role = 'owner' and revoked_at is null;

  for v_test in select * from (values
    ('8e4a0000-0000-4000-8000-000000000001'::uuid, '8e4a0000-0000-4000-8000-000000000011'::uuid, 'decline', 'declined'),
    ('8e4a0000-0000-4000-8000-000000000002'::uuid, '8e4a0000-0000-4000-8000-000000000012'::uuid, 'accept', 'expired')
  ) as fixture(creator_id, profile_id, response_action, expected_result) loop
    v_creator := v_test.creator_id;
    v_profile := v_test.profile_id;
    v_action := v_test.response_action;
    v_request := gen_random_uuid();
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    v_deal := public.send_campaign_outreach_offer(v_owner, v_campaign.brand_workspace_id,
      v_campaign.id, v_campaign.published_version, v_profile, gen_random_uuid(), gen_random_uuid(),
      'A disposable public campaign invitation.');

    if v_test.expected_result = 'expired' then
      update public.campaign_outreach_offers offer set created_at = now() - interval '1 day', expires_at = now() - interval '1 second'
      from public.deals deal where deal.id = v_deal and offer.id = deal.outreach_offer_id;
    end if;

    select commercial_terms into strict v_terms from public.contract_versions where deal_id = v_deal and version = 1;
    perform set_config('request.jwt.claim.sub', v_creator::text, true);
    begin
      update public.contract_versions set state = 'voided' where deal_id = v_deal and version = 1;
      raise exception 'a pending outreach draft could be voided before the authorized response';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'invalid_contract_lifecycle_transition' then raise; end if;
    end;

    select response.creator_response into strict v_outcome
    from public.respond_to_campaign_outreach_offer(v_deal, 'sent', v_action, v_request) response;
    if v_outcome <> v_test.expected_result then raise exception 'outreach response did not persist'; end if;

    select response.creator_response into strict v_outcome
    from public.respond_to_campaign_outreach_offer(v_deal, 'sent', v_action, v_request) response;
    if v_outcome <> v_test.expected_result or not exists (
      select 1 from public.deals deal join public.contract_versions contract
        on contract.deal_id = deal.id and contract.version = deal.current_contract_version
      where deal.id = v_deal and deal.stage = 'read_only_archive'
        and contract.state = 'voided' and contract.signed_at is null and contract.commercial_terms = v_terms
    ) or (select count(*) from public.audit_events
      where request_id = v_request and actor_user_id = v_creator) <> 1 then
      raise exception 'outreach did not archive and void its unchanged unsigned contract exactly once';
    end if;
  end loop;
end;
$$;

rollback;
select 'outreach_unsigned_contract_void PASS' as result;

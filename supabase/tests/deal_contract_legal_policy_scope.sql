-- Disposable database only. Use normal reachability, agreement and signature
-- RPCs with two Creators on the same campaign, restoring config on rollback.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('5e530000-0000-4000-8000-000000000001', 'scope-one@example.test', now()),
  ('5e530000-0000-4000-8000-000000000002', 'scope-two@example.test', now());
insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
select 'creator', 'scope_fixture_' || right(id::text, 1), 'Disposable Creator', id, now()
from auth.users where email in ('scope-one@example.test', 'scope-two@example.test');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'scope_fixture_%';
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches, creative_signature, work_example_urls
)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://work.example/three}'
from public.profiles where handle like 'scope_fixture_%';

update cosign_private.deal_contract_lifecycle_config
  set active_policy_version = 'test-contract-policy-v1', enabled = true;

do $$
declare
  campaign public.campaigns%rowtype;
  brand_owner uuid;
  creator record;
  new_deal_id uuid;
  existing_signed_deal uuid;
  scope_id uuid;
  scope_version integer;
begin
  select id into strict existing_signed_deal from public.deals
    where application_id = 'a9300000-0000-0000-0000-000000000091';
  if cosign_private.deal_completion_dispute_contract_ready(existing_signed_deal) is distinct from true then
    raise exception 'the existing signed agreement was not ready under its project-wide policy';
  end if;
  select c.* into strict campaign from public.campaigns c
    join public.brand_workspaces w on w.id = c.brand_workspace_id
    join public.profiles profile on profile.id = w.profile_id
    where profile.handle = 'verified_email_brand' and c.kind = 'ugc'
      and c.visibility = 'public' and c.state = 'published';
  select user_id into strict brand_owner from public.brand_memberships
    where workspace_id = campaign.brand_workspace_id and role = 'owner' and revoked_at is null;
  perform set_config('cosign.test.contract_scope.owner', brand_owner::text, true);
  for creator in select id, owner_user_id, right(handle, 1) as fixture
    from public.profiles where handle like 'scope_fixture_%'
  loop
    perform set_config('request.jwt.claim.sub', brand_owner::text, true);
    new_deal_id := public.send_campaign_outreach_offer(brand_owner, campaign.brand_workspace_id,
      campaign.id, campaign.published_version, creator.id, gen_random_uuid(),
      gen_random_uuid(), 'Disposable agreement scope check.');
    perform set_config('request.jwt.claim.sub', creator.owner_user_id::text, true);
    perform * from public.respond_to_campaign_outreach_offer(new_deal_id, 'sent', 'accept', gen_random_uuid());
    perform set_config('request.jwt.claim.sub', brand_owner::text, true);
    if not exists (select 1 from public.deal_deliverables item where item.deal_id = new_deal_id) then
      insert into public.deal_deliverables (deal_id, campaign_item_id, position, title)
      values (new_deal_id, gen_random_uuid(), 1, 'Disposable signed work');
    end if;
    perform public.save_brand_contract_draft_terms(new_deal_id, 1,
      gen_random_uuid(), 'on_completion', 'Disposable agreement terms.');
    if (select can_send from public.get_deal_contract_lifecycle_status(new_deal_id)) is distinct from true then
      raise exception 'project-wide policy did not retain its behavior';
    end if;
    perform set_config('cosign.test.contract_scope.deal_' || creator.fixture, new_deal_id::text, true);
  end loop;

  scope_id := current_setting('cosign.test.contract_scope.deal_1')::uuid;
  select current_contract_version + 1 into strict scope_version from public.deals where id = scope_id;
  perform set_config('cosign.test.contract_scope.version', scope_version::text, true);
  -- Prepare a later unsigned version to verify that the same deal stays closed
  -- until its current version matches the policy.
  insert into public.contract_versions (deal_id, version, commercial_terms, created_by_user_id)
  select scope_id, scope_version, contract.commercial_terms, brand_owner from public.contract_versions contract
    where contract.deal_id = scope_id and contract.version = scope_version - 1;

  insert into cosign_private.deal_contract_legal_policies (
    policy_version, legal_template_version, legal_template, legal_template_sha256,
    consent_statement, consent_statement_sha256, signature_kind, retention_policy_version,
    legal_review_reference, approved_by_user_id, approved_at, scope_deal_id, scope_contract_version
  ) select 'test-exact-agreement-policy', p.legal_template_version, p.legal_template, p.legal_template_sha256,
    p.consent_statement, p.consent_statement_sha256, p.signature_kind, p.retention_policy_version,
    p.legal_review_reference, brand_owner, now(), scope_id, scope_version
  from cosign_private.deal_contract_legal_policies p
  where p.policy_version = 'test-contract-policy-v1';

  update cosign_private.deal_contract_lifecycle_config set active_policy_version = 'test-exact-agreement-policy';
  if (select ready from cosign_private.contract_policy_ready()) is distinct from false
      or has_function_privilege('authenticated', 'cosign_private.contract_policy_ready(uuid,integer)', 'execute') then
    raise exception 'unscoped policy helper or authenticated grant exposed a scoped policy';
  end if;
  begin
    update cosign_private.deal_contract_legal_policies set scope_deal_id = null, scope_contract_version = null
      where policy_version = 'test-exact-agreement-policy';
    raise exception 'the approved policy scope was mutable';
  exception when sqlstate '55000' then
    if sqlerrm <> 'deal_contract_legal_policy_is_immutable' then raise; end if;
  end;
end;
$$;

set local role authenticated;
do $$
declare
  target uuid;
  agreement record;
begin
  for target in values (current_setting('cosign.test.contract_scope.deal_1')::uuid),
      (current_setting('cosign.test.contract_scope.deal_2')::uuid)
  loop
    select * into strict agreement from public.get_deal_contract_lifecycle_status(target);
    if agreement.lifecycle_enabled is distinct from false or agreement.can_send is distinct from false
        or agreement.legal_template is not null or agreement.blocker_code is distinct from 'legal_approval_required' then
      raise exception 'the wrong deal or current agreement version received signing access';
    end if;
    begin
      perform * from public.send_and_sign_deal_contract_for_creator_review(target, agreement.contract_version,
        'test-exact-agreement-policy', agreement.terms_sha256, 'typed_name', 'Disposable Brand', true, gen_random_uuid());
      raise exception 'out-of-scope Brand send was accepted';
    exception when sqlstate '55000' then
      if sqlerrm <> 'contract_lifecycle_legal_approval_required' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

update public.deals set current_contract_version = current_setting('cosign.test.contract_scope.version')::integer
  where id = current_setting('cosign.test.contract_scope.deal_1')::uuid;

set local role authenticated;
do $$
declare
  target uuid := current_setting('cosign.test.contract_scope.deal_1')::uuid;
  approved_version integer := current_setting('cosign.test.contract_scope.version')::integer;
  agreement record;
begin
  select * into strict agreement from public.get_deal_contract_lifecycle_status(target);
  if agreement.can_send is distinct from true or agreement.contract_version is distinct from approved_version
      or agreement.signing_policy_version is distinct from 'test-exact-agreement-policy' then
    raise exception 'the exact agreement did not receive permission to sign';
  end if;
  perform * from public.send_and_sign_deal_contract_for_creator_review(target, approved_version,
    agreement.signing_policy_version, agreement.terms_sha256, agreement.signature_kind,
    'Disposable Brand', true, '5e530000-0000-4000-8000-000000000011');
  perform set_config('request.jwt.claim.sub', '5e530000-0000-4000-8000-000000000001', true);
  perform * from public.mark_creator_deal_contract_reviewed(target, approved_version, agreement.signing_policy_version, gen_random_uuid());
  select * into strict agreement from public.get_deal_contract_lifecycle_status(target);
  if agreement.can_sign is distinct from true then
    raise exception 'exact Creator countersignature unavailable';
  end if;
  perform * from public.sign_current_deal_contract(
    p_deal_id => target,
    p_expected_contract_version => approved_version,
    p_expected_policy_version => agreement.signing_policy_version,
    p_expected_terms_sha256 => agreement.terms_sha256,
    p_expected_template_sha256 => agreement.legal_template_sha256,
    p_signature_kind => agreement.signature_kind,
    p_signature_value => 'Disposable Creator',
    p_consent_accepted => true,
    p_request_id => gen_random_uuid()
  );
  perform * from public.start_signed_deal(target, approved_version, agreement.signing_policy_version, 'signed_pre_start', gen_random_uuid());
end;
$$;
reset role;

do $$
declare
  target uuid := current_setting('cosign.test.contract_scope.deal_1')::uuid;
  other_signed_deal uuid;
begin
  select id into strict other_signed_deal from public.deals
    where application_id = 'a9300000-0000-0000-0000-000000000091';
  if cosign_private.deal_completion_dispute_contract_ready(target) is distinct from true
      or cosign_private.deal_completion_dispute_contract_ready(other_signed_deal) is true then
    raise exception 'dispute policy was unavailable for the exact signed scope or enabled elsewhere';
  end if;
  if (select stage from public.deals where id = target) is distinct from 'in_progress'
      or exists (select 1 from public.deal_payment_obligations where deal_id = target) then
    raise exception 'the scoped agreement did not start cleanly without a payment obligation';
  end if;
end;
$$;

update cosign_private.deal_contract_lifecycle_config set enabled = false;
select set_config('request.jwt.claim.sub', current_setting('cosign.test.contract_scope.owner'), true);
set local role authenticated;
do $$
declare
  target uuid := current_setting('cosign.test.contract_scope.deal_1')::uuid;
  approved_version integer := current_setting('cosign.test.contract_scope.version')::integer;
  signed_copy record;
  retry record;
begin
  select * into strict signed_copy from public.get_signed_deal_contract_record(target);
  select * into strict retry from public.send_and_sign_deal_contract_for_creator_review(target, approved_version,
    signed_copy.signing_policy_version, signed_copy.terms_sha256, 'typed_name', 'Disposable Brand', true,
    '5e530000-0000-4000-8000-000000000011');
  if retry.contract_state is distinct from 'sent' or signed_copy.contract_version is distinct from approved_version
      or signed_copy.creator_signature_value is distinct from 'Disposable Creator' then
    raise exception 'scope closure affected the signed copy or exact replay';
  end if;
end;
$$;
reset role;
rollback;

select 'deal_contract_legal_policy_scope PASS' as result;

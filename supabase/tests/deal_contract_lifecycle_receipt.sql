-- The earlier lifecycle fixture has already sent, signed, and started work.
begin;

update cosign_private.deal_contract_lifecycle_config set enabled = false;

do $$
declare
  v_deal_id uuid;
  v_workspace_id uuid;
  v_campaign_id uuid;
  v_version integer;
  v_terms_hash text;
  v_template_hash text;
  v_policy constant text := 'test-contract-policy-v1';
  v_brand constant uuid := '00000000-0000-0000-0000-000000000026';
  v_send constant uuid := 'f3000000-0000-0000-0000-000000000001';
  v_review constant uuid := 'f3000000-0000-0000-0000-000000000005';
  v_sign constant uuid := 'f3000000-0000-0000-0000-000000000006';
  v_start constant uuid := 'f3000000-0000-0000-0000-000000000007';
begin
  select deal.id, deal.brand_workspace_id, deal.campaign_id, contract.version,
    contract.commercial_terms_sha256, contract.legal_template_sha256
    into strict v_deal_id, v_workspace_id, v_campaign_id, v_version, v_terms_hash, v_template_hash
  from public.deals deal
  join public.contract_versions contract
    on contract.deal_id = deal.id and contract.version = deal.current_contract_version
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';

  if pg_catalog.has_function_privilege('anon',
      'public.get_my_deal_contract_lifecycle_receipt(text,uuid,integer,text,uuid,text,text,text,text,boolean)',
      'EXECUTE') then
    raise exception 'anonymous actors can read receipt matches';
  end if;

  -- The original Brand sender was an editor, before campaign spending scopes
  -- were required. Give the same test actor a current scoped grant below.
  update public.brand_memberships set revoked_at = now()
    where workspace_id = v_workspace_id and user_id = v_brand and role = 'editor';
  if not found then raise exception 'Brand receipt fixture editor is missing'; end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  if public.get_my_deal_contract_lifecycle_receipt('send', v_deal_id, v_version, v_policy,
        v_send, v_terms_hash, null, 'typed_name', 'Brand Test 26', true)
      or public.get_my_deal_contract_lifecycle_receipt('start', v_deal_id, v_version, v_policy, v_start) then
    raise exception 'a revoked Brand member can recover historical requests';
  end if;
  reset role;
  update public.brand_memberships set revoked_at = null
    where workspace_id = v_workspace_id and user_id = v_brand;
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_manage_spend, updated_by_user_id
  ) values (v_workspace_id, v_brand, false, v_brand)
  on conflict (workspace_id, user_id) do update set can_manage_spend = false;
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values (v_workspace_id, v_brand, v_campaign_id, v_brand)
  on conflict (workspace_id, user_id, campaign_id) do nothing;
  set local role authenticated;
  if public.get_my_deal_contract_lifecycle_receipt('send', v_deal_id, v_version, v_policy,
        v_send, v_terms_hash, null, 'typed_name', 'Brand Test 26', true)
      or not public.get_my_deal_contract_lifecycle_receipt('start', v_deal_id, v_version, v_policy, v_start) then
    raise exception 'receipt lookup failed to distinguish send and start permissions';
  end if;
  reset role;
  update public.brand_workspace_member_access set can_manage_spend = true
    where workspace_id = v_workspace_id and user_id = v_brand;
  set local role authenticated;
  if not public.get_my_deal_contract_lifecycle_receipt('send', v_deal_id, v_version, v_policy,
        v_send, v_terms_hash, null, 'typed_name', 'Brand Test 26', true) then
    raise exception 'completed Brand send must remain recoverable with the policy disabled';
  end if;
  if public.get_my_deal_contract_lifecycle_receipt('review', v_deal_id, v_version, v_policy, v_review)
      or public.get_my_deal_contract_lifecycle_receipt('send', v_deal_id, v_version, v_policy,
        v_send, v_terms_hash, null, 'typed_name', 'Altered Brand Name', true) then
    raise exception 'Brand recovered a different actor or signature payload';
  end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000091', true);
  if not public.get_my_deal_contract_lifecycle_receipt('review', v_deal_id, v_version, v_policy, v_review)
      or not public.get_my_deal_contract_lifecycle_receipt('sign', v_deal_id, v_version, v_policy,
        v_sign, v_terms_hash, v_template_hash, 'typed_name', 'Creator Test 91', true) then
    raise exception 'completed Creator review and signature must remain recoverable';
  end if;
  if public.get_my_deal_contract_lifecycle_receipt('review', v_deal_id, v_version + 1, v_policy, v_review)
      or public.get_my_deal_contract_lifecycle_receipt('review', v_deal_id, v_version, 'wrong-policy', v_review)
      or public.get_my_deal_contract_lifecycle_receipt('review', v_deal_id, v_version, v_policy, v_sign)
      or public.get_my_deal_contract_lifecycle_receipt('start', v_deal_id, v_version, v_policy, v_start)
      or public.get_my_deal_contract_lifecycle_receipt('sign', v_deal_id, v_version, v_policy,
        v_sign, v_terms_hash, v_template_hash, 'typed_name', 'Creator Test 91', false) then
    raise exception 'Creator recovered a mismatched agreement action';
  end if;
end;
$$;

rollback;
select 'deal_contract_lifecycle_receipt PASS' as result;

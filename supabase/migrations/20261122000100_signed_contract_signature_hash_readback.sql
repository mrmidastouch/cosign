-- Recompute both composite signature digests before returning a finalized
-- agreement. A digest-shaped value alone does not prove that it belongs to
-- the signature evidence stored for this contract version.

create or replace function public.get_signed_deal_contract_record(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  signing_policy_version text,
  legal_template_version text,
  legal_template text,
  legal_template_sha256 text,
  consent_statement text,
  consent_statement_sha256 text,
  commercial_terms_json text,
  terms_sha256 text,
  brand_signature_kind text,
  brand_signature_value text,
  brand_signature_sha256 text,
  brand_signed_at timestamptz,
  creator_signature_kind text,
  creator_signature_value text,
  creator_signature_sha256 text,
  creator_signed_at timestamptz
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_brand cosign_private.deal_contract_brand_signature_evidence%rowtype;
  v_creator cosign_private.deal_contract_signature_evidence%rowtype;
  v_brand_signature_hash text;
  v_creator_signature_hash text;
  v_is_party boolean := false;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_contract_request' using errcode = '22023';
  end if;

  select deal.* into v_deal
  from public.deals deal
  where deal.id = p_deal_id;
  if not found then
    raise exception 'signed_contract_unavailable' using errcode = '42501';
  end if;
  v_is_party := v_actor = v_deal.creator_user_id or
    cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'view_budget', v_deal.campaign_id
    );
  if not v_is_party then
    raise exception 'signed_contract_unavailable' using errcode = '42501';
  end if;

  select contract.* into v_contract
  from public.contract_versions contract
  where contract.deal_id = v_deal.id
    and contract.version = v_deal.current_contract_version;
  if not found or v_contract.state not in (
    'signed'::public.cosign_contract_state,
    'completed_archive'::public.cosign_contract_state
  ) or v_contract.signed_at is null or v_contract.signing_policy_version is null then
    raise exception 'signed_contract_unavailable' using errcode = '55000';
  end if;

  select artifact.* into v_artifact
  from cosign_private.deal_contract_lifecycle_artifacts artifact
  where artifact.deal_id = v_deal.id
    and artifact.contract_version = v_contract.version;
  select evidence.* into v_brand
  from cosign_private.deal_contract_brand_signature_evidence evidence
  where evidence.deal_id = v_deal.id
    and evidence.contract_version = v_contract.version;
  select evidence.* into v_creator
  from cosign_private.deal_contract_signature_evidence evidence
  where evidence.deal_id = v_deal.id
    and evidence.contract_version = v_contract.version;

  -- These layouts intentionally mirror the immutable evidence written by the
  -- Brand countersign and Creator signing RPCs. The Creator digest omits the
  -- signature kind and template hash because those were not part of its
  -- original canonical digest.
  v_brand_signature_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_brand.signer_user_id::text || '|' || v_brand.deal_id::text || '|'
      || v_brand.contract_version::text || '|' || v_brand.policy_version || '|'
      || v_brand.terms_sha256 || '|' || v_brand.legal_template_sha256 || '|'
      || v_brand.consent_statement_sha256 || '|' || v_brand.signature_kind || '|'
      || v_brand.signature_value || '|' || v_brand.consent_accepted::text || '|'
      || v_brand.request_id::text,
    'UTF8'
  )), 'hex');
  v_creator_signature_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_creator.signer_user_id::text || '|' || v_creator.deal_id::text || '|'
      || v_creator.contract_version::text || '|' || v_creator.policy_version || '|'
      || v_creator.terms_sha256 || '|' || v_creator.consent_statement_sha256 || '|'
      || v_creator.signature_value || '|' || v_creator.request_id::text,
    'UTF8'
  )), 'hex');

  if v_artifact.deal_id is null
      or v_brand.deal_id is null or v_creator.deal_id is null
      or v_brand.signer_user_id is null or v_creator.signer_user_id is null
      or v_brand.signature_value = '[redacted after account deletion]'
      or v_creator.signature_value = '[redacted after account deletion]'
      or v_artifact.legal_template_sha256 is null
      or v_contract.legal_template_sha256 is null
      or v_contract.commercial_terms_sha256 is null
      or v_artifact.policy_version <> v_contract.signing_policy_version
      or v_contract.legal_template_sha256 <> v_artifact.legal_template_sha256
      or v_contract.commercial_terms_sha256 <> pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_contract.commercial_terms::text, 'UTF8')),
        'hex'
      )
      or v_brand.policy_version <> v_artifact.policy_version
      or v_creator.policy_version <> v_artifact.policy_version
      or v_brand.terms_sha256 <> v_contract.commercial_terms_sha256
      or v_creator.terms_sha256 <> v_contract.commercial_terms_sha256
      or v_brand.legal_template_sha256 <> v_artifact.legal_template_sha256
      or v_creator.legal_template_sha256 <> v_artifact.legal_template_sha256
      or v_brand.consent_statement_sha256 <> v_artifact.consent_statement_sha256
      or v_creator.consent_statement_sha256 <> v_artifact.consent_statement_sha256
      or v_brand.consent_accepted is distinct from true
      or v_creator.consent_accepted is distinct from true
      or v_brand.signature_sha256 is distinct from v_brand_signature_hash
      or v_creator.signature_sha256 is distinct from v_creator_signature_hash then
    raise exception 'signed_contract_evidence_unavailable' using errcode = '55000';
  end if;

  return query select
    v_deal.id,
    v_contract.version,
    v_contract.state,
    v_deal.stage,
    v_artifact.policy_version,
    v_artifact.legal_template_version,
    v_artifact.legal_template,
    v_artifact.legal_template_sha256,
    v_artifact.consent_statement,
    v_artifact.consent_statement_sha256,
    v_contract.commercial_terms::text,
    v_contract.commercial_terms_sha256,
    v_brand.signature_kind,
    v_brand.signature_value,
    v_brand.signature_sha256,
    v_brand.signed_at,
    v_creator.signature_kind,
    v_creator.signature_value,
    v_creator.signature_sha256,
    v_creator.signed_at;
end;
$$;

revoke all on function public.get_signed_deal_contract_record(uuid)
  from public, anon, authenticated;
grant execute on function public.get_signed_deal_contract_record(uuid)
  to authenticated;
comment on function public.get_signed_deal_contract_record(uuid) is
  'Returns a finalized agreement to its Creator or an active Brand member with campaign-scoped view_budget access after verifying the exact contract content and both canonical signature digests.';

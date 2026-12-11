-- Returns a complete, immutable signed agreement record to either deal party.
-- Clients render this verified record as a downloadable PDF; drafts and
-- partially signed contracts are never eligible.

create function public.get_signed_deal_contract_record(p_deal_id uuid)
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
  v_is_party := v_actor = v_deal.creator_user_id or exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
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
      or v_creator.consent_accepted is distinct from true then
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
  'Returns the exact signed version and matching Brand/Creator signature evidence only to an active party on the deal. It never returns drafts or partially signed records.';

-- Preserve the authorized outreach decline and expiry transition under the
-- later contract lifecycle guard. Other contract transitions stay guarded.
create or replace function cosign_private.guard_contract_lifecycle_version_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.state in (
      'sent'::public.cosign_contract_state,
      'creator_review'::public.cosign_contract_state,
      'signed'::public.cosign_contract_state,
      'completed_archive'::public.cosign_contract_state
    ) and (
      new.commercial_terms is distinct from old.commercial_terms
      or new.legal_template_version is distinct from old.legal_template_version
      or new.legal_template_sha256 is distinct from old.legal_template_sha256
      or new.signing_policy_version is distinct from old.signing_policy_version
      or new.commercial_terms_sha256 is distinct from old.commercial_terms_sha256
      or new.sent_at is distinct from old.sent_at
      or (
        new.signed_at is distinct from old.signed_at
        and not (
          old.state = 'creator_review'::public.cosign_contract_state
          and new.state = 'signed'::public.cosign_contract_state
          and old.signed_at is null and new.signed_at is not null
        )
      )
    ) then
    raise exception 'sent_contract_terms_are_immutable' using errcode = '55000';
  end if;

  if new.state is distinct from old.state then
    if old.state = 'draft_generated'::public.cosign_contract_state
        and new.state = 'sent'::public.cosign_contract_state then
      if new.sent_at is null or new.signed_at is not null
          or new.legal_template_version is null
          or new.legal_template_sha256 is null
          or new.signing_policy_version is null
          or new.commercial_terms_sha256 is null
          or not exists (
            select 1 from cosign_private.deal_contract_lifecycle_artifacts artifact
            where artifact.deal_id = new.deal_id
              and artifact.contract_version = new.version
              and artifact.policy_version = new.signing_policy_version
              and artifact.legal_template_version = new.legal_template_version
              and artifact.legal_template_sha256 = new.legal_template_sha256
          ) then
        raise exception 'contract_send_requires_approved_legal_artifact'
          using errcode = '55000';
      end if;
    elsif old.state = 'sent'::public.cosign_contract_state
        and new.state = 'creator_review'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is not null then
        raise exception 'invalid_contract_review_transition' using errcode = '55000';
      end if;
    elsif old.state = 'creator_review'::public.cosign_contract_state
        and new.state = 'signed'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is null
          or not exists (
            select 1 from cosign_private.deal_contract_signature_evidence evidence
            where evidence.deal_id = new.deal_id
              and evidence.contract_version = new.version
              and evidence.policy_version = new.signing_policy_version
              and evidence.terms_sha256 = new.commercial_terms_sha256
          ) then
        raise exception 'contract_sign_requires_creator_evidence'
          using errcode = '55000';
      end if;
    elsif old.state = 'signed'::public.cosign_contract_state
        and new.state = 'completed_archive'::public.cosign_contract_state then
      if new.signed_at is distinct from old.signed_at then
        raise exception 'invalid_contract_archive_transition' using errcode = '55000';
      end if;
    elsif new.state = 'voided'::public.cosign_contract_state and old.state in (
        'draft_generated', 'brand_review', 'sent', 'creator_review', 'negotiating'
      ) then
      -- The response RPC locks the deal and offer, then records the outcome
      -- and archives the deal before voiding its current unsigned version.
      if old.signed_at is not null
          or (pg_catalog.to_jsonb(new) - 'state') is distinct from (pg_catalog.to_jsonb(old) - 'state')
          or not exists (
            select 1
            from public.deals deal
            join public.campaign_outreach_offers offer on offer.id = deal.outreach_offer_id
              and offer.creator_user_id = deal.creator_user_id
              and offer.creator_profile_id = deal.creator_profile_id
              and offer.brand_workspace_id = deal.brand_workspace_id
              and offer.campaign_id = deal.campaign_id
              and offer.campaign_version = deal.campaign_version
            where deal.id = old.deal_id
              and deal.current_contract_version = old.version
              and deal.stage = 'read_only_archive'
              and deal.creator_user_id = auth.uid()
              and offer.state = 'withdrawn_pre_start'
              and (
                (offer.creator_response = 'declined' and offer.creator_response_by_user_id = deal.creator_user_id)
                or (offer.creator_response = 'expired' and offer.expires_at <= pg_catalog.clock_timestamp())
              )
          )
          or exists (
            select 1 from public.contract_versions version
            where version.deal_id = old.deal_id and version.state in ('signed', 'completed_archive')
          ) then
        raise exception 'invalid_contract_lifecycle_transition' using errcode = '55000';
      end if;
    else
      raise exception 'invalid_contract_lifecycle_transition'
        using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_contract_lifecycle_version_update()
  from public, anon, authenticated;

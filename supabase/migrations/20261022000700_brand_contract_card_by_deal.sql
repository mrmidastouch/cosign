-- Resolve one exact deal for the immediate Brand applicant-accept handoff.
-- The paginated contracts feed is intentionally chronological; an accepted deal
-- may be older than its first page when recovery happens later.
create function public.get_brand_contract_card(
  p_workspace_id uuid,
  p_deal_id uuid
)
returns table (
  deal_id uuid,
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  campaign_kind public.cosign_campaign_type,
  campaign_title text,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  deliverables_summary text,
  due_at timestamptz,
  deal_stage public.cosign_deal_stage,
  contract_version integer,
  contract_state public.cosign_contract_state,
  payment_schedule text,
  additional_terms text,
  accepted_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_deal_id is null then
    raise exception 'invalid_brand_contract_card_request'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_contract_workspace_unavailable'
      using errcode = '42501';
  end if;

  return query
    select deal.id, deal.creator_profile_id, profile.handle,
      profile.display_name, campaign_version.kind,
      contract.commercial_terms ->> 'title',
      nullif(contract.commercial_terms ->> 'flat_pay_minor', '')::bigint,
      contract.commercial_terms ->> 'currency_code',
      contract.commercial_terms ->> 'commission_terms',
      contract.commercial_terms ->> 'deliverables_summary',
      nullif(contract.commercial_terms ->> 'due_at', '')::timestamptz,
      deal.stage, contract.version, contract.state,
      contract.commercial_terms #>> '{draft_terms,payment_schedule}',
      contract.commercial_terms #>> '{draft_terms,additional_terms}',
      deal.accepted_at
    from public.deals deal
    join public.contract_versions contract
      on contract.deal_id = deal.id
        and contract.version = deal.current_contract_version
    join public.campaign_versions campaign_version
      on campaign_version.campaign_id = deal.campaign_id
        and campaign_version.version = deal.campaign_version
    join public.profiles profile on profile.id = deal.creator_profile_id
    where deal.brand_workspace_id = p_workspace_id
      and deal.id = p_deal_id;
end;
$$;
revoke all on function public.get_brand_contract_card(uuid, uuid)
  from public, anon;
grant execute on function public.get_brand_contract_card(uuid, uuid)
  to authenticated;

comment on function public.get_brand_contract_card(uuid, uuid) is
  'Returns one narrow current contract card after confirming active Brand workspace membership.';

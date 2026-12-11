-- Return only the pinned campaign identity needed to validate a Brand's
-- contract snapshot before signature. Commercial terms stay in the existing
-- lifecycle RPC and require the same campaign-scoped budget permission.
begin;

create function public.get_brand_contract_campaign_identity(
  p_workspace_id uuid,
  p_deal_id uuid
)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  campaign_kind public.cosign_campaign_type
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
    raise exception 'invalid_brand_contract_identity_request'
      using errcode = '22023';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version, version.kind
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    where deal.id = p_deal_id
      and deal.brand_workspace_id = p_workspace_id
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'view_budget', deal.campaign_id
      );
end;
$$;

revoke all on function public.get_brand_contract_campaign_identity(uuid, uuid)
  from public, anon;
grant execute on function public.get_brand_contract_campaign_identity(uuid, uuid)
  to authenticated;

comment on function public.get_brand_contract_campaign_identity(uuid, uuid) is
  'Returns only the exact deal-pinned campaign identity to an active Brand member with campaign-scoped budget access.';

commit;

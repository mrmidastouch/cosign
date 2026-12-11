-- Resolve a specific Creator-owned deal card for a notification deep link.
-- The list RPC is deliberately keyset-paginated, so a valid older invitation
-- may not be present on the first page when the Creator opens its notice.
-- This reader returns no row for another user's deal and exposes no private
-- contract, payment, message, or application records.

create function public.get_creator_deal_card(p_deal_id uuid)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  accepted_at timestamptz,
  deal_stage public.cosign_deal_stage,
  campaign_type public.cosign_campaign_type,
  title text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text,
  brand_avatar_path text,
  deal_origin text,
  outreach_offer_state public.cosign_outreach_offer_state,
  creator_response text,
  outreach_expires_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_creator_deal_query' using errcode = '22023';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      deal.accepted_at, deal.stage, version.kind, version.title,
      brand.id, brand.handle, brand.display_name, brand.avatar_path,
      case when deal.outreach_offer_id is null
        then 'campaign_application' else 'brand_outreach' end,
      offer.state,
      case
        when offer.creator_response = 'pending'
          and offer.expires_at <= pg_catalog.statement_timestamp()
          then 'expired'
        else offer.creator_response
      end,
      offer.expires_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    left join public.campaign_outreach_offers offer
      on offer.id = deal.outreach_offer_id
        and offer.creator_user_id = v_actor
    where deal.id = p_deal_id
      and deal.creator_user_id = v_actor;
end;
$$;
revoke all on function public.get_creator_deal_card(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_deal_card(uuid)
  to authenticated;

comment on function public.get_creator_deal_card(uuid) is
  'Returns one deal-list card only to its Creator owner for exact notification routing; returns no row for other accounts.';

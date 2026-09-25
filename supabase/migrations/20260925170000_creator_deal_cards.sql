-- Creator Deals lists accepted work only, from the canonical deal relation.
-- Forward intent: stable, private pagination with a pinned campaign title and
-- Brand identity even after the public listing stops accepting applications.
-- No private Brand contract draft or Pending/Passed application appears here.
-- Backfill: none; existing deal rows become readable.
-- RLS: authenticated owner-only definer read; no new table grants/policies.
-- Repair: replace this function in a forward migration.
-- Test: creator_deal_cards.sql covers owner scope, closed listings, privacy,
-- empty states, cursor pagination, and argument limits.

create function public.list_creator_deal_cards(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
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
  brand_avatar_path text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_deal_query' using errcode = '22023';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      deal.accepted_at, deal.stage, version.kind, version.title,
      brand.id, brand.handle, brand.display_name, brand.avatar_path
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where deal.creator_user_id = v_actor
      and (p_before_at is null
        or (deal.accepted_at, deal.id) < (p_before_at, p_before_id))
    order by deal.accepted_at desc, deal.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_creator_deal_cards(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_creator_deal_cards(
  timestamptz, uuid, integer
) to authenticated;

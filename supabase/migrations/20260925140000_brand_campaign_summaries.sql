-- Brand Campaigns list from canonical campaigns and fixed brief versions.
-- Forward intent: show public listing terms, private draft state, and current
-- applicants without making one read per campaign on web and iOS.
-- Backfill: none. No data or policy changes.
-- RLS: authenticated, active workspace members only. The definer function
-- checks membership before reading any private brief or application rows.
-- Indexes: workspace/update cursor plus campaign/version applicant counts.
-- Repair: replace this read function in a forward migration.
-- Test: brand_campaign_summaries.sql covers owner/member/outsider/revoked
-- access, public-vs-draft version selection, pagination, and input limits.

create index campaigns_workspace_updated_cursor_idx
  on public.campaigns (brand_workspace_id, updated_at desc, id desc);
create index campaign_applications_current_version_counts_idx
  on public.campaign_applications (campaign_id, campaign_version, state);

create function public.list_brand_campaign_summaries(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  campaign_id uuid,
  campaign_type public.cosign_campaign_type,
  visibility public.cosign_campaign_visibility,
  campaign_state public.cosign_campaign_state,
  application_intake public.cosign_application_intake,
  applications_close_at timestamptz,
  latest_version integer,
  published_version integer,
  updated_at timestamptz,
  title text,
  latest_draft_title text,
  deliverables_summary text,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  applicant_count bigint,
  pending_review_count bigint
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_workspace_id is null or p_limit is null or p_limit < 1
      or p_limit > 50 or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_brand_campaign_query' using errcode = '22023';
  end if;

  if auth.uid() is null or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = auth.uid()
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_unavailable' using errcode = '42501';
  end if;

  return query
    select campaign.id, campaign.kind, campaign.visibility,
      campaign.state, campaign.application_intake,
      campaign.applications_close_at, campaign.latest_version,
      campaign.published_version, campaign.updated_at,
      listing.title, draft.title, listing.deliverables_summary,
      listing.flat_pay_minor, listing.currency_code,
      listing.commission_terms, listing.product_terms,
      listing.reimbursement_terms,
      applicants.total_count, applicants.pending_count
    from public.campaigns campaign
    join public.campaign_versions listing
      on listing.campaign_id = campaign.id
        and listing.version = coalesce(
          campaign.published_version, campaign.latest_version
        )
    join public.campaign_versions draft
      on draft.campaign_id = campaign.id
        and draft.version = campaign.latest_version
    cross join lateral (
      select count(*) as total_count,
        count(*) filter (where application.state in (
          'submitted', 'under_review'
        )) as pending_count
      from public.campaign_applications application
      where application.campaign_id = campaign.id
        and application.campaign_version = campaign.published_version
    ) applicants
    where campaign.brand_workspace_id = p_workspace_id
      and (p_before_at is null or
        (campaign.updated_at, campaign.id) < (p_before_at, p_before_id))
    order by campaign.updated_at desc, campaign.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
) to authenticated;

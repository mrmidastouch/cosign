-- Restrict Brand campaign summaries to campaigns and fields the active member
-- may view. Assignment-scoped members must not receive titles or applicant
-- counts outside their assigned campaign set, nor compensation/reimbursement
-- terms without the separate budget permission.
-- Backfill: none. Response adds explicit per-campaign view, edit, review, and
-- budget visibility flags; paging is unchanged. Drop/recreate is required
-- because RETURNS TABLE is a row type.
-- RLS: the existing membership-checked RPC remains the only summary read path;
-- its row set now also honors the server-side campaign-view permission, and
-- returns action flags for the per-campaign edit/review controls in the app.
-- Acceptance: owners retain all summaries and assigned members see only their
-- assigned campaigns; members without view permission receive no summaries,
-- applicant counts require review permission, draft editing requires edit
-- permission, and financial terms require view-budget permission.

begin;

drop function public.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
);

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
  pending_review_count bigint,
  all_pending_review_count bigint,
  edit_campaigns_visible boolean,
  review_applications_visible boolean,
  budget_visible boolean,
  view_campaigns_visible boolean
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
      case when budget_access.allowed then listing.flat_pay_minor end,
      case when budget_access.allowed then listing.currency_code end,
      case when budget_access.allowed then listing.commission_terms end,
      case when budget_access.allowed then listing.product_terms end,
      case when budget_access.allowed then listing.reimbursement_terms end,
      case when review_access.allowed then applicants.total_count else 0::bigint end,
      case when review_access.allowed then applicants.pending_count else 0::bigint end,
      case when review_access.allowed then applicants.all_pending_count else 0::bigint end,
      edit_access.allowed,
      review_access.allowed,
      budget_access.allowed,
      view_access.allowed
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
      select count(*) filter (where application.campaign_version =
          campaign.published_version) as total_count,
        count(*) filter (where application.campaign_version =
          campaign.published_version and application.state in (
            'submitted', 'under_review'
          )) as pending_count,
        count(*) filter (where application.state in (
          'submitted', 'under_review'
        )) as all_pending_count
      from public.campaign_applications application
      where application.campaign_id = campaign.id
    ) applicants
    cross join lateral (
      select cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, auth.uid(), 'review_applications', campaign.id
      ) as allowed
    ) review_access
    cross join lateral (
      select cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, auth.uid(), 'edit_campaigns', campaign.id
      ) as allowed
    ) edit_access
    cross join lateral (
      select cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, auth.uid(), 'view_budget', campaign.id
      ) as allowed
    ) budget_access
    cross join lateral (
      select cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, auth.uid(), 'view_campaigns', campaign.id
      ) as allowed
    ) view_access
    where campaign.brand_workspace_id = p_workspace_id
      and view_access.allowed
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

commit;

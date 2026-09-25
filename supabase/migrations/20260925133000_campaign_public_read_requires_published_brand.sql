-- Align direct campaign/version RLS with Board and detail visibility.
-- Forward intent: a public campaign is anonymous/outsider-readable only while
-- its Brand profile is published. Active workspace members retain own reads.
-- Backfill: none. Rows are unchanged; visibility is evaluated at read time.
-- RLS: replace the public-read helper and campaign policies; no new grants.
-- Indexes: existing campaign, workspace, and profile primary keys serve lookups.
-- Repair: use a forward policy/function migration if the visibility rule changes.
-- Test: campaign_public_brand_visibility.sql covers anon, outsider, and owner.

create or replace function cosign_private.can_read_public_campaign_version(
  p_campaign_id uuid, p_version integer
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.campaigns campaign
    join public.brand_workspaces workspace
      on workspace.id = campaign.brand_workspace_id
    join public.profiles brand
      on brand.id = workspace.profile_id
    where campaign.id = p_campaign_id
      and campaign.visibility = 'public'
      and campaign.state = 'published'
      and campaign.published_version = p_version
      and campaign.published_at is not null
      and brand.kind = 'brand'
      and brand.published_at is not null
  );
$$;
revoke all on function cosign_private.can_read_public_campaign_version(uuid, integer)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_public_campaign_version(uuid, integer)
  to anon, authenticated;

drop policy campaigns_anon_public_read on public.campaigns;
create policy campaigns_anon_public_read on public.campaigns
  for select to anon
  using (cosign_private.can_read_public_campaign_version(id, published_version));

drop policy campaigns_authenticated_read on public.campaigns;
create policy campaigns_authenticated_read on public.campaigns
  for select to authenticated
  using (
    cosign_private.can_read_public_campaign_version(id, published_version)
    or exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = campaigns.brand_workspace_id
        and membership.user_id = (select auth.uid())
        and membership.revoked_at is null
    )
  );

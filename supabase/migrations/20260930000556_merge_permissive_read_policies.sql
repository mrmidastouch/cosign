-- Combine the two existing authenticated read predicates on these tables.
-- This is the exact OR of the prior policies: no row visibility changes.
-- The hosted performance advisor flagged both tables for duplicate permissive
-- SELECT policies. Existing migration tests cover each predicate's access.
-- Repair: recreate this exact policy from a forward migration if needed.

drop policy creator_social_connections_owner_read
  on public.creator_social_connections;
drop policy creator_social_connections_selected_brand_read
  on public.creator_social_connections;
create policy creator_social_connections_owner_or_selected_brand_read
  on public.creator_social_connections for select to authenticated
  using (
    creator_user_id = (select auth.uid())
    or exists (
      select 1 from public.application_account_selections selection
      where selection.connection_id = creator_social_connections.id
    )
  );

drop policy deals_creator_read on public.deals;
drop policy deals_brand_member_read on public.deals;
create policy deals_creator_or_brand_member_read
  on public.deals for select to authenticated
  using (
    creator_user_id = (select auth.uid())
    or exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deals.brand_workspace_id
        and membership.user_id = (select auth.uid())
        and membership.revoked_at is null
    )
  );

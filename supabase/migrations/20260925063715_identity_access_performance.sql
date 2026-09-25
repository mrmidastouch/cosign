-- Forward intent: support owner-scoped brand onboarding resume and keep the
-- published-or-owner profile read rule in one policy for authenticated users.
-- Backfill: none; existing rows and grants are unchanged.
-- RLS: separate anonymous published reads from authenticated public/owner
-- reads. A stray anonymous JWT subject cannot expose an unpublished profile.
-- Audit events remain intentionally without a client policy, and signup RPC
-- grants remain.
-- Index: cover the creator-user lookup for owned brand workspaces and the
-- created_by_user_id foreign key. Unique profile_id indexes already cover
-- lookup of the composite profile-owner foreign keys.
-- Repair: use a forward migration to restore separate read policies if a
-- later requirement needs them. Do not remove the index while resume queries
-- depend on created_by_user_id.
-- Test: identity_access_performance.sql verifies anon/owner/outsider reads,
-- grants, policy count, and the new index on a disposable database.

create index brand_workspaces_owner_resume_idx
  on public.brand_workspaces (created_by_user_id, id)
  include (profile_id);

drop policy profiles_published_read on public.profiles;
drop policy profiles_owner_read on public.profiles;
create policy profiles_anon_published_read on public.profiles
  for select to anon
  using (published_at is not null);
create policy profiles_authenticated_read on public.profiles
  for select to authenticated
  using (
    published_at is not null
    or owner_user_id = (select auth.uid())
  );

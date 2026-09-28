-- A regular Cosign account is assigned one section at signup: Creator or Brand.
-- Staff access is provisioned separately and never through these public RPCs.
-- Forward intent: serialize both signup paths and reject cross-role assignment.
-- Backfill: none; existing account rows and memberships are preserved.
-- RLS: client table grants are unchanged; writes remain authenticated RPC-only.
-- Indexes: uses the creator_accounts PK and adds a full Brand membership-history index.
-- Repair: apply a forward migration; do not delete or rewrite existing identities.
-- Tests: begin_signup.sql covers cross-role rejection, retries, and Brand workspaces.

-- The existing membership index excludes revoked rows; account role assignment
-- intentionally considers membership history, so this full index supports that lookup.
create index if not exists brand_memberships_user_history_idx
  on public.brand_memberships (user_id);

create or replace function public.begin_creator_signup(
  p_handle text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  -- Both role RPCs use this same key, so concurrent opposite-role requests
  -- cannot pass their checks before either transaction records its identity.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || v_user_id::text, 0)
  );

  -- Membership history preserves a Brand assignment even after access to a
  -- particular workspace is revoked. Owners are included as a consistency guard.
  if exists (
    select 1 from public.brand_memberships membership
    where membership.user_id = v_user_id
  ) or exists (
    select 1 from public.brand_workspaces workspace
    where workspace.created_by_user_id = v_user_id
  ) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;

  select account.profile_id into v_profile_id
    from public.creator_accounts account
    where account.user_id = v_user_id;
  if v_profile_id is not null then
    return v_profile_id;
  end if;

  insert into public.profiles (kind, handle, display_name, owner_user_id)
    values ('creator', pg_catalog.btrim(p_handle), pg_catalog.btrim(p_display_name), v_user_id)
    returning id into v_profile_id;
  insert into public.creator_accounts (user_id, profile_id)
    values (v_user_id, v_profile_id);
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id)
    values (v_user_id, 'creator_signup_started', 'profile', v_profile_id);
  return v_profile_id;
end;
$$;

create or replace function public.begin_brand_signup(
  p_handle text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_id uuid;
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || v_user_id::text, 0)
  );

  if exists (
    select 1 from public.creator_accounts account
    where account.user_id = v_user_id
  ) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;

  -- A Brand account may own multiple workspaces. The same-handle request is
  -- still an idempotent retry of its existing workspace.
  select workspace.id into v_workspace_id
    from public.brand_workspaces workspace
    join public.profiles profile on profile.id = workspace.profile_id
    where workspace.created_by_user_id = v_user_id
      and pg_catalog.lower(profile.handle) = pg_catalog.lower(pg_catalog.btrim(p_handle));
  if v_workspace_id is not null then
    return v_workspace_id;
  end if;

  insert into public.profiles (kind, handle, display_name, owner_user_id)
    values ('brand', pg_catalog.btrim(p_handle), pg_catalog.btrim(p_display_name), v_user_id)
    returning id into v_profile_id;
  insert into public.brand_workspaces (profile_id, created_by_user_id)
    values (v_profile_id, v_user_id)
    returning id into v_workspace_id;
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace_id, v_user_id, 'owner');
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id)
    values (v_user_id, 'brand_signup_started', 'workspace', v_workspace_id);
  return v_workspace_id;
end;
$$;

revoke all on function public.begin_creator_signup(text, text) from public, anon;
revoke all on function public.begin_brand_signup(text, text) from public, anon;
grant execute on function public.begin_creator_signup(text, text) to authenticated;
grant execute on function public.begin_brand_signup(text, text) to authenticated;

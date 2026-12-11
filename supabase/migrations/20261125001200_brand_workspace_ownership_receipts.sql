-- Only the canonical owner can hand off the Brand profile. Protect that
-- ownership from ordinary team edits and bind new receipts to all inputs.
begin;

alter table cosign_private.brand_workspace_ownership_transfer_requests
  add column expected_member_version bigint check (expected_member_version > 0);

create function cosign_private.brand_workspace_transfer_target_eligible(p_user_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.users account
    where account.id = p_user_id and account.email_confirmed_at is not null
      and not exists (select 1 from public.creator_accounts creator where creator.user_id = p_user_id)
      and not exists (
        select 1 from cosign_private.staff_accounts staff
        where staff.user_id = p_user_id and staff.revoked_at is null
      )
      and not exists (
        select 1 from cosign_private.partner_accounts partner
        where partner.user_id = p_user_id and partner.revoked_at is null
      )
      and not exists (
        select 1 from cosign_private.account_deletion_requests deletion
        where deletion.owner_user_id = p_user_id and deletion.status in (
          'requested', 'confirmed_pending_review', 'scheduled', 'processing'
        )
      )
  );
$$;
revoke all on function cosign_private.brand_workspace_transfer_target_eligible(uuid)
  from public, anon, authenticated;

create function cosign_private.protect_primary_brand_workspace_owner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.role = 'owner' and old.revoked_at is null
      and (new.role <> 'owner' or new.revoked_at is not null)
      and exists (
        select 1 from public.brand_workspaces workspace
        where workspace.id = old.workspace_id and workspace.created_by_user_id = old.user_id
      ) then
    raise exception 'brand_workspace_primary_owner_transfer_required' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.protect_primary_brand_workspace_owner()
  from public, anon, authenticated;
create trigger protect_primary_brand_workspace_owner
  before update of role, revoked_at on public.brand_memberships
  for each row execute function cosign_private.protect_primary_brand_workspace_owner();

create function public.get_brand_workspace_ownership_options(p_workspace_id uuid)
returns table (workspace_id uuid, primary_owner_user_id uuid, eligible_target_ids uuid[])
language sql stable security definer set search_path = '' as $$
  select workspace.id, workspace.created_by_user_id, array(
    select teammate.user_id from public.brand_memberships teammate
    where teammate.workspace_id = workspace.id and teammate.revoked_at is null
      and teammate.role in ('owner', 'member', 'editor') and teammate.user_id <> auth.uid()
      and workspace.created_by_user_id = auth.uid() and profile.owner_user_id = auth.uid()
      and cosign_private.brand_workspace_transfer_target_eligible(teammate.user_id)
    order by teammate.user_id
  )
  from public.brand_workspaces workspace
  join public.profiles profile on profile.id = workspace.profile_id and profile.kind = 'brand'
  join public.brand_memberships current_owner on current_owner.workspace_id = workspace.id
    and current_owner.user_id = auth.uid() and current_owner.role = 'owner' and current_owner.revoked_at is null
  where workspace.id = p_workspace_id;
$$;
revoke all on function public.get_brand_workspace_ownership_options(uuid) from public, anon, authenticated;
grant execute on function public.get_brand_workspace_ownership_options(uuid) to authenticated;

create function public.get_my_brand_workspace_transfer_receipt(
  p_workspace_id uuid, p_new_owner_user_id uuid, p_expected_member_version bigint, p_request_id uuid
)
returns table (status text, workspace_id uuid, previous_owner_user_id uuid, new_owner_user_id uuid,
  previous_owner_version bigint, new_owner_version bigint)
language sql stable security definer set search_path = '' as $$
  select 'already_transferred'::text, receipt.workspace_id, receipt.previous_owner_user_id,
    receipt.new_owner_user_id, receipt.previous_owner_version, receipt.new_owner_version
  from cosign_private.brand_workspace_ownership_transfer_requests receipt
  where receipt.workspace_id = p_workspace_id and receipt.request_id = p_request_id
    and receipt.previous_owner_user_id = auth.uid() and receipt.new_owner_user_id = p_new_owner_user_id
    and receipt.expected_member_version = p_expected_member_version;
$$;
revoke all on function public.get_my_brand_workspace_transfer_receipt(uuid, uuid, bigint, uuid)
  from public, anon, authenticated;
grant execute on function public.get_my_brand_workspace_transfer_receipt(uuid, uuid, bigint, uuid) to authenticated;

create or replace function public.transfer_brand_workspace_ownership(
  p_workspace_id uuid,
  p_new_owner_user_id uuid,
  p_expected_member_version bigint,
  p_request_id uuid
)
returns table (
  status text,
  workspace_id uuid,
  previous_owner_user_id uuid,
  new_owner_user_id uuid,
  previous_owner_version bigint,
  new_owner_version bigint
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_workspace public.brand_workspaces%rowtype;
  v_profile public.profiles%rowtype;
  v_actor_membership public.brand_memberships%rowtype;
  v_target_membership public.brand_memberships%rowtype;
  v_existing cosign_private.brand_workspace_ownership_transfer_requests%rowtype;
  v_actor_version bigint;
  v_target_version bigint;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_new_owner_user_id is null
      or p_expected_member_version is null or p_expected_member_version < 1
      or p_request_id is null or p_new_owner_user_id = v_actor then
    raise exception 'invalid_brand_workspace_transfer' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      'cosign:brand-workspace-transfer:' || p_workspace_id::text || ':' || p_request_id::text,
      0
    )
  );

  select * into v_existing
    from cosign_private.brand_workspace_ownership_transfer_requests request
    where request.workspace_id = p_workspace_id and request.request_id = p_request_id;
  if found then
    if v_existing.previous_owner_user_id <> v_actor
        or v_existing.new_owner_user_id <> p_new_owner_user_id
        or (v_existing.expected_member_version is not null
          and v_existing.expected_member_version <> p_expected_member_version) then
      raise exception 'brand_workspace_transfer_request_conflict' using errcode = '23505';
    end if;
    return query select 'already_transferred'::text, p_workspace_id, v_actor,
      p_new_owner_user_id, v_existing.previous_owner_version,
      v_existing.new_owner_version;
    return;
  end if;

  if not cosign_private.current_user_recently_reauthenticated() then
    raise exception 'brand_workspace_transfer_reauthentication_required' using errcode = '42501';
  end if;

  -- A recipient cannot enter account deletion while the workspace is being
  -- handed over. The deletion workflow uses this same per-account lock.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_new_owner_user_id::text || ':account-deletion', 0
  ));

  select * into v_workspace from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or v_workspace.created_by_user_id <> v_actor then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;
  select * into v_profile from public.profiles profile
    where profile.id = v_workspace.profile_id and profile.kind = 'brand'
      and profile.owner_user_id = v_actor for update;
  if not found then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  select * into v_actor_membership from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id and membership.user_id = v_actor
      and membership.role = 'owner' and membership.revoked_at is null for update;
  if not found then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;
  select * into v_target_membership from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_new_owner_user_id for update;
  if not found or v_target_membership.revoked_at is not null
      or v_target_membership.role not in ('owner', 'editor', 'member') then
    raise exception 'brand_workspace_transfer_target_unavailable' using errcode = '42501';
  end if;
  if v_target_membership.team_version <> p_expected_member_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;

  if not cosign_private.brand_workspace_transfer_target_eligible(p_new_owner_user_id) then
    raise exception 'brand_workspace_transfer_target_unavailable' using errcode = '42501';
  end if;

  -- Pending one-time work-email challenges are discarded so a transfer never
  -- carries an outstanding verification token to a different account.
  delete from cosign_private.brand_work_email_challenges challenge
    where challenge.profile_id = v_profile.id;

  set constraints public.brand_onboarding_drafts_owner_fk,
    public.profile_media_records_owner_fk,
    cosign_private.brand_work_email_verifications_profile_fk deferred;

  update public.profiles profile set owner_user_id = p_new_owner_user_id
    where profile.id = v_profile.id and profile.owner_user_id = v_actor;
  update public.brand_workspaces workspace set created_by_user_id = p_new_owner_user_id
    where workspace.id = p_workspace_id and workspace.created_by_user_id = v_actor;
  update public.brand_onboarding_drafts draft set owner_user_id = p_new_owner_user_id
    where draft.profile_id = v_profile.id and draft.owner_user_id = v_actor;
  update public.profile_media_records media set owner_user_id = p_new_owner_user_id
    where media.profile_id = v_profile.id and media.profile_kind = 'brand'
      and media.owner_user_id = v_actor;
  update cosign_private.brand_work_email_verifications proof
    set owner_user_id = p_new_owner_user_id
    where proof.profile_id = v_profile.id and proof.owner_user_id = v_actor;

  update public.brand_memberships membership set role = 'member'
    where membership.workspace_id = p_workspace_id and membership.user_id = v_actor;
  update public.brand_memberships membership set role = 'owner'
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_new_owner_user_id;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_ownership_transferred', 'brand_workspace',
    p_workspace_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'previous_owner_user_id', v_actor,
      'new_owner_user_id', p_new_owner_user_id,
      'profile_id', v_profile.id
    )
  );

  select membership.team_version into v_actor_version
    from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id and membership.user_id = v_actor;
  select membership.team_version into v_target_version
    from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id and membership.user_id = p_new_owner_user_id;

  insert into cosign_private.brand_workspace_ownership_transfer_requests (
    workspace_id, request_id, previous_owner_user_id, new_owner_user_id,
    previous_owner_version, new_owner_version, expected_member_version
  ) values (
    p_workspace_id, p_request_id, v_actor, p_new_owner_user_id,
    v_actor_version, v_target_version, p_expected_member_version
  );

  return query select 'transferred'::text, p_workspace_id, v_actor,
    p_new_owner_user_id, v_actor_version, v_target_version;
end;
$$;

commit;

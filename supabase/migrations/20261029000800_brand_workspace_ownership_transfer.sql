-- Allow a verified Brand workspace owner to transfer the Brand identity and
-- workspace to an existing active teammate. Transfer is atomic, audited, and
-- idempotent; it does not delete or alter campaign/deal authorship.

alter table public.brand_workspaces
  alter constraint brand_workspaces_profile_owner_fk deferrable initially immediate;
alter table public.brand_onboarding_drafts
  alter constraint brand_onboarding_drafts_owner_fk deferrable initially immediate;
alter table public.profile_media_records
  alter constraint profile_media_records_owner_fk deferrable initially immediate;
alter table cosign_private.brand_work_email_verifications
  alter constraint brand_work_email_verifications_profile_fk deferrable initially immediate;

-- Registered shared Brand media remains attached to the workspace after an
-- ownership transfer. Its Storage owner_id records the original uploader, so
-- allow only the current active Brand owner to read registered objects.
create function cosign_private.can_read_registered_brand_media(
  p_bucket_id text, p_object_name text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and p_bucket_id = 'brand-public-media'
    and exists (
      select 1
      from public.profile_media_records media
      join public.profiles profile on profile.id = media.profile_id
        and profile.kind = 'brand' and profile.owner_user_id = auth.uid()
      join public.brand_workspaces workspace on workspace.profile_id = profile.id
        and workspace.created_by_user_id = auth.uid()
      join public.brand_memberships membership on membership.workspace_id = workspace.id
        and membership.user_id = auth.uid() and membership.role = 'owner'
        and membership.revoked_at is null
      where media.profile_kind = 'brand'
        and media.owner_user_id = auth.uid()
        and media.bucket_id = p_bucket_id
        and media.storage_path = p_bucket_id || '/' || p_object_name
    );
$$;
revoke all on function cosign_private.can_read_registered_brand_media(text, text)
  from public, anon, authenticated, service_role;
grant execute on function cosign_private.can_read_registered_brand_media(text, text)
  to authenticated;

drop policy cosign_brand_profile_media_owner_read on storage.objects;
create policy cosign_brand_profile_media_owner_read
  on storage.objects for select to authenticated
  using (cosign_private.can_read_registered_brand_media(bucket_id, name));

-- The same rule applies to Shop product images referenced by a campaign. They
-- are shared campaign assets, even when another teammate uploaded them.
create function cosign_private.can_read_registered_shop_media(p_object_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null and exists (
    select 1
    from public.campaign_shop_media_records media
    join public.campaigns campaign on campaign.id = media.campaign_id
    join public.brand_memberships membership
      on membership.workspace_id = campaign.brand_workspace_id
    where media.bucket_id = 'campaign-shop-media'
      and media.storage_path = 'campaign-shop-media/' || p_object_name
      and membership.user_id = auth.uid() and membership.role = 'owner'
      and membership.revoked_at is null
  );
$$;
revoke all on function cosign_private.can_read_registered_shop_media(text)
  from public, anon, authenticated, service_role;
grant execute on function cosign_private.can_read_registered_shop_media(text)
  to authenticated;

drop policy cosign_shop_media_owner_read on storage.objects;
create policy cosign_shop_media_owner_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'campaign-shop-media'
    and cosign_private.can_read_registered_shop_media(name)
  );

create table cosign_private.brand_workspace_ownership_transfer_requests (
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  request_id uuid not null,
  previous_owner_user_id uuid not null,
  new_owner_user_id uuid not null,
  previous_owner_version bigint not null check (previous_owner_version > 0),
  new_owner_version bigint not null check (new_owner_version > 0),
  created_at timestamptz not null default pg_catalog.now(),
  primary key (workspace_id, request_id),
  constraint brand_workspace_transfer_distinct_owners
    check (previous_owner_user_id <> new_owner_user_id)
);
alter table cosign_private.brand_workspace_ownership_transfer_requests enable row level security;
revoke all on cosign_private.brand_workspace_ownership_transfer_requests
  from public, anon, authenticated, service_role;

create function public.transfer_brand_workspace_ownership(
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
  v_confirmed_at timestamptz;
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
        or v_existing.new_owner_user_id <> p_new_owner_user_id then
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

  select account.email_confirmed_at into v_confirmed_at
    from auth.users account where account.id = p_new_owner_user_id;
  if not found or v_confirmed_at is null
      or exists (select 1 from public.creator_accounts creator
        where creator.user_id = p_new_owner_user_id)
      or exists (select 1 from cosign_private.staff_accounts staff
        where staff.user_id = p_new_owner_user_id and staff.revoked_at is null)
      or exists (select 1 from cosign_private.account_deletion_requests deletion
        where deletion.owner_user_id = p_new_owner_user_id
          and deletion.status in (
            'requested', 'confirmed_pending_review', 'scheduled', 'processing'
          )) then
    raise exception 'brand_workspace_transfer_target_unavailable' using errcode = '42501';
  end if;

  -- Pending one-time work-email challenges are discarded so a transfer never
  -- carries an outstanding verification token to a different account.
  delete from cosign_private.brand_work_email_challenges challenge
    where challenge.profile_id = v_profile.id;

  set constraints brand_workspaces_profile_owner_fk,
    brand_onboarding_drafts_owner_fk,
    profile_media_records_owner_fk,
    brand_work_email_verifications_profile_fk deferred;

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
    previous_owner_version, new_owner_version
  ) values (
    p_workspace_id, p_request_id, v_actor, p_new_owner_user_id,
    v_actor_version, v_target_version
  );

  return query select 'transferred'::text, p_workspace_id, v_actor,
    p_new_owner_user_id, v_actor_version, v_target_version;
end;
$$;
revoke all on function public.transfer_brand_workspace_ownership(uuid, uuid, bigint, uuid)
  from public, anon;
grant execute on function public.transfer_brand_workspace_ownership(uuid, uuid, bigint, uuid)
  to authenticated;

comment on function public.transfer_brand_workspace_ownership(uuid, uuid, bigint, uuid) is
  'Atomically transfers Brand profile and workspace ownership to a verified active teammate, demotes the prior owner to member, invalidates pending work-email challenges, and records an idempotent private receipt plus content-free audit evidence.';

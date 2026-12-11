-- Owner-scoped data export and a non-destructive account deletion request flow.
-- This migration intentionally does not delete Auth users, relational data, or
-- Storage objects. Deletion stays queued until every retention decision is
-- approved by an authorized reviewer and a separate execution worker exists.
-- Export is independent of those deletion gates.

create table cosign_private.account_lifecycle_policy_gates (
  gate_key text primary key check (gate_key ~ '^[a-z][a-z0-9_]{1,63}$'),
  label text not null,
  disposition text not null default 'pending'
    check (disposition in ('pending', 'approved', 'not_applicable')),
  reviewer_reference text,
  approved_by_user_id uuid references auth.users (id) on delete set null,
  approved_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint account_lifecycle_gate_review_complete check (
    (disposition = 'pending' and approved_at is null)
    or (disposition in ('approved', 'not_applicable')
      and approved_at is not null
      and reviewer_reference is not null
      and char_length(btrim(reviewer_reference)) between 1 and 200)
  )
);
alter table cosign_private.account_lifecycle_policy_gates enable row level security;
revoke all on cosign_private.account_lifecycle_policy_gates
  from public, anon, authenticated, service_role;

insert into cosign_private.account_lifecycle_policy_gates (gate_key, label)
values
  ('identity_and_workspace_ownership', 'Identity removal and Brand workspace ownership'),
  ('public_profiles_and_cache_invalidation', 'Profile unpublishing and public cache invalidation'),
  ('shared_campaigns_and_applications', 'Shared campaigns, applications, and counterpart-visible work'),
  ('contracts_and_disputes', 'Contract history, open disputes, and counterpart access'),
  ('financial_and_tax_records', 'Payment, financial, and tax record retention'),
  ('support_and_safety_cases', 'Support cases, safety reports, and investigations'),
  ('audit_and_security_history', 'Audit, fraud-prevention, and security evidence'),
  ('external_provider_revocation', 'External social/provider authorization and revocation'),
  ('storage_and_public_urls', 'Storage object removal, public URLs, and orphan cleanup'),
  ('backups_and_retention_window', 'Backup retention windows and deletion completion timing'),
  ('request_operations_and_escalation', 'Request ownership, completion target, and escalation channel')
on conflict (gate_key) do nothing;

create table cosign_private.account_lifecycle_policy_control (
  singleton boolean primary key default true check (singleton),
  deletion_execution_enabled boolean not null default false,
  policy_version text not null default 'pending-founder-and-privacy-review',
  updated_at timestamptz not null default now()
);
alter table cosign_private.account_lifecycle_policy_control enable row level security;
revoke all on cosign_private.account_lifecycle_policy_control
  from public, anon, authenticated, service_role;
insert into cosign_private.account_lifecycle_policy_control (singleton)
values (true) on conflict (singleton) do nothing;

create table cosign_private.account_data_export_requests (
  owner_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  export_version text not null default '2026-10-22.v1',
  created_at timestamptz not null default now(),
  primary key (owner_user_id, request_id)
);
alter table cosign_private.account_data_export_requests enable row level security;
revoke all on cosign_private.account_data_export_requests
  from public, anon, authenticated, service_role;

create table cosign_private.account_deletion_requests (
  request_id uuid primary key,
  owner_user_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'requested'
    check (status in ('requested', 'confirmed_pending_review', 'cancelled')),
  requested_at timestamptz not null default now(),
  confirmed_at timestamptz,
  cancelled_at timestamptz,
  confirmation_version text,
  unique (owner_user_id, request_id),
  constraint account_deletion_request_state_timestamps check (
    (status = 'requested' and confirmed_at is null and cancelled_at is null)
    or (status = 'confirmed_pending_review'
      and confirmed_at is not null and cancelled_at is null)
    or (status = 'cancelled' and cancelled_at is not null)
  )
);
create unique index account_deletion_one_active_request_idx
  on cosign_private.account_deletion_requests (owner_user_id)
  where status in ('requested', 'confirmed_pending_review');
create index account_deletion_requests_owner_recent_idx
  on cosign_private.account_deletion_requests (owner_user_id, requested_at desc);
alter table cosign_private.account_deletion_requests enable row level security;
revoke all on cosign_private.account_deletion_requests
  from public, anon, authenticated, service_role;

-- This private manifest only stages references for later, explicitly approved
-- cleanup. It never deletes bytes or Storage metadata itself.
create table cosign_private.account_deletion_storage_manifest (
  request_id uuid not null
    references cosign_private.account_deletion_requests (request_id) on delete cascade,
  owner_user_id uuid not null references auth.users (id) on delete cascade,
  bucket_id text not null check (bucket_id in (
    'public-profile-media', 'brand-public-media', 'campaign-shop-media'
  )),
  object_name text not null check (char_length(object_name) between 1 and 1024),
  staged_at timestamptz not null default now(),
  cleanup_state text not null default 'pending_retention_approval'
    check (cleanup_state in ('pending_retention_approval', 'approved_for_cleanup')),
  primary key (request_id, bucket_id, object_name),
  foreign key (owner_user_id, request_id)
    references cosign_private.account_deletion_requests (owner_user_id, request_id)
    on delete cascade
);
alter table cosign_private.account_deletion_storage_manifest enable row level security;
revoke all on cosign_private.account_deletion_storage_manifest
  from public, anon, authenticated, service_role;

create function cosign_private.account_deletion_policy_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'deletion_execution_enabled', false,
    'review_required', true,
    'policy_approved', coalesce((
      select control.deletion_execution_enabled
        and not exists (
          select 1 from cosign_private.account_lifecycle_policy_gates gate
          where gate.disposition = 'pending'
        )
      from cosign_private.account_lifecycle_policy_control control
      where control.singleton
    ), false),
    'outstanding_checks', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'gate', gate.gate_key,
          'label', gate.label
        ) order by gate.gate_key
      )
      from cosign_private.account_lifecycle_policy_gates gate
      where gate.disposition = 'pending'
    ), '[]'::jsonb)
  );
$$;
revoke all on function cosign_private.account_deletion_policy_status()
  from public, anon, authenticated, service_role;

create function cosign_private.current_user_recently_reauthenticated()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_auth_time text := auth.jwt() ->> 'auth_time';
  v_auth_epoch bigint;
  v_now_epoch bigint := pg_catalog.date_part('epoch', pg_catalog.now())::bigint;
begin
  if v_auth_time is null or v_auth_time !~ '^[0-9]{1,12}$' then
    return false;
  end if;
  v_auth_epoch := v_auth_time::bigint;
  return v_auth_epoch <= v_now_epoch + 30
    and v_auth_epoch >= v_now_epoch - 600;
end;
$$;
revoke all on function cosign_private.current_user_recently_reauthenticated()
  from public, anon, authenticated, service_role;

create function cosign_private.account_deletion_status_for(
  p_owner_user_id uuid,
  p_request_id uuid default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_status jsonb := cosign_private.account_deletion_policy_status();
begin
  if p_request_id is null then
    select * into v_request
      from cosign_private.account_deletion_requests request
      where request.owner_user_id = p_owner_user_id
      order by request.requested_at desc, request.request_id desc
      limit 1;
  else
    select * into v_request
      from cosign_private.account_deletion_requests request
      where request.owner_user_id = p_owner_user_id
        and request.request_id = p_request_id;
  end if;

  return v_status || pg_catalog.jsonb_build_object(
    'request', case when v_request.request_id is null then null else
      pg_catalog.jsonb_build_object(
        'request_id', v_request.request_id,
        'status', v_request.status,
        'requested_at', v_request.requested_at,
        'confirmed_at', v_request.confirmed_at,
        'cancelled_at', v_request.cancelled_at
      ) end
  );
end;
$$;
revoke all on function cosign_private.account_deletion_status_for(uuid, uuid)
  from public, anon, authenticated, service_role;

create function public.get_my_account_deletion_status()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  return cosign_private.account_deletion_status_for(v_actor);
end;
$$;
revoke all on function public.get_my_account_deletion_status()
  from public, anon, authenticated;
grant execute on function public.get_my_account_deletion_status() to authenticated;

create function public.request_my_account_deletion(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null then
    raise exception 'invalid_deletion_request' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':account-deletion', 0)
  );
  perform 1 from auth.users account where account.id = v_actor for update;
  if not found then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.owner_user_id = v_actor and request.request_id = p_request_id;
  if found then
    return cosign_private.account_deletion_status_for(v_actor, p_request_id);
  end if;
  if exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.owner_user_id = v_actor
      and request.status in ('requested', 'confirmed_pending_review')
  ) then
    raise exception 'active_deletion_request_exists' using errcode = '23505';
  end if;

  insert into cosign_private.account_deletion_requests (request_id, owner_user_id)
  values (p_request_id, v_actor)
  returning * into v_request;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'account_deletion_requested', 'account_deletion_request',
    p_request_id, p_request_id,
    pg_catalog.jsonb_build_object('status', 'requested')
  );
  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;
revoke all on function public.request_my_account_deletion(uuid)
  from public, anon, authenticated;
grant execute on function public.request_my_account_deletion(uuid) to authenticated;

create function public.confirm_my_account_deletion(
  p_request_id uuid,
  p_confirmation text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_confirmation is distinct from 'DELETE MY COSIGN ACCOUNT' then
    raise exception 'invalid_deletion_confirmation' using errcode = '22023';
  end if;
  if not cosign_private.current_user_recently_reauthenticated() then
    raise exception 'account_deletion_reauthentication_required' using errcode = '42501';
  end if;

  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.owner_user_id = v_actor
      and request.request_id = p_request_id
    for update;
  if not found then
    raise exception 'deletion_request_unavailable' using errcode = '42501';
  end if;
  if v_request.status = 'cancelled' then
    raise exception 'deletion_request_cancelled' using errcode = '55000';
  end if;
  if v_request.status = 'requested' then
    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = pg_catalog.now(),
          confirmation_version = '2026-10-22.v1'
      where request.request_id = p_request_id
      returning * into v_request;

    -- Stage only Storage object references owned by the authenticated user.
    -- This is an inventory for an approved cleanup worker, not a delete queue.
    insert into cosign_private.account_deletion_storage_manifest (
      request_id, owner_user_id, bucket_id, object_name
    )
      select p_request_id, v_actor, object.bucket_id, object.name
      from storage.objects object
      where object.owner_id = v_actor::text
        and object.bucket_id in (
          'public-profile-media', 'brand-public-media', 'campaign-shop-media'
        )
      on conflict (request_id, bucket_id, object_name) do nothing;

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'account_deletion_confirmed', 'account_deletion_request',
      p_request_id, p_request_id,
      pg_catalog.jsonb_build_object('status', 'confirmed_pending_review')
    );
  end if;
  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;
revoke all on function public.confirm_my_account_deletion(uuid, text)
  from public, anon, authenticated;
grant execute on function public.confirm_my_account_deletion(uuid, text)
  to authenticated;

create function public.cancel_my_account_deletion(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null then
    raise exception 'invalid_deletion_request' using errcode = '22023';
  end if;
  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.owner_user_id = v_actor
      and request.request_id = p_request_id
    for update;
  if not found then
    raise exception 'deletion_request_unavailable' using errcode = '42501';
  end if;
  if v_request.status <> 'cancelled' then
    update cosign_private.account_deletion_requests request
      set status = 'cancelled', cancelled_at = pg_catalog.now()
      where request.request_id = p_request_id
      returning * into v_request;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'account_deletion_cancelled', 'account_deletion_request',
      p_request_id, p_request_id,
      pg_catalog.jsonb_build_object('status', 'cancelled')
    );
  end if;
  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;
revoke all on function public.cancel_my_account_deletion(uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_my_account_deletion(uuid) to authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_account jsonb;
  v_data jsonb;
  v_profile_ids uuid[] := array[]::uuid[];
  v_workspace_ids uuid[] := array[]::uuid[];
  v_campaign_ids uuid[] := array[]::uuid[];
  v_deal_ids uuid[] := array[]::uuid[];
  v_credit_entry_ids uuid[] := array[]::uuid[];
  v_generated_at timestamptz := pg_catalog.now();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null then
    raise exception 'invalid_export_request' using errcode = '22023';
  end if;
  perform 1 from auth.users account where account.id = v_actor for update;
  if not found then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  insert into cosign_private.account_data_export_requests (owner_user_id, request_id)
  values (v_actor, p_request_id)
  on conflict (owner_user_id, request_id) do nothing;
  if not exists (
    select 1 from cosign_private.account_data_export_requests request
    where request.owner_user_id = v_actor and request.request_id = p_request_id
  ) then
    raise exception 'export_request_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.audit_events event
    where event.actor_user_id = v_actor
      and event.action = 'account_data_export_requested'
      and event.subject_type = 'account_data_export_request'
      and event.subject_id = p_request_id
  ) then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'account_data_export_requested', 'account_data_export_request',
      p_request_id, p_request_id,
      pg_catalog.jsonb_build_object('export_version', '2026-10-22.v1')
    );
  end if;

  select coalesce(pg_catalog.array_agg(profile.id), array[]::uuid[])
    into v_profile_ids
    from public.profiles profile
    where profile.owner_user_id = v_actor;
  select coalesce(pg_catalog.array_agg(workspace.id), array[]::uuid[])
    into v_workspace_ids
    from public.brand_workspaces workspace
    where workspace.created_by_user_id = v_actor
      or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = workspace.id
          and membership.user_id = v_actor and membership.revoked_at is null
      );
  select coalesce(pg_catalog.array_agg(campaign.id), array[]::uuid[])
    into v_campaign_ids
    from public.campaigns campaign
    where campaign.created_by_user_id = v_actor
      or campaign.brand_workspace_id = any(v_workspace_ids)
      or exists (
        select 1 from public.campaign_applications application
        where application.campaign_id = campaign.id
          and application.creator_user_id = v_actor
      )
      or exists (
        select 1 from public.deals deal
        where deal.campaign_id = campaign.id and deal.creator_user_id = v_actor
      );
  select coalesce(pg_catalog.array_agg(deal.id), array[]::uuid[])
    into v_deal_ids
    from public.deals deal
    where deal.creator_user_id = v_actor
      or deal.brand_workspace_id = any(v_workspace_ids);
  select coalesce(pg_catalog.array_agg(entry.entry_id), array[]::uuid[])
    into v_credit_entry_ids
    from cosign_private.creator_credit_ledger_entries entry
    where entry.creator_user_id = v_actor;

  -- auth.users is converted to JSON only to read this small allowlist. The
  -- password hash, tokens, identities, provider metadata, and user metadata
  -- are never placed in an export.
  select pg_catalog.jsonb_strip_nulls(pg_catalog.jsonb_build_object(
      'id', pg_catalog.to_jsonb(account) -> 'id',
      'email', pg_catalog.to_jsonb(account) -> 'email',
      'phone', pg_catalog.to_jsonb(account) -> 'phone',
      'created_at', pg_catalog.to_jsonb(account) -> 'created_at',
      'updated_at', pg_catalog.to_jsonb(account) -> 'updated_at',
      'confirmed_at', pg_catalog.to_jsonb(account) -> 'confirmed_at',
      'last_sign_in_at', pg_catalog.to_jsonb(account) -> 'last_sign_in_at'
    )) into v_account
    from auth.users account where account.id = v_actor;

  select pg_catalog.jsonb_build_object(
    'profiles', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'kind', row_data.kind, 'handle', row_data.handle,
      'display_name', row_data.display_name, 'avatar_path', row_data.avatar_path,
      'bio', row_data.bio, 'published_at', row_data.published_at,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at,
      'profile_revision', row_data.profile_revision
    ))
      from public.profiles row_data where row_data.owner_user_id = v_actor), '[]'::jsonb),
    'creator_accounts', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'profile_kind', row_data.profile_kind,
      'onboarding_state', row_data.onboarding_state, 'time_zone', row_data.time_zone,
      'time_zone_initialized', row_data.time_zone_initialized,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    ))
      from public.creator_accounts row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'brand_workspaces', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'profile_id', row_data.profile_id, 'profile_kind', row_data.profile_kind,
      'is_owner', row_data.created_by_user_id = v_actor,
      'contact_email', case when row_data.created_by_user_id = v_actor then row_data.contact_email else null end,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from public.brand_workspaces row_data where row_data.id = any(v_workspace_ids)), '[]'::jsonb),
    'brand_memberships', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'workspace_id', row_data.workspace_id, 'role', row_data.role,
      'revoked_at', row_data.revoked_at, 'created_at', row_data.created_at
    ))
      from public.brand_memberships row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'creator_profile_details', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'experience', row_data.experience,
      'campaign_types', row_data.campaign_types, 'niches', row_data.niches,
      'creative_signature', row_data.creative_signature, 'work_example_urls', row_data.work_example_urls,
      'created_at', row_data.created_at
    ))
      from public.creator_profile_details row_data where row_data.profile_id = any(v_profile_ids)), '[]'::jsonb),
    'brand_profile_details', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'website', row_data.website,
      'years_in_business', row_data.years_in_business, 'industry', row_data.industry,
      'about', row_data.about, 'campaign_types', row_data.campaign_types,
      'partnership_goal', row_data.partnership_goal, 'created_at', row_data.created_at
    ))
      from public.brand_profile_details row_data where row_data.profile_id = any(v_profile_ids)), '[]'::jsonb),
    'creator_onboarding_drafts', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'profile_kind', row_data.profile_kind,
      'current_screen', row_data.current_screen, 'avatar_path', row_data.avatar_path,
      'experience', row_data.experience, 'campaign_types', row_data.campaign_types,
      'bio', row_data.bio, 'niches', row_data.niches,
      'creative_signature', row_data.creative_signature, 'work_example_urls', row_data.work_example_urls,
      'revision', row_data.revision, 'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    ))
      from public.creator_onboarding_drafts row_data where row_data.owner_user_id = v_actor), '[]'::jsonb),
    'brand_onboarding_drafts', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'profile_kind', row_data.profile_kind,
      'current_screen', row_data.current_screen, 'logo_path', row_data.logo_path,
      'work_email', row_data.work_email, 'website', row_data.website, 'phone', row_data.phone,
      'years_in_business', row_data.years_in_business, 'industry', row_data.industry,
      'about', row_data.about, 'campaign_types', row_data.campaign_types,
      'partnership_goal', row_data.partnership_goal, 'revision', row_data.revision,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    ))
      from public.brand_onboarding_drafts row_data where row_data.owner_user_id = v_actor), '[]'::jsonb),
    'creator_social_accounts', coalesce((select pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'id', row_data.id, 'platform', row_data.platform,
        'display_handle', row_data.display_handle, 'state', row_data.state,
        'ownership_verified_at', row_data.ownership_verified_at,
        'last_synced_at', row_data.last_synced_at,
        'disconnected_at', row_data.disconnected_at,
        'created_at', row_data.created_at, 'updated_at', row_data.updated_at
      )) from public.creator_social_connections row_data
      where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'featured_social_accounts', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'connection_id', row_data.connection_id, 'created_at', row_data.created_at
    )) from public.creator_featured_social_accounts row_data
      where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'profile_media_records', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'profile_id', row_data.profile_id, 'bucket_id', row_data.bucket_id,
      'storage_path', row_data.storage_path, 'verified_at', row_data.verified_at
    )) from public.profile_media_records row_data
      where row_data.owner_user_id = v_actor), '[]'::jsonb),
    'campaigns', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'kind', row_data.kind, 'visibility', row_data.visibility,
      'state', row_data.state, 'application_intake', row_data.application_intake,
      'capacity', row_data.capacity, 'applications_close_at', row_data.applications_close_at,
      'latest_version', row_data.latest_version, 'published_version', row_data.published_version,
      'published_at', row_data.published_at, 'created_at', row_data.created_at,
      'updated_at', row_data.updated_at, 'is_my_campaign', row_data.created_by_user_id = v_actor
    )) from public.campaigns row_data where row_data.id = any(v_campaign_ids)), '[]'::jsonb),
    'campaign_versions', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'campaign_id', version_row.campaign_id, 'version', version_row.version,
      'kind', version_row.kind, 'title', version_row.title, 'brief', version_row.brief,
      'requirements', version_row.requirements, 'deliverables_summary', version_row.deliverables_summary,
      'rights_summary', version_row.rights_summary, 'account_requirements', version_row.account_requirements,
      'flat_pay_minor', version_row.flat_pay_minor, 'currency_code', version_row.currency_code,
      'commission_terms', version_row.commission_terms, 'product_terms', version_row.product_terms,
      'reimbursement_terms', version_row.reimbursement_terms, 'due_at', version_row.due_at,
      'deliverable_items', version_row.deliverable_items,
      'required_two_account_platforms', version_row.required_two_account_platforms,
      'created_at', version_row.created_at
    )) from public.campaign_versions version_row
      join public.campaigns campaign on campaign.id = version_row.campaign_id
      where version_row.campaign_id = any(v_campaign_ids)
        and (
          campaign.created_by_user_id = v_actor
          or campaign.brand_workspace_id = any(v_workspace_ids)
          or version_row.version = campaign.published_version
          or exists (
            select 1 from public.campaign_applications application
            where application.campaign_id = version_row.campaign_id
              and application.campaign_version = version_row.version
              and application.creator_user_id = v_actor
          )
          or exists (
            select 1 from public.deals deal
            where deal.campaign_id = version_row.campaign_id
              and deal.campaign_version = version_row.version
              and deal.creator_user_id = v_actor
          )
        )), '[]'::jsonb),
    'applications', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'campaign_id', row_data.campaign_id,
      'campaign_version', row_data.campaign_version,
      'state', row_data.state, 'pitch', row_data.pitch,
      'submitted_at', row_data.submitted_at, 'updated_at', row_data.updated_at
    )) from public.campaign_applications row_data where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'application_account_selections', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'application_id', row_data.application_id, 'connection_id', row_data.connection_id,
      'position', row_data.position, 'platform', row_data.platform
    )) from public.application_account_selections row_data where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'deals', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'application_id', row_data.application_id,
      'campaign_id', row_data.campaign_id, 'campaign_version', row_data.campaign_version,
      'creator_profile_id', row_data.creator_profile_id, 'stage', row_data.stage,
      'current_contract_version', row_data.current_contract_version,
      'accepted_at', row_data.accepted_at, 'created_at', row_data.created_at,
      'updated_at', row_data.updated_at, 'my_role', case when row_data.creator_user_id = v_actor then 'creator' else 'brand' end
    )) from public.deals row_data where row_data.id = any(v_deal_ids)), '[]'::jsonb),
    'outreach_offers', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'campaign_id', row_data.campaign_id,
      'campaign_version', row_data.campaign_version, 'state', row_data.state,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at,
      'creator_response', case when row_data.creator_user_id = v_actor then row_data.creator_response else null end,
      'creator_response_at', case when row_data.creator_user_id = v_actor then row_data.creator_response_at else null end,
      'expires_at', row_data.expires_at,
      'my_role', case when row_data.creator_user_id = v_actor then 'creator' else 'brand' end
    ))
      from public.campaign_outreach_offers row_data
      where row_data.creator_user_id = v_actor
        or row_data.brand_workspace_id = any(v_workspace_ids)), '[]'::jsonb),
    'contract_versions', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'deal_id', row_data.deal_id, 'version', row_data.version, 'state', row_data.state,
      'commercial_terms', row_data.commercial_terms,
      'legal_template_version', row_data.legal_template_version,
      'created_at', row_data.created_at, 'sent_at', row_data.sent_at, 'signed_at', row_data.signed_at,
      'signing_policy_version', row_data.signing_policy_version,
      'commercial_terms_sha256', row_data.commercial_terms_sha256
    )) from public.contract_versions row_data where row_data.deal_id = any(v_deal_ids)), '[]'::jsonb),
    'brand_contract_templates', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'workspace_id', row_data.workspace_id, 'name', row_data.name,
      'campaign_kind', row_data.campaign_kind, 'payment_schedule', row_data.payment_schedule,
      'additional_terms', row_data.additional_terms, 'version', row_data.version,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from public.brand_contract_templates row_data
      where row_data.workspace_id = any(v_workspace_ids) and row_data.created_by_user_id = v_actor), '[]'::jsonb),
    'payment_obligations', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'deal_id', row_data.deal_id, 'contract_version', row_data.contract_version,
      'amount_minor', row_data.amount_minor, 'currency_code', row_data.currency_code,
      'funding_status', row_data.funding_status, 'submission_status', row_data.submission_status,
      'version', row_data.version, 'brand_submitted_at', row_data.brand_submitted_at,
      'brand_submission_cancelled_at', row_data.brand_submission_cancelled_at,
      'processor_funds_received_at', row_data.processor_funds_received_at,
      'processor_funds_cleared_at', row_data.processor_funds_cleared_at,
      'processor_funds_returned_at', row_data.processor_funds_returned_at,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from public.deal_payment_obligations row_data where row_data.deal_id = any(v_deal_ids)), '[]'::jsonb),
    'deal_deliverables', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'deal_id', row_data.deal_id, 'campaign_item_id', row_data.campaign_item_id,
      'position', row_data.position, 'title', row_data.title, 'instructions', row_data.instructions,
      'state', row_data.state, 'current_version', row_data.current_version,
      'reviewed_version', row_data.reviewed_version, 'review_started_at', row_data.review_started_at,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from public.deal_deliverables row_data where row_data.deal_id = any(v_deal_ids)), '[]'::jsonb),
    'deal_deliverable_submissions', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'deliverable_id', row_data.deliverable_id, 'version', row_data.version,
      'url', row_data.url, 'submitted_at', row_data.submitted_at
    ))
      from public.deal_deliverable_submissions row_data
      join public.deal_deliverables deliverable on deliverable.id = row_data.deliverable_id
      where deliverable.deal_id = any(v_deal_ids)
        and row_data.submitted_by_user_id = v_actor), '[]'::jsonb),
    'deal_deliverable_reviews', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'deliverable_id', row_data.deliverable_id, 'submission_version', row_data.submission_version,
      'event_type', row_data.event_type, 'feedback', row_data.feedback,
      'occurred_at', row_data.occurred_at
    ))
      from public.deal_deliverable_review_events row_data
      join public.deal_deliverables deliverable on deliverable.id = row_data.deliverable_id
      where deliverable.deal_id = any(v_deal_ids)
        and row_data.actor_user_id = v_actor), '[]'::jsonb),
    'deal_messages', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'deal_id', row_data.deal_id, 'body', row_data.body, 'sent_at', row_data.sent_at
    )) from public.deal_private_messages row_data where row_data.deal_id = any(v_deal_ids)
        and row_data.sender_user_id = v_actor), '[]'::jsonb),
    'campaign_room_messages', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'campaign_id', row_data.campaign_id, 'channel', row_data.channel,
      'body', row_data.body, 'sent_at', row_data.sent_at
    )) from public.campaign_room_messages row_data where row_data.campaign_id = any(v_campaign_ids)
        and row_data.sender_user_id = v_actor), '[]'::jsonb),
    'creator_friend_messages', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'body', row_data.body, 'sent_at', row_data.sent_at
    )) from public.creator_friend_messages row_data where row_data.sender_user_id = v_actor), '[]'::jsonb),
    'creator_circle_messages', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'circle_id', row_data.circle_id, 'channel_id', row_data.channel_id,
      'body', case when row_data.redacted_at is null then row_data.body else null end,
      'sent_at', row_data.sent_at, 'version', row_data.version,
      'redacted_at', row_data.redacted_at
    )) from public.creator_circle_messages row_data where row_data.sender_user_id = v_actor), '[]'::jsonb),
    'creator_friend_connections', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'state', row_data.state, 'requested_by_me', row_data.requested_by_user_id = v_actor,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at, 'decided_at', row_data.decided_at
    )) from public.creator_friend_connections row_data
      where row_data.user_low_id = v_actor or row_data.user_high_id = v_actor), '[]'::jsonb),
    'creator_friend_blocks', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'blocked_by_me', row_data.blocker_user_id = v_actor, 'created_at', row_data.created_at
    )) from public.creator_friend_blocks row_data
      where row_data.blocker_user_id = v_actor or row_data.blocked_user_id = v_actor), '[]'::jsonb),
    'creator_friend_analytics_sharing', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'is_my_consent', row_data.creator_user_id = v_actor,
      'is_shared', row_data.is_shared, 'version', row_data.version, 'updated_at', row_data.updated_at
    )) from public.creator_friend_analytics_share_state row_data
      where row_data.creator_user_id = v_actor or row_data.friend_user_id = v_actor), '[]'::jsonb),
    'creator_circles', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'name', row_data.name, 'focus', row_data.focus,
      'other_focus', row_data.other_focus, 'purpose', row_data.purpose,
      'visibility', row_data.visibility, 'invite_policy', row_data.invite_policy,
      'state', row_data.state, 'version', row_data.version,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from public.creator_circles row_data where row_data.owner_user_id = v_actor), '[]'::jsonb),
    'creator_circle_memberships', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'circle_id', row_data.circle_id, 'role', row_data.role, 'state', row_data.state,
      'version', row_data.version, 'joined_at', row_data.joined_at, 'updated_at', row_data.updated_at
    )) from public.creator_circle_memberships row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'support_tickets', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'category', row_data.category, 'client_version', row_data.client_version,
      'subject', row_data.subject, 'status', row_data.status, 'version', row_data.version,
      'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    )) from cosign_private.support_tickets row_data where row_data.requester_user_id = v_actor), '[]'::jsonb),
    'support_messages', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'ticket_id', row_data.ticket_id, 'body', row_data.body,
      'created_at', row_data.created_at, 'author_role', row_data.author_role
    )) from cosign_private.support_ticket_messages row_data
      where row_data.actor_user_id = v_actor and row_data.author_role = 'requester'), '[]'::jsonb),
    'notifications', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', row_data.id, 'recipient_role', row_data.recipient_role,
      'event_type', row_data.event_type, 'source_kind', row_data.source_kind,
      'created_at', row_data.created_at, 'read_at', row_data.read_at,
      'in_app_delivered_at', row_data.in_app_delivered_at,
      'push_state', row_data.push_state, 'email_state', row_data.email_state
    ))
      from public.in_app_notifications row_data where row_data.recipient_user_id = v_actor), '[]'::jsonb),
    'notification_preferences', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'role', row_data.role, 'push_enabled', row_data.push_enabled,
      'email_enabled', row_data.email_enabled, 'category_preferences', row_data.category_preferences,
      'version', row_data.version, 'created_at', row_data.created_at, 'updated_at', row_data.updated_at
    ))
      from public.notification_preferences row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'user_preferences', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'appearance', row_data.appearance, 'updated_at', row_data.updated_at
    ))
      from public.user_preferences row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'product_analytics_preferences', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'enabled', row_data.enabled, 'version', row_data.version, 'updated_at', row_data.updated_at
    ))
      from public.product_analytics_preferences row_data where row_data.user_id = v_actor), '[]'::jsonb),
    'product_analytics_events', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'event_name', row_data.event_name, 'route_key', row_data.route_key,
      'role', row_data.role, 'recorded_at', row_data.recorded_at
    ))
      from public.product_analytics_events row_data where row_data.actor_user_id = v_actor), '[]'::jsonb),
    'creator_credit_entries', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'entry_id', row_data.entry_id, 'entry_type', row_data.entry_type,
      'source_type', row_data.source_type, 'amount', row_data.amount,
      'reason_code', row_data.reason_code, 'related_entry_id', row_data.related_entry_id,
      'created_at', row_data.created_at
    ))
      from cosign_private.creator_credit_ledger_entries row_data where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'creator_credit_events', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'entry_id', row_data.entry_id, 'state', row_data.state,
      'reason_code', row_data.reason_code, 'occurred_at', row_data.occurred_at
    ))
      from cosign_private.creator_credit_ledger_events row_data
      where row_data.entry_id = any(v_credit_entry_ids)), '[]'::jsonb),
    'creator_login_streak_checkins', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'local_date', row_data.local_date, 'time_zone', row_data.time_zone,
      'checked_in_at', row_data.checked_in_at, 'streak_days', row_data.streak_days,
      'longest_streak_days', row_data.longest_streak_days
    ))
      from cosign_private.creator_login_streak_checkins row_data where row_data.creator_user_id = v_actor), '[]'::jsonb),
    'deletion_requests', coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'request_id', row_data.request_id, 'status', row_data.status,
      'requested_at', row_data.requested_at, 'confirmed_at', row_data.confirmed_at,
      'cancelled_at', row_data.cancelled_at
    )) from cosign_private.account_deletion_requests row_data
      where row_data.owner_user_id = v_actor), '[]'::jsonb)
  ) into v_data;

  return pg_catalog.jsonb_build_object(
    'status', 'ready',
    'export_version', '2026-10-22.v1',
    'request_id', p_request_id,
    'generated_at', v_generated_at,
    'account', coalesce(v_account, '{}'::jsonb),
    'data', coalesce(v_data, '{}'::jsonb),
    'exclusions', pg_catalog.jsonb_build_array(
      'Authentication password hashes, active tokens, OAuth credentials, and provider account identifiers are excluded.',
      'Messages and support replies authored by other people are excluded.',
      'Internal safety reports, staff notes, fraud-prevention signals, and audit event contents are excluded.',
      'Provider-side payment processor event payloads are excluded; user-visible payment obligations and statuses are included.',
      'Stored file bytes and unregistered Storage objects are not included; registered profile media paths are included.'
    )
  );
end;
$$;
revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;
comment on function public.export_my_account_data(uuid) is
  'Creates a content-free export request receipt and returns the signed-in user’s allowlisted account data; retries do not persist or duplicate a JSON copy.';

comment on table cosign_private.account_deletion_requests is
  'User-submitted deletion requests only. Confirmation queues a review; no Auth, database, or Storage deletion is performed here.';
comment on table cosign_private.account_deletion_storage_manifest is
  'Owner-scoped Storage object references staged after confirmation. There is no delete worker until retention approval is complete.';

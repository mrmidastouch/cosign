-- Add a durable, retryable Storage-erasure phase to the account-deletion
-- workflow. This migration does not enable the worker. The full erasure
-- pipeline must be ready before the separate readiness switch can be enabled.

alter table cosign_private.account_lifecycle_policy_control
  add column deletion_erasure_ready boolean not null default false,
  add constraint account_lifecycle_worker_requires_full_erasure
    check (not deletion_worker_ready or deletion_erasure_ready);

create or replace function cosign_private.account_deletion_policy_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'deletion_execution_enabled', control.deletion_execution_enabled,
    'review_required', not (
      control.deletion_execution_enabled
      and control.deletion_worker_ready
      and control.deletion_erasure_ready
      and control.policy_version <> 'pending-founder-and-privacy-review'
      and not exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      )
    ),
    'policy_approved', control.deletion_execution_enabled
      and control.deletion_worker_ready
      and control.deletion_erasure_ready
      and control.policy_version <> 'pending-founder-and-privacy-review'
      and not exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      ),
    'outstanding_checks', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('gate', gate.gate_key, 'label', gate.label)
        order by gate.gate_key
      )
      from cosign_private.account_lifecycle_policy_gates gate
      where gate.disposition = 'pending'
    ), '[]'::jsonb) || case
      when not control.deletion_erasure_ready then
        pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
          'gate', 'full_erasure_worker',
          'label', 'Complete and review the full data erasure worker'
        ))
      else '[]'::jsonb
    end
  )
  from cosign_private.account_lifecycle_policy_control control
  where control.singleton;
$$;
revoke all on function cosign_private.account_deletion_policy_status()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.account_deletion_preflight_for(
  p_owner_user_id uuid
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_workspace_transfers integer;
  v_active_deals integer;
  v_unresolved_payments integer;
  v_open_safety_cases integer;
  v_connected_social_accounts integer;
begin
  select count(*)::integer into v_workspace_transfers
    from public.brand_workspaces workspace
    where workspace.created_by_user_id = p_owner_user_id
      or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = workspace.id
          and membership.user_id = p_owner_user_id
          and membership.role = 'owner'
          and membership.revoked_at is null
      );

  select count(*)::integer into v_active_deals
    from public.deals deal
    where deal.stage not in ('completed', 'read_only_archive')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

  select count(*)::integer into v_unresolved_payments
    from public.deal_payment_obligations obligation
    join public.deals deal on deal.id = obligation.deal_id
    where obligation.funding_status in ('not_received', 'received')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

  select count(*)::integer into v_open_safety_cases
    from cosign_private.creator_safety_reports report
    where report.state in ('open', 'reviewing')
      and (report.reporter_user_id = p_owner_user_id
        or report.target_user_id = p_owner_user_id);

  select count(*)::integer into v_connected_social_accounts from (
    select connection.id as connection_id
      from public.creator_social_connections connection
      where connection.creator_user_id = p_owner_user_id
        and connection.state not in ('disconnected', 'revoked', 'provider_unavailable')
    union
    select credential.connection_id
      from cosign_private.instagram_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.tiktok_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.youtube_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
  ) connected;

  return pg_catalog.jsonb_build_object(
    'workspace_ownership_transfer_count', v_workspace_transfers,
    'active_deal_count', v_active_deals,
    'unresolved_payment_count', v_unresolved_payments,
    'open_safety_case_count', v_open_safety_cases,
    'connected_social_account_count', v_connected_social_accounts,
    'eligible', v_workspace_transfers = 0
      and v_active_deals = 0
      and v_unresolved_payments = 0
      and v_open_safety_cases = 0
      and v_connected_social_accounts = 0
  );
end;
$$;
revoke all on function cosign_private.account_deletion_preflight_for(uuid)
  from public, anon, authenticated, service_role;

alter table cosign_private.account_deletion_requests
  add column erasure_phase text not null default 'storage'
    check (erasure_phase in ('storage', 'relational', 'auth', 'complete')),
  add column erasure_subject_user_id uuid,
  add column relational_redaction_completed_at timestamptz,
  add column worker_lease_token uuid,
  add column storage_cleanup_completed_at timestamptz;

alter table cosign_private.account_deletion_storage_manifest
  add column storage_removed_at timestamptz;

create index account_deletion_storage_pending_idx
  on cosign_private.account_deletion_storage_manifest
    (request_id, bucket_id, object_name)
  where storage_removed_at is null;

-- A worker can claim one due request at a time. A 30-day cancellation deadline,
-- all policy approvals, the existing global kill switch, and an explicit
-- full-erasure readiness flag are all required. This cannot run as a storage-
-- only deletion worker.
create function public.claim_account_deletion_erasure_work()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_owner_user_id uuid;
  v_token uuid := pg_catalog.gen_random_uuid();
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_preflight jsonb;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;

  if not exists (
    select 1 from cosign_private.account_lifecycle_policy_control control
    where control.singleton
      and control.deletion_execution_enabled
      and control.deletion_worker_ready
      and control.deletion_erasure_ready
      and control.policy_version <> 'pending-founder-and-privacy-review'
  ) or exists (
    select 1 from cosign_private.account_lifecycle_policy_gates gate
    where gate.disposition = 'pending'
  ) then
    return null;
  end if;

  select request.* into v_request
    from cosign_private.account_deletion_requests request
    where coalesce(request.erasure_subject_user_id, request.owner_user_id) is not null
      and request.cancellation_deadline_at <= v_now
      and (
        (request.status = 'scheduled' and request.erasure_phase = 'storage')
        or (request.status = 'processing'
          and request.erasure_phase in ('storage', 'relational', 'auth')
          and request.worker_lease_until < v_now)
      )
    order by request.cancellation_deadline_at, request.request_id
    for update skip locked
    limit 1;
  if not found then return null; end if;

  v_owner_user_id := coalesce(
    v_request.erasure_subject_user_id, v_request.owner_user_id
  );
  if v_request.erasure_phase in ('storage', 'relational') then
    v_preflight := cosign_private.account_deletion_preflight_for(v_owner_user_id);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      update cosign_private.account_deletion_requests request
        set last_error_code = 'account_deletion_preflight_blocked'
        where request.request_id = v_request.request_id;
      return null;
    end if;
  elsif v_request.erasure_phase = 'auth'
      and (v_request.relational_redaction_completed_at is null
        or v_request.erasure_subject_user_id is null) then
    update cosign_private.account_deletion_requests request
      set last_error_code = 'account_deletion_relational_phase_incomplete'
      where request.request_id = v_request.request_id;
    return null;
  end if;

  update cosign_private.account_deletion_requests request
    set status = 'processing',
        deletion_started_at = coalesce(request.deletion_started_at, v_now),
        worker_lease_until = v_now + interval '5 minutes',
        worker_lease_token = v_token,
        attempt_count = request.attempt_count + 1,
        last_error_code = null
    where request.request_id = v_request.request_id
    returning * into v_request;

  update cosign_private.account_deletion_storage_manifest manifest
    set cleanup_state = 'approved_for_cleanup'
    where manifest.request_id = v_request.request_id
      and manifest.cleanup_state = 'pending_retention_approval';

  return pg_catalog.jsonb_build_object(
    'request_id', v_request.request_id,
    'owner_user_id', v_owner_user_id,
    'lease_token', v_request.worker_lease_token,
    'phase', v_request.erasure_phase
  );
end;
$$;
revoke all on function public.claim_account_deletion_erasure_work()
  from public, anon, authenticated;
grant execute on function public.claim_account_deletion_erasure_work()
  to service_role;

create function public.list_account_deletion_storage_work(
  p_request_id uuid,
  p_lease_token uuid,
  p_limit integer default 50
)
returns table (bucket_id text, object_name text)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null
      or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;
  if not exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
      and request.status = 'processing'
      and request.erasure_phase = 'storage'
      and request.worker_lease_token = p_lease_token
      and request.worker_lease_until > pg_catalog.clock_timestamp()
  ) then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;

  return query
  select manifest.bucket_id, manifest.object_name
    from cosign_private.account_deletion_storage_manifest manifest
    where manifest.request_id = p_request_id
      and manifest.cleanup_state = 'approved_for_cleanup'
      and manifest.storage_removed_at is null
    order by manifest.bucket_id, manifest.object_name
    limit p_limit;
end;
$$;
revoke all on function public.list_account_deletion_storage_work(uuid, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_account_deletion_storage_work(uuid, uuid, integer)
  to service_role;

create function public.mark_account_deletion_storage_object_removed(
  p_request_id uuid,
  p_lease_token uuid,
  p_bucket_id text,
  p_object_name text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null
      or p_bucket_id not in (
        'public-profile-media', 'brand-public-media', 'campaign-shop-media'
      ) or p_object_name is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;

  update cosign_private.account_deletion_storage_manifest manifest
    set storage_removed_at = coalesce(manifest.storage_removed_at, v_now)
    from cosign_private.account_deletion_requests request
    where manifest.request_id = p_request_id
      and manifest.bucket_id = p_bucket_id
      and manifest.object_name = p_object_name
      and request.request_id = manifest.request_id
      and request.status = 'processing'
      and request.erasure_phase = 'storage'
      and request.worker_lease_token = p_lease_token
      and request.worker_lease_until > v_now
      and manifest.cleanup_state = 'approved_for_cleanup';
  if not found and not exists (
    select 1 from cosign_private.account_deletion_storage_manifest manifest
    join cosign_private.account_deletion_requests request
      on request.request_id = manifest.request_id
    where manifest.request_id = p_request_id
      and manifest.bucket_id = p_bucket_id
      and manifest.object_name = p_object_name
      and manifest.storage_removed_at is not null
      and request.status = 'processing'
      and request.erasure_phase = 'storage'
      and request.worker_lease_token = p_lease_token
      and request.worker_lease_until > v_now
  ) then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;

  update cosign_private.account_deletion_requests request
    set worker_lease_until = v_now + interval '5 minutes'
    where request.request_id = p_request_id
      and request.worker_lease_token = p_lease_token;
  return true;
end;
$$;
revoke all on function public.mark_account_deletion_storage_object_removed(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.mark_account_deletion_storage_object_removed(uuid, uuid, text, text)
  to service_role;

create function public.release_account_deletion_storage_lease(
  p_request_id uuid,
  p_lease_token uuid,
  p_error_code text default null
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null
      or (p_error_code is not null and p_error_code not in (
        'storage_unavailable', 'storage_request_failed', 'storage_response_invalid',
        'relational_unavailable', 'auth_delete_unavailable', 'worker_response_invalid'
      )) then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;
  update cosign_private.account_deletion_requests request
    set worker_lease_until = pg_catalog.clock_timestamp(),
        worker_lease_token = null,
        last_error_code = p_error_code
    where request.request_id = p_request_id
      and request.status = 'processing'
      and request.erasure_phase in ('storage', 'relational', 'auth')
      and request.worker_lease_token = p_lease_token;
  return found;
end;
$$;
revoke all on function public.release_account_deletion_storage_lease(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.release_account_deletion_storage_lease(uuid, uuid, text)
  to service_role;

-- Complete the Storage phase only. The request remains in processing and the
-- next phase cannot be claimed until the full relational/Auth erasure phase is
-- implemented and reviewed.
create function public.finish_account_deletion_storage_phase(
  p_request_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
      and request.status = 'processing'
      and request.erasure_phase = 'storage'
      and request.worker_lease_token = p_lease_token
      and request.worker_lease_until > v_now
  ) then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;
  if exists (
    select 1 from cosign_private.account_deletion_storage_manifest manifest
    where manifest.request_id = p_request_id
      and manifest.storage_removed_at is null
  ) then
    return false;
  end if;

  update cosign_private.account_deletion_requests request
    set erasure_phase = 'relational',
        storage_cleanup_completed_at = coalesce(request.storage_cleanup_completed_at, v_now),
        worker_lease_until = v_now + interval '5 minutes',
        last_error_code = null
    where request.request_id = p_request_id;
  return true;
end;
$$;
revoke all on function public.finish_account_deletion_storage_phase(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.finish_account_deletion_storage_phase(uuid, uuid)
  to service_role;

comment on function public.claim_account_deletion_erasure_work() is
  'Claims one due Storage, relational-redaction, or Auth-deletion phase only when all policy gates, global kill switches, and full-erasure readiness are enabled; the default configuration returns no work.';
comment on function public.finish_account_deletion_storage_phase(uuid, uuid) is
  'Marks Storage complete and advances the same lease to relational redaction; the separate final RPC marks completion only after Auth deletion.';

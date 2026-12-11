-- Report the founder-approved blockers that must be cleared before destructive
-- account deletion can be scheduled. This migration does not enable deletion,
-- change any request state, or erase account data.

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
    where obligation.funding_status <> 'cleared'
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

  return pg_catalog.jsonb_build_object(
    'workspace_ownership_transfer_count', v_workspace_transfers,
    'active_deal_count', v_active_deals,
    'unresolved_payment_count', v_unresolved_payments,
    'open_safety_case_count', v_open_safety_cases,
    'eligible', v_workspace_transfers = 0
      and v_active_deals = 0
      and v_unresolved_payments = 0
      and v_open_safety_cases = 0
  );
end;
$$;
revoke all on function cosign_private.account_deletion_preflight_for(uuid)
  from public, anon, authenticated, service_role;

create or replace function cosign_private.account_deletion_policy_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'deletion_execution_enabled', control.deletion_execution_enabled,
    'review_required', not (
      control.deletion_execution_enabled
      and not exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      )
    ),
    'policy_approved', control.deletion_execution_enabled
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
    ), '[]'::jsonb)
  )
  from cosign_private.account_lifecycle_policy_control control
  where control.singleton;
$$;
revoke all on function cosign_private.account_deletion_policy_status()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.account_deletion_status_for(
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
      ) end,
    'preflight', cosign_private.account_deletion_preflight_for(p_owner_user_id)
  );
end;
$$;
revoke all on function cosign_private.account_deletion_status_for(uuid, uuid)
  from public, anon, authenticated, service_role;

comment on function cosign_private.account_deletion_preflight_for(uuid) is
  'Returns only aggregate, server-derived deletion blockers for the signed-in account status flow. It does not authorize or execute deletion.';

create or replace function public.confirm_my_account_deletion(
  p_request_id uuid,
  p_confirmation text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
  v_preflight jsonb;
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

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':account-deletion', 0)
  );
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
    v_preflight := cosign_private.account_deletion_preflight_for(v_actor);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
    end if;

    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = pg_catalog.now(),
          confirmation_version = '2026-10-29.v2'
      where request.request_id = p_request_id
      returning * into v_request;

    -- Stage only Storage object references owned by the authenticated user.
    -- This inventory is not a delete queue and no object bytes are removed.
    insert into cosign_private.account_deletion_storage_manifest (
      request_id, owner_user_id, bucket_id, object_name
    )
      select p_request_id, v_actor, object.bucket_id, object.name
      from storage.objects object
      where object.owner_id = v_actor::text
        and object.bucket_id in (
          'public-profile-media', 'brand-public-media', 'campaign-shop-media'
        )
        -- A transferred Brand profile can still reference an object whose
        -- Storage owner metadata names the former account. Keep that shared
        -- logo out of the former owner's cleanup manifest.
        and not exists (
          select 1 from public.profile_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
            and media.owner_user_id <> v_actor
        )
        -- Shop product images belong to shared campaigns. The uploader's
        -- Storage owner_id does not make them private account assets.
        and not exists (
          select 1 from public.campaign_shop_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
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

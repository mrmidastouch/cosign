-- Record the approved duration on the exact consented request. Deployment
-- creates no approval, selects no duration, and changes no execution switch.
begin;

alter table cosign_private.account_lifecycle_policy_control
  add column deletion_cancellation_days integer check (deletion_cancellation_days > 0);

alter table cosign_private.account_deletion_requests
  add column cancellation_policy_version text,
  add column cancellation_days integer,
  drop constraint account_deletion_request_state_timestamps;

-- Legacy review-only requests keep a null deadline. Existing terminal records
-- remain readable, but a legacy unversioned schedule cannot start new erasure.
alter table cosign_private.account_deletion_requests
  add constraint account_deletion_request_policy_snapshot check (
    (cancellation_policy_version is null and cancellation_days is null)
    or (cancellation_policy_version is not null and cancellation_days > 0
      and cancellation_days is not null and confirmed_at is not null
      and cancellation_deadline_at is not null
      and cancellation_deadline_at = confirmed_at + interval '24 hours' * cancellation_days)
  );

alter table cosign_private.account_deletion_requests
  add constraint account_deletion_request_state_timestamps check (
    (status = 'requested'
      and confirmed_at is null and scheduled_at is null
      and cancellation_deadline_at is null and deletion_started_at is null
      and completed_at is null and cancelled_at is null
      and worker_lease_until is null)
    or (status = 'confirmed_pending_review'
      and confirmed_at is not null and scheduled_at is null
      and (cancellation_deadline_at is null) = (cancellation_policy_version is null)
      and deletion_started_at is null
      and completed_at is null and cancelled_at is null
      and worker_lease_until is null)
    or (status = 'scheduled'
      and confirmed_at is not null and scheduled_at is not null
      and cancellation_deadline_at is not null
      and scheduled_at >= confirmed_at
      and scheduled_at >= cancellation_deadline_at
      and cancellation_deadline_at >= confirmed_at
      and deletion_started_at is null and completed_at is null
      and cancelled_at is null and worker_lease_until is null)
    or (status = 'processing'
      and confirmed_at is not null and scheduled_at is not null
      and cancellation_deadline_at is not null
      and scheduled_at >= confirmed_at
      and scheduled_at >= cancellation_deadline_at
      and cancellation_deadline_at >= confirmed_at
      and deletion_started_at is not null and completed_at is null
      and deletion_started_at >= cancellation_deadline_at
      and cancelled_at is null and worker_lease_until is not null)
    or (status = 'completed'
      and confirmed_at is not null and scheduled_at is not null
      and cancellation_deadline_at is not null
      and scheduled_at >= confirmed_at
      and scheduled_at >= cancellation_deadline_at
      and cancellation_deadline_at >= confirmed_at
      and deletion_started_at is not null and completed_at is not null
      and deletion_started_at >= cancellation_deadline_at
      and cancelled_at is null and worker_lease_until is null)
    or (status = 'cancelled'
      and cancelled_at is not null and completed_at is null
      and worker_lease_until is null)
  );

create function cosign_private.active_account_deletion_cancellation_policy()
returns table (policy_version text, cancellation_days integer)
language sql stable security definer set search_path = '' as $$
  select control.policy_version, control.deletion_cancellation_days
  from cosign_private.account_lifecycle_policy_control control
  where control.singleton
    and control.policy_version <> 'pending-founder-and-privacy-review'
    and control.policy_version = pg_catalog.btrim(control.policy_version)
    and control.policy_version <> ''
    and control.deletion_cancellation_days is not null
    and exists (
      select 1 from cosign_private.account_lifecycle_policy_gates gate
      where gate.gate_key = 'deletion_cancellation_duration'
        and gate.disposition = 'approved'
    )
    and not exists (
      select 1 from cosign_private.account_lifecycle_policy_gates gate
      where gate.disposition = 'pending'
    );
$$;
revoke all on function cosign_private.active_account_deletion_cancellation_policy()
  from public, anon, authenticated, service_role;

-- Serialize consent and the start of work with updates to the rollout controls.
create function cosign_private.lock_account_deletion_policy()
returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from cosign_private.account_lifecycle_policy_control where singleton for share;
  perform 1 from cosign_private.account_lifecycle_policy_gates order by gate_key for share;
end;
$$;
revoke all on function cosign_private.lock_account_deletion_policy()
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
  v_execution_ready boolean := (v_status ->> 'policy_approved')::boolean;
  v_policy jsonb;
begin
  select pg_catalog.to_jsonb(policy) into v_policy
  from cosign_private.active_account_deletion_cancellation_policy() policy;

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
    'policy_approved', v_policy is not null,
    'review_required', v_policy is null,
    'confirmation_policy', v_policy,
    'request', case when v_request.request_id is null then null else
      pg_catalog.jsonb_build_object(
        'request_id', v_request.request_id,
        'status', v_request.status,
        'requested_at', v_request.requested_at,
        'confirmed_at', v_request.confirmed_at,
        'scheduled_at', v_request.scheduled_at,
        'cancellation_deadline_at', v_request.cancellation_deadline_at,
        'cancellation_policy_version', v_request.cancellation_policy_version,
        'cancellation_days', v_request.cancellation_days,
        'can_cancel', v_request.status in ('requested', 'confirmed_pending_review')
          or (v_request.status = 'scheduled' and (
            v_execution_ready is not true
            or v_policy is null
            or v_request.cancellation_policy_version is distinct from (v_policy ->> 'policy_version')
            or v_request.cancellation_days is distinct from (v_policy ->> 'cancellation_days')::integer
            or v_request.cancellation_deadline_at > pg_catalog.statement_timestamp()
          )),
        'deletion_started_at', v_request.deletion_started_at,
        'completed_at', v_request.completed_at,
        'cancelled_at', v_request.cancelled_at
      ) end,
    'preflight', cosign_private.account_deletion_preflight_for(p_owner_user_id)
  );
end;
$$;
create function cosign_private.confirm_account_deletion_request(
  p_request_id uuid,
  p_confirmation text,
  p_expected_policy_version text,
  p_expected_cancellation_days integer
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
  v_preflight jsonb;
  v_now timestamptz;
  v_deadline timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_confirmation is distinct from 'DELETE MY COSIGN ACCOUNT' then
    raise exception 'invalid_deletion_confirmation' using errcode = '22023';
  end if;

  if p_expected_policy_version is not null then
    perform cosign_private.lock_account_deletion_policy();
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

  -- Replays identify the original consent even after the active policy changes.
  if v_request.status <> 'requested' and p_expected_policy_version is not null
      and (v_request.cancellation_policy_version is distinct from p_expected_policy_version
        or v_request.cancellation_days is distinct from p_expected_cancellation_days) then
    raise exception 'account_deletion_policy_changed' using errcode = '40001';
  end if;

  if v_request.status = 'requested' then
    if p_expected_policy_version is not null and not exists (
      select 1 from cosign_private.active_account_deletion_cancellation_policy() policy
      where policy.policy_version = p_expected_policy_version
        and policy.cancellation_days = p_expected_cancellation_days
    ) then
      raise exception 'account_deletion_policy_changed' using errcode = '40001';
    end if;
    if not cosign_private.current_user_recently_reauthenticated() then
      raise exception 'account_deletion_reauthentication_required' using errcode = '42501';
    end if;

    v_preflight := cosign_private.account_deletion_preflight_for(v_actor);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
    end if;

    v_now := pg_catalog.clock_timestamp();
    v_deadline := v_now + interval '24 hours' * p_expected_cancellation_days;
    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = v_now,
          cancellation_deadline_at = v_deadline,
          cancellation_policy_version = p_expected_policy_version,
          cancellation_days = p_expected_cancellation_days,
          confirmation_version = case when p_expected_policy_version is null
            then '2026-11-09.v1' else '2026-11-28.v1' end
      where request.request_id = p_request_id
      returning * into v_request;

    insert into cosign_private.account_deletion_storage_manifest (
      request_id, owner_user_id, bucket_id, object_name
    )
      select p_request_id, v_actor, object.bucket_id, object.name
      from storage.objects object
      where object.owner_id = v_actor::text
        and object.bucket_id in (
          'public-profile-media', 'brand-public-media', 'campaign-shop-media'
        )
        and not exists (
          select 1 from public.profile_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
            and media.owner_user_id <> v_actor
        )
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
      pg_catalog.jsonb_build_object(
        'status', 'confirmed_pending_review',
        'cancellation_deadline_at', v_deadline,
        'cancellation_duration_policy', coalesce(p_expected_policy_version, 'review_only'),
        'cancellation_days', p_expected_cancellation_days
      )
    );
  end if;

  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;
revoke all on function cosign_private.confirm_account_deletion_request(uuid, text, text, integer)
  from public, anon, authenticated, service_role;

create or replace function public.confirm_my_account_deletion(p_request_id uuid, p_confirmation text)
returns jsonb
language sql security definer set search_path = '' as $$
  select cosign_private.confirm_account_deletion_request(p_request_id, p_confirmation, null, null);
$$;

create function public.confirm_my_account_deletion_with_policy(
  p_request_id uuid,
  p_confirmation text,
  p_expected_policy_version text,
  p_expected_cancellation_days integer
)
returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if p_expected_policy_version is null or p_expected_policy_version = ''
      or p_expected_cancellation_days is null or p_expected_cancellation_days <= 0 then
    raise exception 'invalid_deletion_confirmation' using errcode = '22023';
  end if;
  return cosign_private.confirm_account_deletion_request(
    p_request_id, p_confirmation, p_expected_policy_version, p_expected_cancellation_days
  );
end;
$$;
revoke all on function public.confirm_my_account_deletion_with_policy(uuid, text, text, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.confirm_my_account_deletion_with_policy(uuid, text, text, integer)
  to authenticated;

create or replace function cosign_private.schedule_ready_account_deletions()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_now timestamptz := pg_catalog.now();
  v_count integer := 0;
  v_preflight jsonb;
  v_policy record;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  perform cosign_private.lock_account_deletion_policy();
  select * into v_policy from cosign_private.active_account_deletion_cancellation_policy();
  if not found or (cosign_private.account_deletion_policy_status() ->> 'policy_approved')::boolean is not true then
    return 0;
  end if;

  for v_request in
    select request.*
      from cosign_private.account_deletion_requests request
      where request.status = 'confirmed_pending_review'
        and request.cancellation_policy_version = v_policy.policy_version
        and request.cancellation_days = v_policy.cancellation_days
        and request.confirmed_at is not null
        and request.cancellation_deadline_at is not null
        and request.cancellation_deadline_at <= v_now
      order by request.confirmed_at, request.request_id
      for update skip locked
  loop
    v_preflight := cosign_private.account_deletion_preflight_for(v_request.owner_user_id);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      continue;
    end if;

    update cosign_private.account_deletion_requests request
      set status = 'scheduled',
          scheduled_at = v_now,
          last_error_code = null
      where request.request_id = v_request.request_id
        and request.status = 'confirmed_pending_review'
        and request.confirmed_at is not null
        and request.cancellation_deadline_at is not null
        and request.cancellation_deadline_at <= v_now;

    if found then
      insert into public.audit_events (
        actor_user_id, action, subject_type, subject_id, request_id, details
      ) values (
        null, 'account_deletion_scheduled', 'account_deletion_request',
        v_request.request_id, v_request.request_id,
        pg_catalog.jsonb_build_object(
          'cancellation_deadline_at', v_request.cancellation_deadline_at,
          'policy_version', v_policy.policy_version
        )
      );
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;
create or replace function public.claim_account_deletion_erasure_work()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_owner_user_id uuid;
  v_token uuid := pg_catalog.gen_random_uuid();
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_preflight jsonb;
  v_policy record;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;

  perform cosign_private.lock_account_deletion_policy();
  select * into v_policy from cosign_private.active_account_deletion_cancellation_policy();
  if not found or (cosign_private.account_deletion_policy_status() ->> 'policy_approved')::boolean is not true then
    return null;
  end if;

  select request.* into v_request
    from cosign_private.account_deletion_requests request
    where coalesce(request.erasure_subject_user_id, request.owner_user_id) is not null
      and request.cancellation_deadline_at <= v_now
      and (
        (request.status = 'scheduled' and request.erasure_phase = 'storage'
          and request.cancellation_policy_version = v_policy.policy_version
          and request.cancellation_days = v_policy.cancellation_days)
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

-- Let owners withdraw an unclaimed schedule that lost its policy approval.
create or replace function public.cancel_my_account_deletion(p_request_id uuid)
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

  perform cosign_private.lock_account_deletion_policy();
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
    return cosign_private.account_deletion_status_for(v_actor, p_request_id);
  end if;
  if v_request.status = 'scheduled'
      and v_request.cancellation_deadline_at <= pg_catalog.clock_timestamp()
      and (cosign_private.account_deletion_policy_status() ->> 'policy_approved')::boolean is true
      and exists (
        select 1 from cosign_private.active_account_deletion_cancellation_policy() policy
        where policy.policy_version = v_request.cancellation_policy_version
          and policy.cancellation_days = v_request.cancellation_days
      ) then
    raise exception 'account_deletion_cancellation_window_closed' using errcode = '55000';
  end if;
  if v_request.status not in ('requested', 'confirmed_pending_review', 'scheduled') then
    raise exception 'account_deletion_cancellation_window_closed' using errcode = '55000';
  end if;

  update cosign_private.account_deletion_requests request
    set status = 'cancelled', cancelled_at = pg_catalog.now(),
        worker_lease_until = null
    where request.request_id = p_request_id
    returning * into v_request;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'account_deletion_cancelled', 'account_deletion_request',
    p_request_id, p_request_id,
    pg_catalog.jsonb_build_object('status', 'cancelled')
  );
  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;

commit;

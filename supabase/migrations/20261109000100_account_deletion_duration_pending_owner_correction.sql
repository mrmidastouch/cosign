-- Correct the prior 2026-11-08 migration's false claim that the Owner approved
-- a 30-day cancellation period. The Owner explicitly left this duration open.
-- Keep requests reversible and in staff review with no deadline; the pending
-- policy gate prevents scheduling, and all destructive execution stays off.
begin;

do $$
begin
  if exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.status in ('processing', 'completed')
  ) then
    raise exception 'account_deletion_duration_change_requires_inflight_review';
  end if;
end;
$$;

-- Preserve the Owner's explicit decision as unresolved. The historical 30-day
-- default is not an approved policy and cannot unlock the scheduler.
insert into cosign_private.account_lifecycle_policy_gates (
  gate_key, label, disposition, reviewer_reference, approved_by_user_id, approved_at
) values (
  'deletion_cancellation_duration',
  'Owner decision required for account-deletion cancellation period',
  'pending',
  'Owner has not selected a duration; historical 30-day default is not approved',
  null,
  null
)
on conflict (gate_key) do update
  set label = excluded.label,
      disposition = 'pending',
      reviewer_reference = excluded.reviewer_reference,
      approved_by_user_id = null,
      approved_at = null,
      updated_at = pg_catalog.now();

-- This selects the cancellation duration only. The full deletion policy still
-- requires counsel/operations review, and all execution switches stay off.
update cosign_private.account_lifecycle_policy_control
  set policy_version = 'pending-founder-and-privacy-review',
      deletion_execution_enabled = false,
      deletion_worker_ready = false,
      deletion_erasure_ready = false,
      updated_at = pg_catalog.now()
  where singleton;

alter table cosign_private.account_deletion_requests
  drop constraint account_deletion_request_state_timestamps;

-- Clear the inherited unapproved deadline and return any scheduled request to
-- a reversible staff-review state. Processing/completed requests were rejected
-- above rather than changed under an active erasure.
with reopened as (
  update cosign_private.account_deletion_requests request
    set status = 'confirmed_pending_review',
        scheduled_at = null,
        cancellation_deadline_at = null,
        worker_lease_until = null,
        last_error_code = null
    where request.status in ('scheduled', 'confirmed_pending_review')
    returning request.request_id
)
insert into public.audit_events (
  actor_user_id, action, subject_type, subject_id, request_id, details
)
select null, 'account_deletion_duration_reset_for_owner_decision',
  'account_deletion_request', reopened.request_id, reopened.request_id,
  pg_catalog.jsonb_build_object(
    'status', 'confirmed_pending_review',
    'cancellation_deadline_at', null,
    'reason', 'owner_has_not_selected_a_cancellation_duration'
  )
from reopened;

alter table cosign_private.account_deletion_requests
  add constraint account_deletion_request_state_timestamps check (
    (status = 'requested'
      and confirmed_at is null and scheduled_at is null
      and cancellation_deadline_at is null and deletion_started_at is null
      and completed_at is null and cancelled_at is null
      and worker_lease_until is null)
    or (status = 'confirmed_pending_review'
      and confirmed_at is not null and scheduled_at is null
      and cancellation_deadline_at is null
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

update cosign_private.account_deletion_storage_manifest manifest
  set cleanup_state = 'pending_retention_approval'
  where manifest.cleanup_state = 'approved_for_cleanup'
    and exists (
      select 1 from cosign_private.account_deletion_requests request
      where request.request_id = manifest.request_id
        and request.status = 'confirmed_pending_review'
    );

-- Confirmation records a reversible request for staff review without inventing
-- a deadline. The pending duration gate prevents the scheduler from advancing it.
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
  v_now timestamptz := pg_catalog.now();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_confirmation is distinct from 'DELETE MY COSIGN ACCOUNT' then
    raise exception 'invalid_deletion_confirmation' using errcode = '22023';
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
    if not cosign_private.current_user_recently_reauthenticated() then
      raise exception 'account_deletion_reauthentication_required' using errcode = '42501';
    end if;

    v_preflight := cosign_private.account_deletion_preflight_for(v_actor);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
    end if;

    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = v_now,
          cancellation_deadline_at = null,
          confirmation_version = '2026-11-09.v1'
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
        'cancellation_deadline_at', null,
        'cancellation_duration_policy', 'pending_owner_decision'
      )
    );
  end if;

  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;
revoke all on function public.confirm_my_account_deletion(uuid, text)
  from public, anon, authenticated;
grant execute on function public.confirm_my_account_deletion(uuid, text)
  to authenticated;
comment on function public.confirm_my_account_deletion(uuid, text) is
  'Requires fresh authentication for first confirmation. Confirmation queues a reversible staff-review request with no cancellation deadline until the Owner selects a duration; the pending policy gate prevents scheduling.';

-- A request is schedulable only after the Owner selects a cancellation duration,
-- every remaining policy gate is clear, and execution switches are deliberately
-- enabled. This migration keeps the duration gate pending and all switches off.
create or replace function cosign_private.schedule_ready_account_deletions()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_now timestamptz := pg_catalog.now();
  v_count integer := 0;
  v_preflight jsonb;
  v_policy_version text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  select control.policy_version into v_policy_version
    from cosign_private.account_lifecycle_policy_control control
    where control.singleton and control.deletion_execution_enabled
      and control.deletion_worker_ready and control.deletion_erasure_ready;
  if v_policy_version is null
      or v_policy_version = 'pending-founder-and-privacy-review'
      or exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      ) then
    return 0;
  end if;

  for v_request in
    select request.*
      from cosign_private.account_deletion_requests request
      where request.status = 'confirmed_pending_review'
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
          'policy_version', v_policy_version
        )
      );
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;
revoke all on function cosign_private.schedule_ready_account_deletions()
  from public, anon, authenticated;
grant execute on function cosign_private.schedule_ready_account_deletions()
  to service_role;
comment on function cosign_private.schedule_ready_account_deletions() is
  'Schedules only preflight-clear requests after the Owner selects a cancellation period and all remaining policy gates and execution switches are satisfied. It never deletes data.';

-- A pending-review request remains cancellable while operators review it. Once
-- a separately approved period and all gates permit scheduling, cancellation
-- follows the configured deadline; processing is not reversible from this route.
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
      and v_request.cancellation_deadline_at <= pg_catalog.now() then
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
revoke all on function public.cancel_my_account_deletion(uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_my_account_deletion(uuid)
  to authenticated;
comment on function public.cancel_my_account_deletion(uuid) is
  'Lets an owner cancel a request while it is pending review or scheduled before its configured deadline. It cannot cancel processing or completed erasure.';

commit;

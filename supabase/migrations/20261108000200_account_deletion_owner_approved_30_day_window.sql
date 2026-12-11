-- The Owner approved a 30-calendar-day cancellation window on 2026-11-08.
-- This selects the duration only: legal/operations gates and every destructive
-- execution switch stay closed until acceptance and a separate release call.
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

do $$
declare
  v_updated integer;
begin
  update cosign_private.account_lifecycle_policy_gates
    set label = 'Owner-approved 30-calendar-day account-deletion cancellation period',
        disposition = 'approved',
        reviewer_reference = 'Owner approved 30 calendar days in conversation 2026-11-08; duration only',
        approved_by_user_id = null,
        approved_at = pg_catalog.clock_timestamp(),
        updated_at = pg_catalog.clock_timestamp()
    where gate_key = 'deletion_cancellation_duration';
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then
    raise exception 'account_deletion_duration_gate_missing';
  end if;
end;
$$;

update cosign_private.account_lifecycle_policy_control
  set policy_version = '2026-11-08.owner-approved-30-day-cancellation.v1',
      deletion_execution_enabled = false,
      deletion_worker_ready = false,
      deletion_erasure_ready = false,
      updated_at = pg_catalog.clock_timestamp()
  where singleton;

alter table cosign_private.account_deletion_requests
  drop constraint account_deletion_request_state_timestamps;

-- Existing requests that were held without a deadline receive a fresh full
-- 30-day window from this approval. No previously paused request becomes due
-- immediately when policy is recorded.
with approval as (
  select control.updated_at as approved_at
    from cosign_private.account_lifecycle_policy_control control
    where control.singleton
), reopened as (
  update cosign_private.account_deletion_requests request
    set cancellation_deadline_at = approval.approved_at + interval '30 days'
    from approval
    where request.status = 'confirmed_pending_review'
      and request.cancellation_deadline_at is null
    returning request.request_id, request.cancellation_deadline_at
)
insert into public.audit_events (
  actor_user_id, action, subject_type, subject_id, request_id, details
)
select null, 'account_deletion_duration_approved',
  'account_deletion_request', reopened.request_id, reopened.request_id,
  pg_catalog.jsonb_build_object(
    'status', 'confirmed_pending_review',
    'cancellation_deadline_at', reopened.cancellation_deadline_at,
    'cancellation_duration_days', 30,
    'policy_version', '2026-11-08.owner-approved-30-day-cancellation.v1',
    'reason', 'full_window_started_when_owner_approved_duration'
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
      and cancellation_deadline_at is not null
      and cancellation_deadline_at >= confirmed_at
      and deletion_started_at is null and completed_at is null
      and cancelled_at is null and worker_lease_until is null)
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
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_deadline timestamptz;
  v_policy_version constant text := '2026-11-08.owner-approved-30-day-cancellation.v1';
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
    if not exists (
      select 1 from cosign_private.account_lifecycle_policy_gates gate
      where gate.gate_key = 'deletion_cancellation_duration'
        and gate.disposition = 'approved'
        and gate.reviewer_reference is not null
        and gate.approved_at is not null
    ) then
      raise exception 'account_deletion_duration_policy_unavailable' using errcode = '55000';
    end if;

    v_preflight := cosign_private.account_deletion_preflight_for(v_actor);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
    end if;

    v_deadline := v_now + interval '30 days';
    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = v_now,
          cancellation_deadline_at = v_deadline,
          confirmation_version = '2026-11-08.v1'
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
          where media.storage_path = object.bucket_id || '/' || object.name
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
        'cancellation_duration_days', 30,
        'policy_version', v_policy_version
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
  'Requires recent authentication and a clear preflight; confirmation starts the owner-approved 30-calendar-day cancellation window. Requests remain reversible in staff review, and separate gates keep all erasure off.';

commit;

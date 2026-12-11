-- Add the approved 30-day cancellation window to the account-deletion request
-- lifecycle. Scheduling remains impossible until every privacy/operations gate
-- is approved and the default-off execution switch is deliberately enabled.

alter table cosign_private.account_deletion_requests
  drop constraint account_deletion_requests_status_check,
  drop constraint account_deletion_request_state_timestamps;

alter table cosign_private.account_deletion_requests
  add column scheduled_at timestamptz,
  add column cancellation_deadline_at timestamptz,
  add column deletion_started_at timestamptz,
  add column completed_at timestamptz,
  add column attempt_count integer not null default 0 check (attempt_count >= 0),
  add column worker_lease_until timestamptz,
  add column last_error_code text;

alter table cosign_private.account_lifecycle_policy_control
  add column deletion_worker_ready boolean not null default false;

-- Existing confirmed requests have not had a scheduled deletion worker. Give
-- them a fresh cancellation period from rollout instead of retroactively
-- closing the window based on their original confirmation timestamp.
update cosign_private.account_deletion_requests request
  set cancellation_deadline_at = greatest(
    request.confirmed_at + interval '30 days',
    pg_catalog.now() + interval '30 days'
  )
  where request.status = 'confirmed_pending_review'
    and request.confirmed_at is not null;

alter table cosign_private.account_deletion_requests
  add constraint account_deletion_requests_status_check
    check (status in (
      'requested', 'confirmed_pending_review', 'scheduled', 'processing',
      'completed', 'cancelled'
    )),
  add constraint account_deletion_request_state_timestamps check (
    (status = 'requested'
      and confirmed_at is null and scheduled_at is null
      and cancellation_deadline_at is null and deletion_started_at is null
      and completed_at is null and cancelled_at is null
      and worker_lease_until is null)
    or (status = 'confirmed_pending_review'
      and confirmed_at is not null and scheduled_at is null
      and cancellation_deadline_at >= confirmed_at + interval '30 days'
      and deletion_started_at is null
      and completed_at is null and cancelled_at is null
      and worker_lease_until is null)
    or (status = 'scheduled'
      and confirmed_at is not null and scheduled_at is not null
      and scheduled_at >= confirmed_at
      and cancellation_deadline_at >= confirmed_at + interval '30 days'
      and deletion_started_at is null and completed_at is null
      and cancelled_at is null and worker_lease_until is null)
    or (status = 'processing'
      and confirmed_at is not null and scheduled_at is not null
      and scheduled_at >= confirmed_at
      and cancellation_deadline_at >= confirmed_at + interval '30 days'
      and deletion_started_at is not null and completed_at is null
      and deletion_started_at >= cancellation_deadline_at
      and cancelled_at is null and worker_lease_until is not null)
    or (status = 'completed'
      and confirmed_at is not null and scheduled_at is not null
      and scheduled_at >= confirmed_at
      and cancellation_deadline_at >= confirmed_at + interval '30 days'
      and deletion_started_at is not null and completed_at is not null
      and deletion_started_at >= cancellation_deadline_at
      and cancelled_at is null and worker_lease_until is null)
    or (status = 'cancelled'
      and cancelled_at is not null and completed_at is null
      and worker_lease_until is null)
  );

drop index cosign_private.account_deletion_one_active_request_idx;
create unique index account_deletion_one_active_request_idx
  on cosign_private.account_deletion_requests (owner_user_id)
  where status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing');
create index account_deletion_due_schedule_idx
  on cosign_private.account_deletion_requests (cancellation_deadline_at, request_id)
  where status = 'scheduled';

create or replace function cosign_private.account_deletion_policy_status()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'deletion_execution_enabled', control.deletion_execution_enabled,
    'review_required', not (
      control.deletion_execution_enabled
      and control.deletion_worker_ready
      and control.policy_version <> 'pending-founder-and-privacy-review'
      and not exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      )
    ),
    'policy_approved', control.deletion_execution_enabled
      and control.deletion_worker_ready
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
        'scheduled_at', v_request.scheduled_at,
        'cancellation_deadline_at', v_request.cancellation_deadline_at,
        'deletion_started_at', v_request.deletion_started_at,
        'completed_at', v_request.completed_at,
        'cancelled_at', v_request.cancelled_at
      ) end,
    'preflight', cosign_private.account_deletion_preflight_for(p_owner_user_id)
  );
end;
$$;
revoke all on function cosign_private.account_deletion_status_for(uuid, uuid)
  from public, anon, authenticated, service_role;

create or replace function public.request_my_account_deletion(p_request_id uuid)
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
      and request.status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing')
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
          confirmed_at = v_now,
          cancellation_deadline_at = v_now + interval '30 days',
          confirmation_version = '2026-10-29.v3'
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
        'cancellation_deadline_at', v_now + interval '30 days'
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

-- The trusted scheduler can move only user-confirmed requests into the
-- cancellation period. This does not claim work or erase anything.
create function cosign_private.schedule_ready_account_deletions()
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
      and control.deletion_worker_ready;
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
        and request.cancellation_deadline_at <= v_now
        and request.cancellation_deadline_at >= request.confirmed_at + interval '30 days';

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

-- PostgREST exposes only public/graphql_public in this project. Keep the
-- scheduler implementation private and publish a service-role-only wrapper
-- so the Staging Edge Function can invoke it through the configured API.
create function public.schedule_ready_account_deletions()
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  return cosign_private.schedule_ready_account_deletions();
end;
$$;
revoke all on function public.schedule_ready_account_deletions()
  from public, anon, authenticated;
grant execute on function public.schedule_ready_account_deletions()
  to service_role;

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
  if v_request.status in ('confirmed_pending_review', 'scheduled')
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
grant execute on function public.cancel_my_account_deletion(uuid) to authenticated;

comment on function cosign_private.schedule_ready_account_deletions() is
  'Schedules only user-confirmed, preflight-clear account deletions after all approved retention gates and the default-off execution switch are active; preserves the 30-day window that starts at user confirmation and deletes no data.';
comment on function public.schedule_ready_account_deletions() is
  'Service-role-only PostgREST entry point for the private account deletion scheduler. It can schedule approved requests but never deletes data.';

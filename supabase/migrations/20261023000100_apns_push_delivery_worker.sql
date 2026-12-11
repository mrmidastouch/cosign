-- Server-only APNs delivery progress. Device tokens remain in the existing
-- private registration table; this table stores only a token fingerprint so
-- retries can resume per installation without repeating successful sends.
-- Push content is read only by a claimed worker and remains generic.
-- Test: apns_push_delivery.sql.

begin;

create table cosign_private.notification_push_target_deliveries (
  job_id uuid not null references cosign_private.notification_delivery_outbox(job_id)
    on delete cascade,
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  device_id uuid not null,
  environment text not null check (environment in ('development', 'production')),
  bundle_id text not null check (
    pg_catalog.char_length(bundle_id) between 1 and 255
    and bundle_id ~ '^[A-Za-z0-9][A-Za-z0-9.-]*$'
  ),
  device_token_hash text not null check (device_token_hash ~ '^[0-9a-f]{32}$'),
  state text not null default 'pending' check (
    state in ('pending', 'delivered', 'invalidated', 'failed')
  ),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  last_error_code text check (last_error_code is null or last_error_code in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'unknown', 'device_unregistered'
  )),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint notification_push_target_deliveries_pkey primary key
    (job_id, device_id, environment, bundle_id, device_token_hash)
);
create index notification_push_targets_pending_idx
  on cosign_private.notification_push_target_deliveries (job_id, state);
alter table cosign_private.notification_push_target_deliveries enable row level security;
revoke all on cosign_private.notification_push_target_deliveries
  from public, anon, authenticated;

create or replace function public.claim_notification_push_jobs(
  p_limit integer default 10, p_claim_token uuid default null
)
returns table (
  job_id uuid,
  notification_id uuid,
  recipient_user_id uuid,
  recipient_role text,
  category text,
  device_targets jsonb
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_candidate record;
  v_pending integer;
  v_delivered integer;
  v_failure_code text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 20 or p_claim_token is null then
    raise exception 'invalid_notification_batch' using errcode = '22023';
  end if;

  update cosign_private.notification_delivery_outbox job
    set state = 'suppressed', claim_token = null, lease_expires_at = null,
        last_error_code = case
          when not cosign_private.can_read_in_app_notification(
            notification.id, job.recipient_user_id
          ) then 'access_revoked'
          when not coalesce(preference.push_enabled, false)
              or coalesce((preference.category_preferences ->> job.category)::boolean, false) is not true
            then 'preference_disabled'
          else 'device_unregistered'
        end,
        updated_at = v_now
    from public.in_app_notifications notification
    left join public.notification_preferences preference
      on preference.user_id = notification.recipient_user_id
      and preference.role = notification.recipient_role
    where job.notification_id = notification.id
      and job.channel = 'push'
      and (job.state = 'queued' or (job.state = 'sending' and job.lease_expires_at <= v_now))
      and (not cosign_private.can_read_in_app_notification(
          notification.id, job.recipient_user_id
        )
        or not coalesce(preference.push_enabled, false)
        or coalesce((preference.category_preferences ->> job.category)::boolean, false) is not true
        or not exists (
          select 1 from cosign_private.apns_device_registrations registration
          where registration.user_id = job.recipient_user_id
        ));
  update public.in_app_notifications notification
    set push_state = 'not_configured'
    from cosign_private.notification_delivery_outbox job
    where job.notification_id = notification.id and job.channel = 'push'
      and job.state = 'suppressed' and notification.push_state = 'pending';

  update cosign_private.notification_delivery_outbox job
    set state = 'failed', claim_token = null, lease_expires_at = null,
        last_error_code = 'attempt_limit', updated_at = v_now
    where job.channel = 'push' and job.attempt_count >= 8
      and (job.state = 'queued' or (job.state = 'sending' and job.lease_expires_at <= v_now));
  update public.in_app_notifications notification
    set push_state = 'failed'
    from cosign_private.notification_delivery_outbox job
    where job.notification_id = notification.id and job.channel = 'push'
      and job.state = 'failed' and job.last_error_code = 'attempt_limit'
      and notification.push_state = 'pending';

  for v_candidate in
    select job.job_id, job.notification_id, job.recipient_user_id,
      job.recipient_role, job.category
    from cosign_private.notification_delivery_outbox job
    join public.in_app_notifications notification on notification.id = job.notification_id
    join public.notification_preferences preference
      on preference.user_id = job.recipient_user_id and preference.role = job.recipient_role
    where job.channel = 'push' and job.attempt_count < 8
      and (job.state = 'queued' and job.available_at <= v_now
        or job.state = 'sending' and job.lease_expires_at <= v_now)
      and preference.push_enabled
      and coalesce((preference.category_preferences ->> job.category)::boolean, false) is true
      and cosign_private.can_read_in_app_notification(notification.id, job.recipient_user_id)
      and exists (
        select 1 from cosign_private.apns_device_registrations registration
        where registration.user_id = job.recipient_user_id
      )
    order by job.available_at, job.created_at, job.job_id
    for update of job skip locked
    limit p_limit
  loop
    update cosign_private.notification_delivery_outbox job
      set state = 'sending', attempt_count = job.attempt_count + 1,
          claim_token = p_claim_token,
          lease_expires_at = v_now + interval '5 minutes', updated_at = v_now
      where job.job_id = v_candidate.job_id;

    insert into cosign_private.notification_push_target_deliveries (
      job_id, recipient_user_id, device_id, environment, bundle_id, device_token_hash
    )
    select v_candidate.job_id, registration.user_id, registration.device_id,
      registration.environment, registration.bundle_id,
      pg_catalog.md5(registration.device_token)
    from cosign_private.apns_device_registrations registration
    where registration.user_id = v_candidate.recipient_user_id
    on conflict on constraint notification_push_target_deliveries_pkey do nothing;

    -- A revoked or rotated token no longer represents this target. A rotated
    -- token is inserted above as a new fingerprint and gets its own send.
    update cosign_private.notification_push_target_deliveries target
      set state = 'invalidated', last_error_code = 'device_unregistered',
          updated_at = v_now
      where target.job_id = v_candidate.job_id and target.state = 'pending'
        and not exists (
          select 1 from cosign_private.apns_device_registrations registration
          where registration.user_id = target.recipient_user_id
            and registration.device_id = target.device_id
            and registration.environment = target.environment
            and registration.bundle_id = target.bundle_id
            and pg_catalog.md5(registration.device_token) = target.device_token_hash
        );

    select pg_catalog.count(*) filter (where target.state = 'pending')::integer,
      pg_catalog.count(*) filter (where target.state = 'delivered')::integer
      into v_pending, v_delivered
      from cosign_private.notification_push_target_deliveries target
      where target.job_id = v_candidate.job_id;

    if v_pending > 0 then
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'device_id', target.device_id,
          'device_token', registration.device_token,
          'environment', registration.environment,
          'bundle_id', registration.bundle_id
        ) order by target.device_id), '[]'::jsonb)
        into device_targets
        from cosign_private.notification_push_target_deliveries target
        join cosign_private.apns_device_registrations registration
          on registration.user_id = target.recipient_user_id
          and registration.device_id = target.device_id
          and registration.environment = target.environment
          and registration.bundle_id = target.bundle_id
          and pg_catalog.md5(registration.device_token) = target.device_token_hash
        where target.job_id = v_candidate.job_id and target.state = 'pending';

      if pg_catalog.jsonb_array_length(device_targets) > 0 then
        job_id := v_candidate.job_id;
        notification_id := v_candidate.notification_id;
        recipient_user_id := v_candidate.recipient_user_id;
        recipient_role := v_candidate.recipient_role;
        category := v_candidate.category;
        return next;
      else
        update cosign_private.notification_delivery_outbox job
          set state = 'suppressed', claim_token = null, lease_expires_at = null,
              last_error_code = 'device_unregistered', updated_at = v_now
          where job.job_id = v_candidate.job_id;
        update public.in_app_notifications notification
          set push_state = 'not_configured'
          where notification.id = v_candidate.notification_id;
      end if;
    elsif v_delivered > 0 then
      update cosign_private.notification_delivery_outbox job
        set state = 'delivered', claim_token = null, lease_expires_at = null,
            delivered_at = v_now, last_error_code = null, updated_at = v_now
        where job.job_id = v_candidate.job_id;
      update public.in_app_notifications notification
        set push_state = 'delivered'
        where notification.id = v_candidate.notification_id;
    else
      select coalesce(pg_catalog.max(target.last_error_code), 'device_unregistered')
        into v_failure_code
        from cosign_private.notification_push_target_deliveries target
        where target.job_id = v_candidate.job_id;
      update cosign_private.notification_delivery_outbox job
        set state = 'failed', claim_token = null, lease_expires_at = null,
            last_error_code = v_failure_code, updated_at = v_now
        where job.job_id = v_candidate.job_id;
      update public.in_app_notifications notification
        set push_state = 'failed'
        where notification.id = v_candidate.notification_id;
    end if;
  end loop;
end;
$$;
revoke all on function public.claim_notification_push_jobs(integer, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_notification_push_jobs(integer, uuid)
  to service_role;

create function public.get_claimed_notification_push_content(
  p_job_id uuid, p_claim_token uuid
)
returns table (
  notification_id uuid,
  event_type text,
  target_path text,
  campaign_id uuid,
  deal_id uuid,
  delivery_status text
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_job_id is null or p_claim_token is null then
    raise exception 'invalid_notification_claim' using errcode = '22023';
  end if;
  return query
    select notification.id, notification.event_type, notification.target_path,
      notification.campaign_id, notification.deal_id,
      case
        when not cosign_private.can_read_in_app_notification(
          notification.id, job.recipient_user_id
        ) then 'access_revoked'
        when not coalesce(preference.push_enabled, false)
            or coalesce((preference.category_preferences ->> job.category)::boolean, false) is not true
          then 'preference_disabled'
        else 'ready'
      end
    from cosign_private.notification_delivery_outbox job
    join public.in_app_notifications notification on notification.id = job.notification_id
    left join public.notification_preferences preference
      on preference.user_id = job.recipient_user_id and preference.role = job.recipient_role
    where job.job_id = p_job_id and job.channel = 'push'
      and job.state = 'sending' and job.claim_token = p_claim_token;
  if not found then raise exception 'notification_claim_lost' using errcode = '40001'; end if;
end;
$$;
revoke all on function public.get_claimed_notification_push_content(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_claimed_notification_push_content(uuid, uuid)
  to service_role;

create function public.record_notification_push_target_result(
  p_job_id uuid,
  p_claim_token uuid,
  p_device_id uuid,
  p_device_token text,
  p_environment text,
  p_bundle_id text,
  p_outcome text,
  p_error_code text default null
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_job cosign_private.notification_delivery_outbox%rowtype;
  v_target cosign_private.notification_push_target_deliveries%rowtype;
  v_state text;
  v_token text := pg_catalog.lower(pg_catalog.btrim(p_device_token));
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_job_id is null or p_claim_token is null or p_device_id is null
      or p_device_token is null or p_environment is null
      or p_environment not in ('development', 'production')
      or p_bundle_id is null or p_outcome is null
      or p_outcome not in ('delivered', 'retry', 'invalidated', 'failed')
      or pg_catalog.char_length(v_token) not between 64 and 512
      or pg_catalog.char_length(v_token) % 2 <> 0 or v_token !~ '^[0-9a-f]+$' then
    raise exception 'invalid_notification_target_result' using errcode = '22023';
  end if;
  if p_error_code is not null and p_error_code not in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'unknown', 'device_unregistered'
  ) then
    raise exception 'invalid_notification_error_code' using errcode = '22023';
  end if;

  select * into v_job from cosign_private.notification_delivery_outbox job
    where job.job_id = p_job_id and job.channel = 'push' for update;
  if not found then raise exception 'notification_job_missing' using errcode = 'P0002'; end if;
  if v_job.state <> 'sending' or v_job.claim_token <> p_claim_token then
    raise exception 'notification_claim_lost' using errcode = '40001';
  end if;
  select * into v_target
    from cosign_private.notification_push_target_deliveries target
    where target.job_id = p_job_id
      and target.recipient_user_id = v_job.recipient_user_id
      and target.device_id = p_device_id
      and target.environment = p_environment
      and target.bundle_id = p_bundle_id
      and target.device_token_hash = pg_catalog.md5(v_token)
    for update;
  if not found then raise exception 'notification_target_missing' using errcode = 'P0002'; end if;
  if v_target.state <> 'pending' then return v_target.state; end if;

  v_state := case p_outcome
    when 'delivered' then 'delivered'
    when 'invalidated' then 'invalidated'
    when 'failed' then 'failed'
    else 'pending'
  end;
  update cosign_private.notification_push_target_deliveries target
    set state = v_state,
        attempt_count = target.attempt_count + 1,
        last_error_code = case
          when p_outcome = 'delivered' then null
          when p_outcome = 'invalidated' then 'device_unregistered'
          else coalesce(p_error_code, 'unknown')
        end,
        updated_at = pg_catalog.clock_timestamp()
    where target.job_id = p_job_id
      and target.device_id = p_device_id
      and target.environment = p_environment
      and target.bundle_id = p_bundle_id
      and target.device_token_hash = pg_catalog.md5(v_token);

  if p_outcome = 'invalidated' then
    delete from cosign_private.apns_device_registrations registration
      where registration.user_id = v_job.recipient_user_id
        and registration.device_id = p_device_id
        and registration.environment = p_environment
        and registration.bundle_id = p_bundle_id
        and registration.device_token = v_token;
  end if;
  return v_state;
end;
$$;
revoke all on function public.record_notification_push_target_result(
  uuid, uuid, uuid, text, text, text, text, text
) from public, anon, authenticated;
grant execute on function public.record_notification_push_target_result(
  uuid, uuid, uuid, text, text, text, text, text
) to service_role;

create or replace function public.finish_notification_push_job(
  p_job_id uuid, p_claim_token uuid, p_outcome text, p_error_code text default null
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_job cosign_private.notification_delivery_outbox%rowtype;
  v_state text;
  v_pending integer;
  v_delivered integer;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_job_id is null or p_claim_token is null or p_outcome is null
      or p_outcome not in ('delivered', 'retry', 'failed', 'suppressed') then
    raise exception 'invalid_notification_result' using errcode = '22023';
  end if;
  if p_error_code is not null and p_error_code not in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'unknown', 'device_unregistered', 'preference_disabled', 'access_revoked'
  ) then
    raise exception 'invalid_notification_error_code' using errcode = '22023';
  end if;

  select * into v_job from cosign_private.notification_delivery_outbox job
    where job.job_id = p_job_id and job.channel = 'push' for update;
  if not found then raise exception 'notification_job_missing' using errcode = 'P0002'; end if;
  if v_job.state = 'delivered' and p_outcome = 'delivered' then return 'delivered'; end if;
  if v_job.state = 'suppressed' and p_outcome = 'suppressed' then return 'suppressed'; end if;
  if v_job.state <> 'sending' or v_job.claim_token <> p_claim_token then
    raise exception 'notification_claim_lost' using errcode = '40001';
  end if;

  select pg_catalog.count(*) filter (where target.state = 'pending')::integer,
    pg_catalog.count(*) filter (where target.state = 'delivered')::integer
    into v_pending, v_delivered
    from cosign_private.notification_push_target_deliveries target
    where target.job_id = p_job_id;

  if p_outcome = 'delivered' and (v_pending > 0 or v_delivered = 0) then
    raise exception 'notification_targets_incomplete' using errcode = '40001';
  elsif p_outcome = 'retry' and v_pending = 0 then
    raise exception 'notification_targets_not_retryable' using errcode = '40001';
  elsif p_outcome = 'failed' and (v_pending > 0 or v_delivered > 0) then
    raise exception 'notification_targets_incomplete' using errcode = '40001';
  elsif p_outcome = 'suppressed' and (
    p_error_code is null or p_error_code not in (
      'preference_disabled', 'access_revoked', 'device_unregistered'
    )
  ) then
    raise exception 'invalid_notification_suppression' using errcode = '22023';
  end if;

  if p_outcome = 'delivered' then
    v_state := 'delivered';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          delivered_at = pg_catalog.clock_timestamp(), last_error_code = null,
          updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
    update public.in_app_notifications notification set push_state = 'delivered'
      where notification.id = v_job.notification_id;
  elsif p_outcome = 'retry' and v_job.attempt_count < 8 then
    v_state := 'queued';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          available_at = pg_catalog.clock_timestamp()
            + least(128, power(2, greatest(0, v_job.attempt_count - 1))::integer) * interval '1 minute',
          last_error_code = coalesce(p_error_code, 'unknown'),
          updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
  elsif p_outcome = 'suppressed' then
    v_state := 'suppressed';
    update cosign_private.notification_push_target_deliveries target
      set state = 'failed', last_error_code = p_error_code,
          updated_at = pg_catalog.clock_timestamp()
      where target.job_id = p_job_id and target.state = 'pending';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          last_error_code = p_error_code, updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
    update public.in_app_notifications notification set push_state = 'not_configured'
      where notification.id = v_job.notification_id;
  else
    v_state := 'failed';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          last_error_code = coalesce(p_error_code, 'unknown'),
          updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
    update public.in_app_notifications notification set push_state = 'failed'
      where notification.id = v_job.notification_id;
  end if;
  return v_state;
end;
$$;
revoke all on function public.finish_notification_push_job(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.finish_notification_push_job(uuid, uuid, text, text)
  to service_role;

comment on table cosign_private.notification_push_target_deliveries is
  'Private per-device APNs delivery ledger. Stores a token fingerprint, never a duplicate token; successful targets are excluded from retry sends.';
comment on function public.get_claimed_notification_push_content(uuid, uuid) is
  'Service-only read of generic push event and its exact internal route, bound to a live claim and current recipient access/preferences.';
comment on function public.record_notification_push_target_result(uuid, uuid, uuid, text, text, text, text, text) is
  'Service-only, claim-bound per-device APNs result. Invalid tokens are removed only when the exact current owner/device/token tuple still matches.';

commit;

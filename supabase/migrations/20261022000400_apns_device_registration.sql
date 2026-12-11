-- Owner-scoped APNs installation registration with role/category consent gates.
-- Registration stores APNs tokens in the private schema; clients only use RPCs.
-- Token payloads contain no notification content or private destination.
-- Backfill: none. Existing push preferences remain opted out unless explicitly enabled.
-- RLS: private token table has no client grants; owner mutations are RPC-scoped.
-- Repair: forward-only; preserve active registrations and consent state.
-- Test: apns_device_registration.sql.

begin;

create table cosign_private.apns_device_registrations (
  user_id uuid not null references auth.users (id) on delete cascade,
  device_id uuid not null,
  environment text not null check (environment in ('development', 'production')),
  bundle_id text not null check (
    pg_catalog.char_length(bundle_id) between 1 and 255
    and bundle_id ~ '^[A-Za-z0-9][A-Za-z0-9.-]*$'
  ),
  device_token text not null check (
    pg_catalog.char_length(device_token) between 64 and 512
    and pg_catalog.char_length(device_token) % 2 = 0
    and device_token ~ '^[0-9a-f]+$'
  ),
  registered_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (user_id, device_id),
  unique (environment, bundle_id, device_token)
);
create index apns_device_registrations_owner_idx
  on cosign_private.apns_device_registrations (user_id, updated_at desc);
alter table cosign_private.apns_device_registrations enable row level security;
revoke all on cosign_private.apns_device_registrations
  from public, anon, authenticated;

alter table cosign_private.notification_delivery_outbox
  drop constraint notification_delivery_outbox_last_error_code_check;
alter table cosign_private.notification_delivery_outbox
  add constraint notification_delivery_outbox_last_error_code_check
  check (last_error_code is null or last_error_code in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'invalid_address', 'unknown', 'preference_disabled',
    'access_revoked', 'email_unconfirmed', 'attempt_limit', 'device_unregistered'
  ));

create function cosign_private.user_has_push_notification_consent(p_user_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_user_id is not null and exists (
    select 1
    from public.notification_preferences preference
    where preference.user_id = p_user_id
      and preference.push_enabled
      and exists (
        select 1 from pg_catalog.jsonb_each_text(preference.category_preferences) category
        where category.value = 'true'
      )
      and (
        (preference.role = 'creator' and exists (
          select 1 from public.creator_accounts account
          where account.user_id = p_user_id and account.onboarding_state = 'complete'
        ))
        or (preference.role = 'brand' and exists (
          select 1 from public.brand_memberships membership
          where membership.user_id = p_user_id and membership.revoked_at is null
        ))
      )
  )
$$;
revoke all on function cosign_private.user_has_push_notification_consent(uuid)
  from public, anon, authenticated;

create function public.has_my_push_notification_consent()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  return cosign_private.user_has_push_notification_consent(v_actor);
end;
$$;
revoke all on function public.has_my_push_notification_consent()
  from public, anon, authenticated;
grant execute on function public.has_my_push_notification_consent()
  to authenticated;

create function public.register_my_apns_device(
  p_device_id uuid,
  p_device_token text,
  p_environment text,
  p_bundle_id text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_token text := pg_catalog.lower(pg_catalog.btrim(p_device_token));
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_device_id is null or p_device_token is null or p_environment is null
      or p_environment not in ('development', 'production')
      or p_bundle_id is null
      or pg_catalog.char_length(pg_catalog.btrim(p_bundle_id)) not between 1 and 255
      or pg_catalog.btrim(p_bundle_id) !~ '^[A-Za-z0-9][A-Za-z0-9.-]*$'
      or pg_catalog.char_length(v_token) not between 64 and 512
      or pg_catalog.char_length(v_token) % 2 <> 0
      or v_token !~ '^[0-9a-f]+$' then
    raise exception 'invalid_apns_device_registration' using errcode = '22023';
  end if;
  if not cosign_private.user_has_push_notification_consent(v_actor) then
    raise exception 'push_consent_required' using errcode = '42501';
  end if;

  -- An APNs token identifies this app installation. Re-registration safely
  -- transfers it after account switching and replaces a rotated token.
  delete from cosign_private.apns_device_registrations registration
    where registration.environment = p_environment
      and registration.bundle_id = pg_catalog.btrim(p_bundle_id)
      and registration.device_token = v_token
      and (registration.user_id <> v_actor or registration.device_id <> p_device_id);

  insert into cosign_private.apns_device_registrations (
    user_id, device_id, environment, bundle_id, device_token
  ) values (
    v_actor, p_device_id, p_environment, pg_catalog.btrim(p_bundle_id), v_token
  )
  on conflict (user_id, device_id) do update
    set environment = excluded.environment,
        bundle_id = excluded.bundle_id,
        device_token = excluded.device_token,
        updated_at = pg_catalog.clock_timestamp();
  return true;
end;
$$;
revoke all on function public.register_my_apns_device(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.register_my_apns_device(uuid, text, text, text)
  to authenticated;

create function public.revoke_my_apns_device(p_device_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deleted integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_device_id is null then
    raise exception 'invalid_apns_device_registration' using errcode = '22023';
  end if;
  delete from cosign_private.apns_device_registrations registration
    where registration.user_id = v_actor and registration.device_id = p_device_id;
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;
revoke all on function public.revoke_my_apns_device(uuid)
  from public, anon, authenticated;
grant execute on function public.revoke_my_apns_device(uuid)
  to authenticated;

create function cosign_private.queue_notification_push()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_category text := cosign_private.notification_category(new.event_type, new.recipient_role);
  v_push_enabled boolean := false;
  v_categories jsonb;
begin
  if v_category is null
      or not cosign_private.can_read_in_app_notification(new.id, new.recipient_user_id) then
    return new;
  end if;
  select preference.push_enabled, preference.category_preferences
    into v_push_enabled, v_categories
    from public.notification_preferences preference
    where preference.user_id = new.recipient_user_id
      and preference.role = new.recipient_role;
  if not found or not v_push_enabled
      or coalesce((v_categories ->> v_category)::boolean, false) is not true
      or not exists (
        select 1 from cosign_private.apns_device_registrations registration
        where registration.user_id = new.recipient_user_id
      ) then
    return new;
  end if;

  insert into cosign_private.notification_delivery_outbox (
    notification_id, recipient_user_id, recipient_role, channel, category
  ) values (
    new.id, new.recipient_user_id, new.recipient_role, 'push', v_category
  ) on conflict (notification_id, channel) do nothing;
  update public.in_app_notifications notification
    set push_state = 'pending'
    where notification.id = new.id;
  return new;
end;
$$;
revoke all on function cosign_private.queue_notification_push()
  from public, anon, authenticated;
create trigger in_app_notification_queue_push
  after insert on public.in_app_notifications
  for each row execute function cosign_private.queue_notification_push();

create function public.claim_notification_push_jobs(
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
declare v_now timestamptz := pg_catalog.clock_timestamp();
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

  return query
    with candidates as (
      select job.job_id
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
    ), claimed as (
      update cosign_private.notification_delivery_outbox job
        set state = 'sending', attempt_count = job.attempt_count + 1,
            claim_token = p_claim_token,
            lease_expires_at = v_now + interval '5 minutes', updated_at = v_now
        from candidates
        where job.job_id = candidates.job_id
        returning job.job_id, job.notification_id, job.recipient_user_id,
          job.recipient_role, job.category
    )
    select claimed.job_id, claimed.notification_id, claimed.recipient_user_id,
      claimed.recipient_role, claimed.category,
      coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'device_token', registration.device_token,
          'environment', registration.environment,
          'bundle_id', registration.bundle_id
        ) order by registration.device_id)
        from cosign_private.apns_device_registrations registration
        where registration.user_id = claimed.recipient_user_id
      ), '[]'::jsonb)
    from claimed;
end;
$$;
revoke all on function public.claim_notification_push_jobs(integer, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_notification_push_jobs(integer, uuid)
  to service_role;

create function public.finish_notification_push_job(
  p_job_id uuid, p_claim_token uuid, p_outcome text, p_error_code text default null
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_job cosign_private.notification_delivery_outbox%rowtype;
  v_state text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_job_id is null or p_claim_token is null or p_outcome is null
      or p_outcome not in ('delivered', 'retry', 'failed') then
    raise exception 'invalid_notification_result' using errcode = '22023';
  end if;
  if p_error_code is not null and p_error_code not in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'unknown'
  ) then
    raise exception 'invalid_notification_error_code' using errcode = '22023';
  end if;

  select * into v_job from cosign_private.notification_delivery_outbox job
    where job.job_id = p_job_id and job.channel = 'push' for update;
  if not found then raise exception 'notification_job_missing' using errcode = 'P0002'; end if;
  if v_job.state = 'delivered' and p_outcome = 'delivered' then
    return 'delivered';
  end if;
  if v_job.state <> 'sending' or v_job.claim_token <> p_claim_token then
    raise exception 'notification_claim_lost' using errcode = '40001';
  end if;

  if p_outcome = 'delivered' then
    v_state := 'delivered';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          delivered_at = pg_catalog.clock_timestamp(), last_error_code = null,
          updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
    update public.in_app_notifications notification
      set push_state = 'delivered'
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
  else
    v_state := 'failed';
    update cosign_private.notification_delivery_outbox job
      set state = v_state, claim_token = null, lease_expires_at = null,
          last_error_code = coalesce(p_error_code, 'unknown'),
          updated_at = pg_catalog.clock_timestamp()
      where job.job_id = p_job_id;
    update public.in_app_notifications notification
      set push_state = 'failed'
      where notification.id = v_job.notification_id;
  end if;
  return v_state;
end;
$$;
revoke all on function public.finish_notification_push_job(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.finish_notification_push_job(uuid, uuid, text, text)
  to service_role;

create function cosign_private.remove_apns_devices_after_push_opt_out()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_actor uuid;
begin
  v_actor := case when tg_op = 'DELETE' then old.user_id else new.user_id end;
  if not cosign_private.user_has_push_notification_consent(v_actor) then
    delete from cosign_private.apns_device_registrations registration
      where registration.user_id = v_actor;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function cosign_private.remove_apns_devices_after_push_opt_out()
  from public, anon, authenticated;
create trigger notification_preferences_revoke_apns_after_opt_out
  after insert or update of push_enabled, category_preferences or delete
  on public.notification_preferences
  for each row execute function cosign_private.remove_apns_devices_after_push_opt_out();

comment on table cosign_private.apns_device_registrations is
  'Private APNs tokens keyed to an authenticated owner and installation. Registration requires explicit role-scoped push consent; token sends must re-check the recipient role and category preference.';
comment on function public.claim_notification_push_jobs(integer, uuid) is
  'Service-only claim. Returns generic event metadata and APNs targets only; never returns message text, notification target paths, or private campaign/deal URLs.';

commit;

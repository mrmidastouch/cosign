-- Durable, preference-gated email delivery for existing in-app notifications.
-- Email is opt-in (off by default) and uses generic copy with no message body,
-- content, target ID, or private URL. Push remains unconfigured until APNs
-- credentials and device-token registration exist.
-- Test: notification_delivery_outbox.sql.

begin;

alter table public.notification_preferences
  add column email_enabled boolean not null default false;

create table cosign_private.notification_email_preference_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  role text not null check (role in ('creator', 'brand')),
  email_enabled boolean not null,
  expected_version integer not null check (expected_version >= 0),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.notification_email_preference_requests enable row level security;
revoke all on cosign_private.notification_email_preference_requests
  from public, anon, authenticated;

create function public.get_my_notification_email_preference(p_role text)
returns table (email_enabled boolean, version integer, updated_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := cosign_private.require_notification_preference_role(p_role);
begin
  return query
    select coalesce(preference.email_enabled, false),
      coalesce(preference.version, 0), preference.updated_at
    from (select 1) seed
    left join public.notification_preferences preference
      on preference.user_id = v_actor and preference.role = p_role;
end;
$$;
revoke all on function public.get_my_notification_email_preference(text)
  from public, anon, authenticated;
grant execute on function public.get_my_notification_email_preference(text)
  to authenticated;

create function public.save_my_notification_email_preference(
  p_role text, p_email_enabled boolean, p_expected_version integer, p_request_id uuid
)
returns table (email_enabled boolean, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid;
  v_prior cosign_private.notification_email_preference_requests%rowtype;
  v_push boolean;
  v_categories jsonb;
  v_email_enabled boolean;
  v_version integer;
  v_updated_at timestamptz;
  v_changed boolean := false;
begin
  v_actor := cosign_private.require_notification_preference_role(p_role);
  if p_email_enabled is null or p_expected_version is null
      or p_expected_version < 0 or p_request_id is null then
    raise exception 'invalid_notification_email_preference' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':' || p_request_id::text, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':notification-preferences:' || p_role, 0)
  );

  select * into v_prior
    from cosign_private.notification_email_preference_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.role <> p_role
        or v_prior.email_enabled <> p_email_enabled
        or v_prior.expected_version <> p_expected_version then
      raise exception 'notification_email_preference_idempotency_conflict'
        using errcode = '22023';
    end if;
    email_enabled := v_prior.email_enabled;
    version := v_prior.result_version;
    updated_at := v_prior.result_updated_at;
    return next;
    return;
  end if;
  if exists (
    select 1 from cosign_private.notification_preference_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id
  ) then
    raise exception 'notification_preference_request_id_in_use'
      using errcode = '22023';
  end if;

  select preference.push_enabled, preference.category_preferences,
    preference.email_enabled, preference.version, preference.updated_at
    into v_push, v_categories, v_email_enabled, v_version, v_updated_at
    from public.notification_preferences preference
    where preference.user_id = v_actor and preference.role = p_role
    for update;
  if found then
    if v_version <> p_expected_version then
      raise exception 'stale_notification_preferences' using errcode = '40001';
    end if;
    v_changed := v_email_enabled <> p_email_enabled;
    if v_changed then
      update public.notification_preferences preference
        set email_enabled = p_email_enabled,
            version = preference.version + 1,
            updated_at = pg_catalog.clock_timestamp()
        where preference.user_id = v_actor and preference.role = p_role
        returning preference.email_enabled, preference.version, preference.updated_at
          into v_email_enabled, v_version, v_updated_at;
    end if;
  else
    if p_expected_version <> 0 then
      raise exception 'stale_notification_preferences' using errcode = '40001';
    end if;
    v_categories := case p_role
      when 'creator' then pg_catalog.jsonb_build_object(
        'campaigns', true, 'deals', true, 'payments', true,
        'community', true, 'progression', true, 'support', true
      )
      else pg_catalog.jsonb_build_object(
        'campaigns', true, 'deals', true, 'payments', true, 'support', true
      )
    end;
    insert into public.notification_preferences (
      user_id, role, push_enabled, email_enabled, category_preferences, version
    ) values (v_actor, p_role, false, p_email_enabled, v_categories, 1)
    returning notification_preferences.email_enabled,
      notification_preferences.version, notification_preferences.updated_at
      into v_email_enabled, v_version, v_updated_at;
    v_changed := true;
  end if;

  if v_changed then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'notification_preferences.email_updated',
      'notification_preferences', v_actor, p_request_id,
      pg_catalog.jsonb_build_object(
        'role', p_role, 'email_enabled', v_email_enabled, 'version', v_version
      )
    );
  end if;
  insert into cosign_private.notification_email_preference_requests (
    actor_user_id, request_id, role, email_enabled, expected_version,
    result_version, result_updated_at
  ) values (
    v_actor, p_request_id, p_role, p_email_enabled, p_expected_version,
    v_version, v_updated_at
  );
  email_enabled := v_email_enabled;
  version := v_version;
  updated_at := v_updated_at;
  return next;
end;
$$;
revoke all on function public.save_my_notification_email_preference(text, boolean, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.save_my_notification_email_preference(text, boolean, integer, uuid)
  to authenticated;

create function cosign_private.notification_category(p_event_type text, p_role text)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_event_type in (
      'private_message', 'application_accepted', 'deliverable_submitted',
      'revision_requested', 'deliverable_approved', 'completion_submitted'
    ) then 'deals'
    when p_event_type in (
      'campaign_announcement', 'campaign_room_message', 'new_application',
      'application_under_review', 'campaign_outreach_response'
    ) then 'campaigns'
    when p_event_type in ('creator_friend_message', 'circle_invite')
      and p_role = 'creator' then 'community'
    else null
  end
$$;
revoke all on function cosign_private.notification_category(text, text)
  from public, anon, authenticated;

create table cosign_private.notification_delivery_outbox (
  job_id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references public.in_app_notifications (id) on delete cascade,
  recipient_user_id uuid not null references auth.users (id) on delete restrict,
  recipient_role text not null check (recipient_role in ('creator', 'brand')),
  channel text not null check (channel in ('email', 'push')),
  category text not null check (category in (
    'campaigns', 'deals', 'payments', 'community', 'progression', 'support'
  )),
  state text not null default 'queued' check (state in (
    'queued', 'sending', 'delivered', 'failed', 'suppressed'
  )),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  available_at timestamptz not null default now(),
  claim_token uuid,
  lease_expires_at timestamptz,
  delivered_at timestamptz,
  last_error_code text check (last_error_code is null or last_error_code in (
    'provider_rejected', 'provider_unavailable', 'network_error', 'rate_limited',
    'timeout', 'invalid_address', 'unknown', 'preference_disabled',
    'access_revoked', 'email_unconfirmed', 'attempt_limit'
  )),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (notification_id, channel),
  constraint notification_delivery_channel_state check (
    (channel = 'email' and category in ('campaigns', 'deals', 'payments', 'community', 'progression', 'support'))
    or (channel = 'push' and category in ('campaigns', 'deals', 'payments', 'community', 'progression', 'support'))
  )
);
create index notification_delivery_outbox_due_idx
  on cosign_private.notification_delivery_outbox (available_at, created_at)
  where state in ('queued', 'sending');
create index notification_delivery_outbox_owner_idx
  on cosign_private.notification_delivery_outbox (recipient_user_id, channel, state);
alter table cosign_private.notification_delivery_outbox enable row level security;
revoke all on cosign_private.notification_delivery_outbox
  from public, anon, authenticated;

create function cosign_private.queue_notification_email()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_category text := cosign_private.notification_category(new.event_type, new.recipient_role);
  v_email_enabled boolean := false;
  v_categories jsonb;
begin
  if v_category is null then
    return new;
  end if;
  select coalesce(preference.email_enabled, false), preference.category_preferences
    into v_email_enabled, v_categories
    from public.notification_preferences preference
    where preference.user_id = new.recipient_user_id
      and preference.role = new.recipient_role;
  if not found or not v_email_enabled
      or coalesce((v_categories ->> v_category)::boolean, false) is not true then
    return new;
  end if;

  insert into cosign_private.notification_delivery_outbox (
    notification_id, recipient_user_id, recipient_role, channel, category
  ) values (
    new.id, new.recipient_user_id, new.recipient_role, 'email', v_category
  ) on conflict (notification_id, channel) do nothing;
  update public.in_app_notifications notification
    set email_state = 'pending'
    where notification.id = new.id;
  return new;
end;
$$;
revoke all on function cosign_private.queue_notification_email()
  from public, anon, authenticated;
create trigger in_app_notification_queue_email
  after insert on public.in_app_notifications
  for each row execute function cosign_private.queue_notification_email();

create function public.claim_notification_email_jobs(
  p_limit integer default 10, p_claim_token uuid default null
)
returns table (
  job_id uuid, notification_id uuid, recipient_user_id uuid,
  recipient_role text, event_type text, category text, email text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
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
          when account.email_confirmed_at is null then 'email_unconfirmed'
          when not cosign_private.can_read_in_app_notification(notification.id, job.recipient_user_id)
            then 'access_revoked'
          else 'preference_disabled'
        end,
        updated_at = v_now
    from public.in_app_notifications notification
    join auth.users account on account.id = notification.recipient_user_id
    left join public.notification_preferences preference
      on preference.user_id = notification.recipient_user_id
      and preference.role = notification.recipient_role
    where job.notification_id = notification.id
      and job.channel = 'email'
      and (job.state = 'queued' or (job.state = 'sending' and job.lease_expires_at <= v_now))
      and (account.email is null or account.email_confirmed_at is null
        or not coalesce(preference.email_enabled, false)
        or coalesce((preference.category_preferences ->> job.category)::boolean, false) is not true
        or not cosign_private.can_read_in_app_notification(notification.id, job.recipient_user_id));
  update public.in_app_notifications notification
    set email_state = 'not_configured'
    from cosign_private.notification_delivery_outbox job
    where job.notification_id = notification.id and job.channel = 'email'
      and job.state = 'suppressed' and notification.email_state = 'pending';

  update cosign_private.notification_delivery_outbox job
    set state = 'failed', claim_token = null, lease_expires_at = null,
        last_error_code = 'attempt_limit', updated_at = v_now
    where job.channel = 'email' and job.attempt_count >= 8
      and (job.state = 'queued' or (job.state = 'sending' and job.lease_expires_at <= v_now));
  update public.in_app_notifications notification
    set email_state = 'failed'
    from cosign_private.notification_delivery_outbox job
    where job.notification_id = notification.id and job.channel = 'email'
      and job.state = 'failed' and job.last_error_code = 'attempt_limit'
      and notification.email_state = 'pending';

  return query
    with candidates as (
      select job.job_id
      from cosign_private.notification_delivery_outbox job
      join public.in_app_notifications notification on notification.id = job.notification_id
      join auth.users account on account.id = job.recipient_user_id
      join public.notification_preferences preference
        on preference.user_id = job.recipient_user_id and preference.role = job.recipient_role
      where job.channel = 'email' and job.attempt_count < 8
        and (job.state = 'queued' and job.available_at <= v_now
          or job.state = 'sending' and job.lease_expires_at <= v_now)
        and account.email is not null and account.email_confirmed_at is not null
        and preference.email_enabled
        and coalesce((preference.category_preferences ->> job.category)::boolean, false) is true
        and cosign_private.can_read_in_app_notification(notification.id, job.recipient_user_id)
      order by job.available_at, job.created_at, job.job_id
      for update of job skip locked
      limit p_limit
    ), claimed as (
      update cosign_private.notification_delivery_outbox job
        set state = 'sending', attempt_count = job.attempt_count + 1,
            claim_token = p_claim_token,
            lease_expires_at = v_now + interval '5 minutes',
            updated_at = v_now
        from candidates
        where job.job_id = candidates.job_id
        returning job.job_id, job.notification_id, job.recipient_user_id,
          job.recipient_role, job.category
    )
    select claimed.job_id, claimed.notification_id, claimed.recipient_user_id,
      claimed.recipient_role, notification.event_type, claimed.category,
      account.email
    from claimed
    join public.in_app_notifications notification on notification.id = claimed.notification_id
    join auth.users account on account.id = claimed.recipient_user_id;
end;
$$;
revoke all on function public.claim_notification_email_jobs(integer, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_notification_email_jobs(integer, uuid)
  to service_role;

create function public.finish_notification_email_job(
  p_job_id uuid, p_claim_token uuid, p_outcome text, p_error_code text default null
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_job cosign_private.notification_delivery_outbox%rowtype;
  v_state text;
  v_error text;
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
    'timeout', 'invalid_address', 'unknown'
  ) then
    raise exception 'invalid_notification_error_code' using errcode = '22023';
  end if;

  select * into v_job from cosign_private.notification_delivery_outbox job
    where job.job_id = p_job_id for update;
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
      set email_state = 'delivered'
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
      set email_state = 'failed'
      where notification.id = v_job.notification_id;
  end if;
  return v_state;
end;
$$;
revoke all on function public.finish_notification_email_job(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.finish_notification_email_job(uuid, uuid, text, text)
  to service_role;

comment on table cosign_private.notification_delivery_outbox is
  'Private per-notification channel jobs. Email is opt-in, category-gated, access-rechecked at claim, and retried with bounded exponential backoff.';
comment on column public.notification_preferences.email_enabled is
  'Explicit, role-scoped opt-in for generic notification email; defaults off.';

commit;

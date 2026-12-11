-- Read-only aggregate health for social-provider OAuth and sync jobs.
-- Never expose account IDs, handles, OAuth state, provider identities, or tokens.

alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review',
    'support_tickets:review',
    'product_analytics:read',
    'account_deletion:review',
    'referral_program:review',
    'staff_access:manage',
    'audit_trail:read',
    'account_lookup:read',
    'campaign_deals:investigate',
    'notification_delivery:read',
    'integration_health:read'
  ));

create or replace function public.set_cosign_staff_access(
  p_subject_user_id uuid,
  p_active boolean,
  p_capabilities text[],
  p_request_id uuid
)
returns table (user_id uuid, active boolean, capabilities text[])
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_prior cosign_private.staff_access_management_requests%rowtype;
begin
  if p_subject_user_id is null or p_request_id is null or p_active is null
      or p_capabilities is null or pg_catalog.cardinality(p_capabilities) > 11
      or exists (select 1 from pg_catalog.unnest(p_capabilities) item
        where item is null or item not in (
          'creator_safety_reports:review', 'support_tickets:review',
          'product_analytics:read', 'account_deletion:review',
          'referral_program:review', 'staff_access:manage',
          'audit_trail:read', 'account_lookup:read',
          'campaign_deals:investigate', 'notification_delivery:read',
          'integration_health:read'
        ))
      or (select count(distinct item) from pg_catalog.unnest(p_capabilities) item)
        <> pg_catalog.cardinality(p_capabilities)
      or (not p_active and pg_catalog.cardinality(p_capabilities) <> 0) then
    raise exception 'invalid_cosign_staff_access' using errcode = '22023';
  end if;

  if p_active and not exists (
    select 1 from auth.users account
    where account.id = p_subject_user_id
      and account.email_confirmed_at is not null
  ) then
    raise exception 'staff_account_unavailable' using errcode = '42501';
  end if;

  if p_subject_user_id = v_actor
      and (not p_active or not ('staff_access:manage' = any(p_capabilities)))
      and not exists (
        select 1 from cosign_private.staff_accounts staff
        join cosign_private.staff_capabilities capability
          on capability.user_id = staff.user_id
          and capability.capability = 'staff_access:manage'
        where staff.user_id <> v_actor and staff.revoked_at is null
      ) then
    raise exception 'cannot_remove_last_staff_access_manager' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_prior from cosign_private.staff_access_management_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.subject_user_id <> p_subject_user_id
        or v_prior.active <> p_active
        or v_prior.capabilities <> p_capabilities then
      raise exception 'cosign_staff_access_request_reused' using errcode = '22023';
    end if;
    return query select p_subject_user_id, p_active, p_capabilities;
    return;
  end if;

  if p_active then
    insert into cosign_private.staff_accounts as existing_staff
      (user_id, granted_by, revoked_at, revoked_by)
      values (p_subject_user_id, v_actor, null, null)
      on conflict on constraint staff_accounts_pkey do update set
        granted_by = case when existing_staff.revoked_at is not null
          then excluded.granted_by else existing_staff.granted_by end,
        granted_at = case when existing_staff.revoked_at is not null
          then pg_catalog.now() else existing_staff.granted_at end,
        revoked_at = null, revoked_by = null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id
        and not (capability.capability = any(p_capabilities));
    insert into cosign_private.staff_capabilities(user_id, capability)
      select p_subject_user_id, item
      from pg_catalog.unnest(p_capabilities) item
      on conflict on constraint staff_capabilities_pkey do nothing;
  else
    update cosign_private.staff_accounts staff set
      revoked_at = pg_catalog.now(), revoked_by = v_actor
      where staff.user_id = p_subject_user_id and staff.revoked_at is null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id;
    update cosign_private.staff_support_ticket_assignments assignment
      set revoked_at = pg_catalog.now(), revoked_by_user_id = v_actor
      where assignment.staff_user_id = p_subject_user_id
        and assignment.revoked_at is null;
  end if;

  insert into cosign_private.staff_access_management_requests(
    actor_user_id, request_id, subject_user_id, active, capabilities
  ) values (v_actor, p_request_id, p_subject_user_id, p_active, p_capabilities);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case when p_active then 'cosign_staff_access_granted' else 'cosign_staff_access_revoked' end,
    'cosign_staff_account', p_subject_user_id, p_request_id,
    pg_catalog.jsonb_build_object('capabilities', p_capabilities)
  );
  return query select p_subject_user_id, p_active, p_capabilities;
end;
$$;
revoke all on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  from public, anon, authenticated;
grant execute on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  to authenticated;

create function public.get_staff_integration_job_health()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('integration_health:read');
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_cutoff timestamptz := v_now - interval '7 days';
  v_stale_cutoff timestamptz := v_now - interval '10 minutes';
  v_result jsonb;
  v_read_id uuid := pg_catalog.gen_random_uuid();
begin
  select pg_catalog.jsonb_build_object(
    'generated_at', v_now,
    'window_start', v_cutoff,
    'window_days', 7,
    'providers', pg_catalog.jsonb_build_object(
      'tiktok', pg_catalog.jsonb_build_object(
        'oauth', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'pending', count(*) filter (where attempt.status = 'pending'),
              'processing', count(*) filter (where attempt.status = 'processing'),
              'completed', count(*) filter (where attempt.status = 'completed'),
              'failed', count(*) filter (where attempt.status = 'failed'),
              'cancelled', count(*) filter (where attempt.status = 'cancelled')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_denied', count(*) filter (where attempt.failure_code = 'provider_denied'),
              'token_exchange_failed', count(*) filter (where attempt.failure_code = 'token_exchange_failed'),
              'identity_verification_failed', count(*) filter (where attempt.failure_code = 'identity_verification_failed'),
              'identity_unavailable', count(*) filter (where attempt.failure_code = 'identity_unavailable'),
              'scope_unavailable', count(*) filter (where attempt.failure_code = 'scope_unavailable'),
              'connection_store_failed', count(*) filter (where attempt.failure_code = 'connection_store_failed'),
              'unknown', count(*) filter (where attempt.failure_code is not null and attempt.failure_code not in (
                'provider_denied', 'token_exchange_failed', 'identity_verification_failed',
                'identity_unavailable', 'scope_unavailable', 'connection_store_failed'
              ))
            ),
            'attention', pg_catalog.jsonb_build_object(
              'expired_pending', count(*) filter (where attempt.status = 'pending' and attempt.expires_at <= v_now),
              'stale_processing', count(*) filter (where attempt.status = 'processing' and attempt.claimed_at <= v_stale_cutoff)
            )
          )
          from cosign_private.tiktok_oauth_attempts attempt
          where attempt.created_at >= v_cutoff or attempt.status in ('pending', 'processing')
        ),
        'sync', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'never_synced', count(*) filter (where sync.state = 'never_synced'),
              'syncing', count(*) filter (where sync.state = 'syncing'),
              'ready', count(*) filter (where sync.state = 'ready'),
              'unavailable', count(*) filter (where sync.state = 'unavailable')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_unavailable', count(*) filter (where sync.failure_code = 'provider_unavailable'),
              'permission_revoked', count(*) filter (where sync.failure_code = 'permission_revoked'),
              'token_expired', count(*) filter (where sync.failure_code = 'token_expired'),
              'provider_error', count(*) filter (where sync.failure_code = 'provider_error'),
              'unknown', count(*) filter (where sync.failure_code is not null and sync.failure_code not in (
                'provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error'
              ))
            ),
            'stale_syncing', count(*) filter (where sync.state = 'syncing' and sync.last_attempt_at <= v_stale_cutoff)
          )
          from cosign_private.creator_performance_sync_state sync
        )
      ),
      'instagram', pg_catalog.jsonb_build_object(
        'oauth', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'pending', count(*) filter (where attempt.status = 'pending'),
              'processing', count(*) filter (where attempt.status = 'processing'),
              'completed', count(*) filter (where attempt.status = 'completed'),
              'failed', count(*) filter (where attempt.status = 'failed'),
              'cancelled', count(*) filter (where attempt.status = 'cancelled')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_denied', count(*) filter (where attempt.failure_code = 'provider_denied'),
              'token_exchange_failed', count(*) filter (where attempt.failure_code = 'token_exchange_failed'),
              'identity_verification_failed', count(*) filter (where attempt.failure_code = 'identity_verification_failed'),
              'identity_unavailable', count(*) filter (where attempt.failure_code = 'identity_unavailable'),
              'scope_unavailable', count(*) filter (where attempt.failure_code = 'scope_unavailable'),
              'connection_store_failed', count(*) filter (where attempt.failure_code = 'connection_store_failed'),
              'unknown', count(*) filter (where attempt.failure_code is not null and attempt.failure_code not in (
                'provider_denied', 'token_exchange_failed', 'identity_verification_failed',
                'identity_unavailable', 'scope_unavailable', 'connection_store_failed'
              ))
            ),
            'attention', pg_catalog.jsonb_build_object(
              'expired_pending', count(*) filter (where attempt.status = 'pending' and attempt.expires_at <= v_now),
              'stale_processing', count(*) filter (where attempt.status = 'processing' and attempt.claimed_at <= v_stale_cutoff)
            )
          )
          from cosign_private.instagram_oauth_attempts attempt
          where attempt.created_at >= v_cutoff or attempt.status in ('pending', 'processing')
        ),
        'sync', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'never_synced', count(*) filter (where sync.state = 'never_synced'),
              'syncing', count(*) filter (where sync.state = 'syncing'),
              'ready', count(*) filter (where sync.state = 'ready'),
              'unavailable', count(*) filter (where sync.state = 'unavailable')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_unavailable', 0,
              'permission_revoked', count(*) filter (where sync.failure_code = 'permission_revoked'),
              'token_expired', count(*) filter (where sync.failure_code = 'token_expired'),
              'provider_error', count(*) filter (where sync.failure_code = 'provider_error'),
              'unknown', count(*) filter (where sync.failure_code is not null and sync.failure_code not in (
                'permission_revoked', 'token_expired', 'provider_error'
              ))
            ),
            'stale_syncing', count(*) filter (where sync.state = 'syncing' and sync.last_attempt_at <= v_stale_cutoff)
          )
          from cosign_private.instagram_performance_sync_state sync
        )
      ),
      'youtube', pg_catalog.jsonb_build_object(
        'oauth', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'pending', count(*) filter (where attempt.status = 'pending'),
              'processing', count(*) filter (where attempt.status = 'processing'),
              'completed', count(*) filter (where attempt.status = 'completed'),
              'failed', count(*) filter (where attempt.status = 'failed'),
              'cancelled', count(*) filter (where attempt.status = 'cancelled')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_denied', count(*) filter (where attempt.failure_code = 'provider_denied'),
              'token_exchange_failed', count(*) filter (where attempt.failure_code = 'token_exchange_failed'),
              'identity_verification_failed', 0,
              'identity_unavailable', count(*) filter (where attempt.failure_code = 'identity_unavailable'),
              'scope_unavailable', count(*) filter (where attempt.failure_code = 'scope_unavailable'),
              'connection_store_failed', count(*) filter (where attempt.failure_code = 'connection_store_failed'),
              'unknown', 0
            ),
            'attention', pg_catalog.jsonb_build_object(
              'expired_pending', count(*) filter (where attempt.status = 'pending' and attempt.expires_at <= v_now),
              'stale_processing', count(*) filter (where attempt.status = 'processing' and attempt.claimed_at <= v_stale_cutoff)
            )
          )
          from cosign_private.youtube_oauth_attempts attempt
          where attempt.created_at >= v_cutoff or attempt.status in ('pending', 'processing')
        ),
        'sync', (
          select pg_catalog.jsonb_build_object(
            'states', pg_catalog.jsonb_build_object(
              'never_synced', count(*) filter (where sync.state = 'never_synced'),
              'syncing', count(*) filter (where sync.state = 'syncing'),
              'ready', count(*) filter (where sync.state = 'ready'),
              'unavailable', count(*) filter (where sync.state = 'unavailable')
            ),
            'errors', pg_catalog.jsonb_build_object(
              'provider_unavailable', count(*) filter (where sync.failure_code = 'provider_unavailable'),
              'permission_revoked', count(*) filter (where sync.failure_code = 'permission_revoked'),
              'token_expired', count(*) filter (where sync.failure_code = 'token_expired'),
              'provider_error', count(*) filter (where sync.failure_code = 'provider_error'),
              'unknown', count(*) filter (where sync.failure_code is not null and sync.failure_code not in (
                'provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error'
              ))
            ),
            'stale_syncing', count(*) filter (where sync.state = 'syncing' and sync.last_attempt_at <= v_stale_cutoff)
          )
          from cosign_private.youtube_performance_sync_state sync
        )
      )
    )
  ) into v_result;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'staff_integration_job_health_read', 'integration_job_health',
    v_read_id, v_read_id, pg_catalog.jsonb_build_object('window_days', 7)
  );
  return v_result;
end;
$$;
revoke all on function public.get_staff_integration_job_health()
  from public, anon, authenticated;
grant execute on function public.get_staff_integration_job_health()
  to authenticated;
comment on function public.get_staff_integration_job_health() is
  'AAL2 integration_health:read. Read-only seven-day provider OAuth aggregates, current sync aggregates, and ten-minute stale-work counts. No account identifiers, OAuth state, provider identity, or credentials are returned.';

-- Bind TikTok performance OAuth upgrades to the linked account the Creator
-- selected. A first performance link remains available when no TikTok account
-- is active; upgrades and multi-account flows must name their target.

alter table cosign_private.tiktok_oauth_attempts
  add column target_connection_id uuid,
  add constraint tiktok_oauth_attempt_target_owner_fk
    foreign key (target_connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade,
  add constraint tiktok_oauth_attempt_target_scope_check
    check (target_connection_id is null
      or requested_scopes @> array['video.list']::text[]);

create or replace function public.create_tiktok_performance_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_completion_surface text,
  p_target_connection_id uuid
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_expiry timestamptz;
  v_target public.creator_social_connections%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null then
    raise exception 'tiktok_creator_required' using errcode = '42501';
  end if;

  -- Match the owner-before-row order used by the store RPC and the base
  -- attempt writer so a concurrent attempt cannot invert their locks.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710230013)
  );

  if p_target_connection_id is null then
    if exists (
      select 1 from public.creator_social_connections connection
      where connection.creator_user_id = p_creator_user_id
        and connection.platform = 'tiktok'
        and connection.state not in ('disconnected', 'revoked')
    ) then
      raise exception 'tiktok_performance_target_required' using errcode = '55000';
    end if;
  else
    select * into v_target
      from public.creator_social_connections connection
      where connection.id = p_target_connection_id
        and connection.creator_user_id = p_creator_user_id
        and connection.platform = 'tiktok'
      for update;
    if not found or v_target.state not in ('connected', 'healthy', 'permission_limited') then
      raise exception 'tiktok_performance_target_unavailable' using errcode = '55000';
    end if;
    if exists (
      select 1 from cosign_private.tiktok_connection_credentials credentials
      where credentials.connection_id = p_target_connection_id
        and credentials.creator_user_id = p_creator_user_id
        and credentials.revocation_pending
    ) then
      raise exception 'tiktok_revocation_pending' using errcode = '55000';
    end if;
  end if;

  v_expiry := public.create_tiktok_oauth_attempt(
    p_state_hash, p_creator_user_id, p_completion_surface
  );
  update cosign_private.tiktok_oauth_attempts attempt
    set requested_scopes = array['user.info.basic', 'video.list']::text[],
        target_connection_id = p_target_connection_id
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'pending';
  if not found then
    raise exception 'tiktok_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  return v_expiry;
end;
$$;
revoke all on function public.create_tiktok_performance_oauth_attempt(text, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.create_tiktok_performance_oauth_attempt(text, uuid, text, uuid)
  to service_role;

-- Keep older Edge Function deployments fail-closed and able to create only a
-- first link. The store RPC below rejects a missing target if an account is
-- active by the time OAuth completes.
create or replace function public.create_tiktok_performance_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_completion_surface text
)
returns timestamptz
language sql security definer set search_path = ''
as $$
  select public.create_tiktok_performance_oauth_attempt(
    p_state_hash, p_creator_user_id, p_completion_surface, null::uuid
  );
$$;
revoke all on function public.create_tiktok_performance_oauth_attempt(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.create_tiktok_performance_oauth_attempt(text, uuid, text)
  to service_role;

create or replace function public.store_tiktok_oauth_connection(
  p_state_hash text,
  p_provider_account_id text,
  p_provider_display_name text,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz,
  p_refresh_expires_at timestamptz,
  p_granted_scopes text[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection jsonb;
  v_connection_id uuid;
  v_owner_id uuid;
  v_requested_scopes text[];
  v_target_connection_id uuid;
  v_target_provider_account_id text;
  v_is_performance boolean;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;

  select attempt.creator_user_id, attempt.requested_scopes, attempt.target_connection_id
    into v_owner_id, v_requested_scopes, v_target_connection_id
    from cosign_private.tiktok_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > pg_catalog.clock_timestamp() - interval '3 minutes'
    for update;
  if v_owner_id is null or v_requested_scopes is null then
    raise exception 'tiktok_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  if p_granted_scopes is null
      or pg_catalog.cardinality(p_granted_scopes) <> pg_catalog.cardinality(v_requested_scopes)
      or not (p_granted_scopes @> v_requested_scopes)
      or not (v_requested_scopes @> p_granted_scopes) then
    raise exception 'invalid_tiktok_provider_scopes' using errcode = '22023';
  end if;

  v_is_performance := v_requested_scopes @> array['video.list']::text[];
  if v_is_performance then
    -- Serialize first-link completions for one owner, then close the race where
    -- another TikTok account becomes active after an unbound OAuth starts.
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_owner_id::text, 710230013)
    );
    -- Match the identity writer's provider-before-connection-row order.
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('tiktok:' || p_provider_account_id, 710230014)
    );
    if v_target_connection_id is null then
      if exists (
        select 1 from public.creator_social_connections connection
        where connection.creator_user_id = v_owner_id
          and connection.platform = 'tiktok'
          and connection.state not in ('disconnected', 'revoked')
      ) then
        raise exception 'tiktok_performance_target_required' using errcode = '55000';
      end if;
    else
      select connection.provider_account_id
        into v_target_provider_account_id
        from public.creator_social_connections connection
        where connection.id = v_target_connection_id
          and connection.creator_user_id = v_owner_id
          and connection.platform = 'tiktok'
          and connection.state in ('connected', 'healthy', 'permission_limited')
        for update;
      if not found then
        raise exception 'tiktok_performance_target_unavailable' using errcode = '55000';
      end if;
      if exists (
        select 1 from cosign_private.tiktok_connection_credentials credentials
        where credentials.connection_id = v_target_connection_id
          and credentials.creator_user_id = v_owner_id
          and credentials.revocation_pending
      ) then
        raise exception 'tiktok_revocation_pending' using errcode = '55000';
      end if;
      if v_target_provider_account_id is distinct from p_provider_account_id then
        raise exception 'tiktok_performance_account_mismatch' using errcode = '22023';
      end if;
    end if;
  elsif v_target_connection_id is not null then
    raise exception 'invalid_tiktok_performance_target' using errcode = '22023';
  end if;

  -- Keep the original identity writer's owner-binding, duplicate-account,
  -- attempt-consumption, and audit checks. It intentionally receives only its
  -- legacy basic scope; this wrapper writes the exact consented grant below.
  v_connection := public.store_tiktok_oauth_connection_identity_only(
    p_state_hash,
    p_provider_account_id,
    p_provider_display_name,
    p_encrypted_tokens,
    p_nonce,
    p_access_expires_at,
    p_refresh_expires_at,
    array['user.info.basic']::text[]
  );
  v_connection_id := (v_connection ->> 'id')::uuid;
  if v_target_connection_id is not null and v_connection_id <> v_target_connection_id then
    raise exception 'tiktok_performance_account_mismatch' using errcode = '22023';
  end if;

  update cosign_private.tiktok_connection_credentials credentials
    set granted_scopes = p_granted_scopes
    where credentials.connection_id = v_connection_id
      and credentials.creator_user_id = v_owner_id;
  if not found then
    raise exception 'tiktok_credentials_unavailable' using errcode = '42501';
  end if;
  if p_granted_scopes @> array['video.list']::text[] then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_owner_id, 'tiktok_performance_scope_authorized',
      'social_connection', v_connection_id,
      pg_catalog.jsonb_build_object('scopes', p_granted_scopes)
    );
  end if;
  return v_connection;
end;
$$;
revoke all on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) to service_role;

-- Bind stored TikTok grants to the scopes requested by the one-use OAuth
-- attempt. Identity-only consent must not retain video.list as an incidental
-- provider grant, and token refresh may only retain or reduce prior scopes.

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
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;

  select attempt.creator_user_id, attempt.requested_scopes
    into v_owner_id, v_requested_scopes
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

create or replace function public.replace_tiktok_disconnect_credentials(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz,
  p_refresh_expires_at timestamptz,
  p_granted_scopes text[]
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_updated boolean;
  v_existing_scopes text[];
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  select credentials.granted_scopes into v_existing_scopes
    from cosign_private.tiktok_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.revocation_pending
    for update;
  if v_existing_scopes is null then return false; end if;
  if p_granted_scopes is null
      or pg_catalog.cardinality(p_granted_scopes) <> (
        select pg_catalog.count(distinct scope_name)::integer
        from pg_catalog.unnest(p_granted_scopes) as granted(scope_name)
      )
      or not (p_granted_scopes @> array['user.info.basic']::text[])
      or not (p_granted_scopes <@ array['user.info.basic', 'video.list']::text[])
      or not (p_granted_scopes <@ v_existing_scopes) then
    raise exception 'invalid_tiktok_provider_scopes' using errcode = '22023';
  end if;

  -- Refresh may reflect a revoked optional grant, so narrowing is allowed;
  -- adding any scope that the original consent did not store is not.
  v_updated := public.replace_tiktok_disconnect_credentials_identity_only(
    p_creator_user_id,
    p_connection_id,
    p_encrypted_tokens,
    p_nonce,
    p_access_expires_at,
    p_refresh_expires_at,
    array['user.info.basic']::text[]
  );
  if not v_updated then return false; end if;
  update cosign_private.tiktok_connection_credentials credentials
    set granted_scopes = p_granted_scopes
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.revocation_pending;
  return found;
end;
$$;
revoke all on function public.replace_tiktok_disconnect_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.replace_tiktok_disconnect_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) to service_role;

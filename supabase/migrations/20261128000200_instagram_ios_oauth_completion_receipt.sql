begin;

alter table cosign_private.instagram_oauth_attempts
  add column result_connection_ids uuid[];

-- Keep the established Meta credential and scope validation in the store.
-- Record the exact selected connections in the same transaction as the iOS result.
alter function public.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) set schema cosign_private;
revoke all on function cosign_private.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) from public, anon, authenticated, service_role;

create function public.store_instagram_unified_oauth_connections(
  p_state_hash text,
  p_client_business_id text,
  p_integration_user_id text,
  p_config_id text,
  p_accounts jsonb,
  p_access_expires_at timestamptz,
  p_granted_scopes text[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connections jsonb;
begin
  v_connections := cosign_private.store_instagram_unified_oauth_connections(
    p_state_hash, p_client_business_id, p_integration_user_id, p_config_id,
    p_accounts, p_access_expires_at, p_granted_scopes
  );
  update cosign_private.instagram_oauth_attempts attempt
    set result_connection_ids = array(
      select (connection.value ->> 'id')::uuid
      from pg_catalog.jsonb_array_elements(v_connections) as connection(value)
    )
    where attempt.state_hash = p_state_hash
      and attempt.completion_surface = 'ios'
      and attempt.status = 'completed';
  return v_connections;
end;
$$;
revoke all on function public.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) to service_role;

create function public.get_my_instagram_ios_oauth_completion(p_state_hash text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.instagram_oauth_attempts%rowtype;
  v_now timestamptz := pg_catalog.now();
begin
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$' then
    return pg_catalog.jsonb_build_object('status', 'unavailable');
  end if;
  select * into v_attempt
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = auth.uid()
      and attempt.completion_surface = 'ios';
  if not found then
    return pg_catalog.jsonb_build_object('status', 'unavailable');
  end if;

  if v_attempt.status = 'completed'
      and v_attempt.completed_at > v_now - interval '10 minutes'
      and exists (
        select 1
        from public.creator_social_connections connection
        join cosign_private.instagram_connection_credentials credentials
          on credentials.connection_id = connection.id
         and credentials.creator_user_id = connection.creator_user_id
        where connection.id = any(v_attempt.result_connection_ids)
          and connection.creator_user_id = v_attempt.creator_user_id
          and connection.platform = 'instagram'
          and connection.state in ('connected', 'healthy', 'sync_pending')
          and connection.disconnected_at is null
          and connection.ownership_verified_at = v_attempt.completed_at
          and credentials.granted_scopes = array['instagram_basic']::text[]
          and credentials.access_expires_at > v_now
      ) then
    return pg_catalog.jsonb_build_object('status', 'completed');
  end if;
  if v_attempt.status = 'pending' and v_attempt.expires_at > v_now then
    return pg_catalog.jsonb_build_object('status', 'pending');
  end if;
  if v_attempt.status = 'processing' and v_attempt.claimed_at > v_now - interval '3 minutes' then
    return pg_catalog.jsonb_build_object('status', 'processing');
  end if;
  return pg_catalog.jsonb_build_object('status', 'unavailable');
end;
$$;
revoke all on function public.get_my_instagram_ios_oauth_completion(text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_instagram_ios_oauth_completion(text) to authenticated;

commit;

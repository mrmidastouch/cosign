begin;

alter table cosign_private.tiktok_oauth_attempts
  add column result_connection_id uuid
    references public.creator_social_connections (id) on delete set null;

-- Record the exact iOS result in the same transaction as the established
-- owner, provider, scope, target and credential checks.
alter function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) set schema cosign_private;
revoke all on function cosign_private.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated, service_role;

create function public.store_tiktok_oauth_connection(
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
declare v_connection jsonb;
begin
  v_connection := cosign_private.store_tiktok_oauth_connection(
    p_state_hash, p_provider_account_id, p_provider_display_name, p_encrypted_tokens,
    p_nonce, p_access_expires_at, p_refresh_expires_at, p_granted_scopes
  );
  update cosign_private.tiktok_oauth_attempts attempt
    set result_connection_id = (v_connection ->> 'id')::uuid
    where attempt.state_hash = p_state_hash and attempt.status = 'completed'
      and attempt.completion_surface = 'ios';
  return v_connection;
end;
$$;
revoke all on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) to service_role;

create function public.get_my_tiktok_oauth_completion_receipt(
  p_state_hash text,
  p_expected_scopes text[],
  p_expected_target_connection_id uuid default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.tiktok_oauth_attempts%rowtype;
  v_now timestamptz := pg_catalog.now();
begin
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$' then
    return pg_catalog.jsonb_build_object('status', 'unavailable');
  end if;
  select * into v_attempt from cosign_private.tiktok_oauth_attempts attempt
    where attempt.state_hash = p_state_hash and attempt.creator_user_id = auth.uid()
      and attempt.completion_surface = 'ios'
      and attempt.requested_scopes = p_expected_scopes
      and attempt.target_connection_id is not distinct from p_expected_target_connection_id;
  if not found then
    return pg_catalog.jsonb_build_object('status', 'unavailable');
  end if;
  if v_attempt.status = 'completed' then
    if v_attempt.completed_at > v_now - interval '10 minutes' and exists (
      select 1 from public.creator_social_connections connection
      join cosign_private.tiktok_connection_credentials credentials
        on credentials.connection_id = connection.id
       and credentials.creator_user_id = connection.creator_user_id
      where connection.id = v_attempt.result_connection_id
        and connection.creator_user_id = v_attempt.creator_user_id
        and connection.platform = 'tiktok' and connection.state in ('connected', 'healthy')
        and connection.ownership_verified_at = v_attempt.completed_at
        and not credentials.revocation_pending
        and credentials.granted_scopes @> v_attempt.requested_scopes
        and credentials.granted_scopes <@ v_attempt.requested_scopes
    ) then
      return pg_catalog.jsonb_build_object('status', 'completed', 'connection_id', v_attempt.result_connection_id);
    end if;
    return pg_catalog.jsonb_build_object('status', 'unavailable');
  end if;
  if v_attempt.expires_at > v_now
      or (v_attempt.status = 'processing' and v_attempt.claimed_at > v_now - interval '3 minutes') then
    return pg_catalog.jsonb_build_object('status', v_attempt.status);
  end if;
  return pg_catalog.jsonb_build_object('status', 'unavailable');
end;
$$;
revoke all on function public.get_my_tiktok_oauth_completion_receipt(text, text[], uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_tiktok_oauth_completion_receipt(text, text[], uuid)
  to authenticated;

commit;

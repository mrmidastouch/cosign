begin;

alter table cosign_private.youtube_oauth_attempts
  add column reconnect_connection_id uuid,
  add column reconnect_connection_updated_at timestamptz,
  add constraint youtube_oauth_reconnect_binding check (
    (reconnect_connection_id is null) = (reconnect_connection_updated_at is null)
  );

create function public.create_youtube_reconnect_oauth_attempt(
  p_state_hash text, p_creator_user_id uuid, p_code_verifier text,
  p_redirect_uri text, p_connection_id uuid
)
returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_expires_at timestamptz;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  select connection.* into v_connection
  from public.creator_social_connections connection
  where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
    and connection.platform = 'youtube'
    and connection.state in ('revoked', 'disconnected', 'permission_limited')
    and connection.ownership_verified_at is not null
    and connection.provider_account_id ~ '^[A-Za-z0-9_-]{1,64}$';
  if v_connection.id is null then
    raise exception 'youtube_reconnect_unavailable' using errcode = '42501';
  end if;

  v_expires_at := public.create_youtube_oauth_attempt(
    p_state_hash, p_creator_user_id, p_code_verifier, p_redirect_uri
  );
  update cosign_private.youtube_oauth_attempts attempt
    set expected_channel_id = v_connection.provider_account_id,
        reconnect_connection_id = v_connection.id,
        reconnect_connection_updated_at = v_connection.updated_at
    where attempt.state_hash = p_state_hash;
  return v_expires_at;
end;
$$;

revoke all on function public.create_youtube_reconnect_oauth_attempt(text,uuid,text,text,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.create_youtube_reconnect_oauth_attempt(text,uuid,text,text,uuid) to service_role;

-- Preserve the regular and campaign OAuth paths. Reconnect pins both the
-- existing row and its version before the current credential writer can run.
do $migration$
declare
  v_claim text := pg_catalog.pg_get_functiondef('public.claim_youtube_oauth_attempt(text)'::regprocedure);
  v_store text := pg_catalog.pg_get_functiondef(
    'public.store_youtube_oauth_connection(text,text,text,text,text,timestamptz,text[])'::regprocedure
  );
  v_claim_field constant text := $field$'expected_channel_id', v_attempt.expected_channel_id$field$;
  v_select_connection constant text := E'      and connection.provider_account_id = p_channel_id\n    for update;';
  v_clear_expected constant text := '        expected_channel_id = null,';
begin
  if pg_catalog.strpos(v_claim, v_claim_field) = 0
    or pg_catalog.strpos(v_store, v_select_connection) = 0
    or pg_catalog.strpos(v_store, v_clear_expected) = 0 then
    raise exception 'unexpected_youtube_reconnect_oauth_definition';
  end if;
  execute pg_catalog.replace(v_claim, v_claim_field, v_claim_field ||
    $binding$, 'reconnect_connection_id', v_attempt.reconnect_connection_id$binding$);
  v_store := pg_catalog.replace(v_store, v_select_connection, $binding$      and connection.provider_account_id = p_channel_id
      and (v_attempt.reconnect_connection_id is null or connection.id = v_attempt.reconnect_connection_id)
    for update;
  if v_attempt.reconnect_connection_id is not null and (
    v_connection.id is distinct from v_attempt.reconnect_connection_id
    or v_connection.creator_user_id is distinct from v_attempt.creator_user_id
    or v_connection.updated_at is distinct from v_attempt.reconnect_connection_updated_at
    or v_connection.state not in ('revoked', 'disconnected', 'permission_limited')
  ) then
    raise exception 'youtube_reconnect_unavailable' using errcode = '42501';
  end if;$binding$);
  execute pg_catalog.replace(v_store, v_clear_expected, $binding$        expected_channel_id = null,
        reconnect_connection_id = null, reconnect_connection_updated_at = null,$binding$);
end;
$migration$;

commit;

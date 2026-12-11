-- Migrate Instagram credentials to Facebook Login for Business Unified Login.
-- The OAuth config requests only instagram_basic. The same encrypted BISU token
-- may be stored once per Instagram asset selected in the provider consent flow.

-- Instagram Login tokens cannot be re-used as Unified Login BISU tokens.
-- Retire any such credentials and keep the connection row available for the
-- owner to reconnect through the new flow.
update public.creator_social_connections connection
  set state = 'permission_limited',
      last_synced_at = null
  from cosign_private.instagram_connection_credentials credentials
  where credentials.connection_id = connection.id
    and credentials.creator_user_id = connection.creator_user_id
    and connection.platform = 'instagram'
    and credentials.granted_scopes = array['instagram_business_basic']::text[];
delete from cosign_private.instagram_connection_credentials credentials
  where credentials.granted_scopes = array['instagram_business_basic']::text[];

drop index cosign_private.instagram_credentials_app_scoped_user_idx;
alter table cosign_private.instagram_connection_credentials
  drop constraint instagram_connection_credentials_granted_scopes_check,
  add constraint instagram_connection_credentials_granted_scopes_check
    check (granted_scopes = array['instagram_basic']::text[]),
  add column client_business_id text not null
    check (client_business_id ~ '^[0-9]{1,32}$'),
  add column config_id text not null
    check (config_id ~ '^[0-9]{1,32}$');

-- Switch existing sync/account-selection RPCs to the Unified Login permission.
do $$
declare
  v_function record;
  v_definition text;
begin
  for v_function in
    select proc.oid
      from pg_catalog.pg_proc proc
      join pg_catalog.pg_namespace ns on ns.oid = proc.pronamespace
      where ns.nspname = 'public'
        and proc.prosrc like '%instagram_business_basic%'
  loop
    v_definition := pg_catalog.pg_get_functiondef(v_function.oid);
    v_definition := pg_catalog.replace(v_definition,
      'instagram_business_basic', 'instagram_basic');
    execute v_definition;
  end loop;
end;
$$;

create or replace function public.store_instagram_unified_oauth_connections(
  p_state_hash text,
  p_client_business_id text,
  p_integration_user_id text,
  p_config_id text,
  p_accounts jsonb,
  p_access_expires_at timestamptz,
  p_granted_scopes text[]
)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.instagram_oauth_attempts%rowtype;
  v_account jsonb;
  v_connection public.creator_social_connections%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_result jsonb := '[]'::jsonb;
  v_id uuid;
  v_provider_id text;
  v_handle text;
  v_count integer := 0;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_client_business_id is null or p_client_business_id !~ '^[0-9]{1,32}$'
      or p_integration_user_id is null or p_integration_user_id !~ '^[0-9]{1,32}$'
      or p_config_id is null or p_config_id !~ '^[0-9]{1,32}$'
      or p_accounts is null or pg_catalog.jsonb_typeof(p_accounts) <> 'array'
      or p_access_expires_at is null
      or p_access_expires_at <= v_now + interval '1 minute'
      or p_access_expires_at > v_now + interval '100 years'
      or p_granted_scopes is distinct from array['instagram_basic']::text[] then
    raise exception 'invalid_instagram_unified_connection' using errcode = '22023';
  end if;
  if pg_catalog.jsonb_array_length(p_accounts) not between 1 and 100
      or (select pg_catalog.count(distinct account.value ->> 'provider_account_id')
            from pg_catalog.jsonb_array_elements(p_accounts) as account(value))
          <> pg_catalog.jsonb_array_length(p_accounts) then
    raise exception 'invalid_instagram_unified_accounts' using errcode = '22023';
  end if;
  select * into v_attempt from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > v_now - interval '3 minutes'
    for update;
  if not found then
    raise exception 'instagram_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  for v_account in select value from pg_catalog.jsonb_array_elements(p_accounts)
  loop
    v_count := v_count + 1;
    v_provider_id := v_account ->> 'provider_account_id';
    v_handle := v_account ->> 'display_handle';
    if v_provider_id is null or v_provider_id !~ '^[0-9]{1,32}$'
        or v_handle is null or v_handle !~ '^[A-Za-z0-9._]{1,30}$'
        or v_account ->> 'encrypted_tokens' is null
        or v_account ->> 'encrypted_tokens' !~ '^[A-Za-z0-9_-]+$'
        or pg_catalog.char_length(v_account ->> 'encrypted_tokens') not between 16 and 16384
        or v_account ->> 'nonce' is null
        or v_account ->> 'nonce' !~ '^[A-Za-z0-9_-]{16}$' then
      raise exception 'invalid_instagram_unified_account' using errcode = '22023';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('instagram:' || v_provider_id, 710240003)
    );
    if exists (
      select 1 from public.creator_social_connections connection
      where connection.platform = 'instagram'
        and connection.provider_account_id = v_provider_id
        and connection.state not in ('disconnected', 'revoked')
        and connection.creator_user_id <> v_attempt.creator_user_id
    ) then
      raise exception 'instagram_identity_already_linked' using errcode = '23505';
    end if;
    select * into v_connection from public.creator_social_connections connection
      where connection.platform = 'instagram'
        and connection.provider_account_id = v_provider_id
        and connection.creator_user_id = v_attempt.creator_user_id
      order by case when connection.state in ('disconnected', 'revoked') then 1 else 0 end,
        connection.updated_at desc, connection.id
      limit 1 for update;
    if found then
      v_id := v_connection.id;
      update public.creator_social_connections connection
        set display_handle = v_handle,
            provider_display_name = null,
            state = 'connected',
            ownership_verified_at = v_now,
            last_synced_at = null,
            disconnected_at = null
        where connection.id = v_id;
    else
      insert into public.creator_social_connections (
        creator_user_id, platform, provider_account_id, provider_display_name,
        display_handle, state, ownership_verified_at
      ) values (
        v_attempt.creator_user_id, 'instagram', v_provider_id, null,
        v_handle, 'connected', v_now
      ) returning * into v_connection;
      v_id := v_connection.id;
    end if;
    insert into cosign_private.instagram_connection_credentials (
      connection_id, creator_user_id, app_scoped_user_id, encrypted_tokens,
      nonce, access_expires_at, granted_scopes, client_business_id, config_id
    ) values (
      v_id, v_attempt.creator_user_id, p_integration_user_id,
      v_account ->> 'encrypted_tokens', v_account ->> 'nonce',
      p_access_expires_at, p_granted_scopes, p_client_business_id, p_config_id
    ) on conflict (connection_id) do update set
      app_scoped_user_id = excluded.app_scoped_user_id,
      encrypted_tokens = excluded.encrypted_tokens,
      nonce = excluded.nonce,
      access_expires_at = excluded.access_expires_at,
      granted_scopes = excluded.granted_scopes,
      client_business_id = excluded.client_business_id,
      config_id = excluded.config_id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_attempt.creator_user_id, 'instagram_connection_verified',
      'social_connection', v_id,
      pg_catalog.jsonb_build_object('platform', 'instagram', 'scopes', p_granted_scopes)
    );
    v_result := v_result || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'id', v_id, 'platform', 'instagram', 'display_handle', v_handle,
      'state', 'connected', 'ownership_verified_at', v_now
    ));
  end loop;
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'completed', completed_at = v_now
    where attempt.state_hash = p_state_hash;
  return v_result;
end;
$$;
revoke all on function public.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_instagram_unified_oauth_connections(
  text, text, text, text, jsonb, timestamptz, text[]
) to service_role;

create or replace function public.revoke_instagram_oauth_connections(
  p_callback_hash text,
  p_app_scoped_user_id text
)
returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_inserted integer;
  v_connection_id uuid;
  v_creator_user_id uuid;
  v_count integer := 0;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_callback_hash is null or p_callback_hash !~ '^[0-9a-f]{64}$'
      or p_app_scoped_user_id is null or p_app_scoped_user_id !~ '^[0-9]{1,32}$' then
    raise exception 'invalid_instagram_deauthorization' using errcode = '22023';
  end if;
  insert into cosign_private.instagram_provider_callback_receipts (
    callback_hash, callback_kind
  ) values (p_callback_hash, 'deauthorization')
  on conflict (callback_hash) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then return 0; end if;
  for v_connection_id, v_creator_user_id in
    select credentials.connection_id, credentials.creator_user_id
      from cosign_private.instagram_connection_credentials credentials
      join public.creator_social_connections connection
        on connection.id = credentials.connection_id
          and connection.creator_user_id = credentials.creator_user_id
          and connection.platform = 'instagram'
      where credentials.app_scoped_user_id = p_app_scoped_user_id
      for update of credentials, connection
  loop
    update public.creator_social_connections connection
      set state = 'revoked', disconnected_at = coalesce(
        connection.disconnected_at, pg_catalog.clock_timestamp()
      )
      where connection.id = v_connection_id
        and connection.creator_user_id = v_creator_user_id
        and connection.state <> 'revoked';
    if found then
      insert into public.audit_events (
        actor_user_id, action, subject_type, subject_id, details
      ) values (
        v_creator_user_id, 'instagram_provider_access_revoked',
        'social_connection', v_connection_id,
        pg_catalog.jsonb_build_object('platform', 'instagram')
      );
    end if;
    delete from cosign_private.instagram_connection_credentials credentials
      where credentials.connection_id = v_connection_id
        and credentials.creator_user_id = v_creator_user_id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.revoke_instagram_oauth_connections(text, text)
  from public, anon, authenticated;
grant execute on function public.revoke_instagram_oauth_connections(text, text)
  to service_role;

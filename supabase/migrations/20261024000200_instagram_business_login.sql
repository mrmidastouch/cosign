-- Owner-bound Instagram Business Login for provider-verified Creator accounts.
-- Forward-only: preserve existing social connections and add server-owned OAuth state/tokens.
-- Access tokens remain encrypted in cosign_private and are never returned to clients.
-- Instagram app deauthorization callbacks revoke the matching app-scoped identity.

create table cosign_private.instagram_oauth_attempts (
  state_hash text primary key check (state_hash ~ '^[0-9a-f]{64}$'),
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  completion_surface text not null default 'ios' check (completion_surface = 'ios'),
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'completed', 'failed', 'cancelled')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  completed_at timestamptz,
  failure_code text,
  constraint instagram_oauth_attempt_expiry_order check (expires_at > created_at),
  constraint instagram_oauth_attempt_claim_order check (
    status not in ('processing', 'completed') or claimed_at is not null
  ),
  constraint instagram_oauth_attempt_completion_order check (
    (status = 'completed') = (completed_at is not null)
  )
);
create index instagram_oauth_attempts_owner_recent_idx
  on cosign_private.instagram_oauth_attempts (creator_user_id, created_at desc);
alter table cosign_private.instagram_oauth_attempts enable row level security;
revoke all on cosign_private.instagram_oauth_attempts
  from public, anon, authenticated, service_role;

create table cosign_private.instagram_connection_credentials (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  app_scoped_user_id text not null
    check (app_scoped_user_id ~ '^[0-9]{1,32}$'),
  encrypted_tokens text not null
    check (char_length(encrypted_tokens) between 16 and 16384),
  nonce text not null check (char_length(nonce) = 16),
  access_expires_at timestamptz not null,
  granted_scopes text[] not null
    check (granted_scopes = array['instagram_business_basic']::text[]),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint instagram_credentials_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create unique index instagram_credentials_app_scoped_user_idx
  on cosign_private.instagram_connection_credentials (app_scoped_user_id);
alter table cosign_private.instagram_connection_credentials enable row level security;
revoke all on cosign_private.instagram_connection_credentials
  from public, anon, authenticated, service_role;
create trigger instagram_connection_credentials_updated_at
  before update on cosign_private.instagram_connection_credentials
  for each row execute function cosign_private.set_updated_at();

create or replace function public.create_instagram_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_recent integer;
  v_expiry timestamptz;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710240002)
  );
  if not exists (
    select 1 from public.creator_accounts creator
    where creator.user_id = p_creator_user_id
  ) then
    raise exception 'instagram_creator_required' using errcode = '42501';
  end if;
  delete from cosign_private.instagram_oauth_attempts attempt
    where attempt.created_at < v_now - interval '24 hours';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.creator_user_id = p_creator_user_id
      and attempt.created_at >= v_now - interval '1 hour';
  if v_recent >= 5 then
    raise exception 'instagram_oauth_rate_limited' using errcode = '54000';
  end if;
  v_expiry := v_now + interval '10 minutes';
  insert into cosign_private.instagram_oauth_attempts (
    state_hash, creator_user_id, created_at, expires_at
  ) values (p_state_hash, p_creator_user_id, v_now, v_expiry);
  return v_expiry;
end;
$$;
revoke all on function public.create_instagram_oauth_attempt(text, uuid)
  from public, anon, authenticated;
grant execute on function public.create_instagram_oauth_attempt(text, uuid)
  to service_role;

create or replace function public.claim_instagram_oauth_attempt(p_state_hash text)
returns table (creator_user_id uuid, completion_surface text)
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;
  return query
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'processing', claimed_at = pg_catalog.clock_timestamp()
    where attempt.state_hash = p_state_hash
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp()
    returning attempt.creator_user_id, attempt.completion_surface;
end;
$$;
revoke all on function public.claim_instagram_oauth_attempt(text)
  from public, anon, authenticated;
grant execute on function public.claim_instagram_oauth_attempt(text)
  to service_role;

create or replace function public.cancel_instagram_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'cancelled'
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.completion_surface = 'ios'
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp();
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.cancel_instagram_oauth_attempt(text, uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_instagram_oauth_attempt(text, uuid)
  to service_role;

create or replace function public.fail_instagram_oauth_attempt(
  p_state_hash text,
  p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_failure_code is null
      or p_failure_code not in ('provider_denied', 'token_exchange_failed',
        'identity_verification_failed', 'connection_store_failed',
        'identity_already_linked', 'attempt_unavailable') then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'failed', failure_code = p_failure_code
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing';
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.fail_instagram_oauth_attempt(text, text)
  from public, anon, authenticated;
grant execute on function public.fail_instagram_oauth_attempt(text, text)
  to service_role;

create or replace function public.store_instagram_oauth_connection(
  p_state_hash text,
  p_provider_account_id text,
  p_app_scoped_user_id text,
  p_display_handle text,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz,
  p_granted_scopes text[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.instagram_oauth_attempts%rowtype;
  v_connection public.creator_social_connections%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_provider_account_id is null
      or p_provider_account_id !~ '^[0-9]{1,32}$'
      or p_app_scoped_user_id is null
      or p_app_scoped_user_id !~ '^[0-9]{1,32}$'
      or p_display_handle is null
      or p_display_handle !~ '^[A-Za-z0-9._]{1,30}$'
      or p_encrypted_tokens is null
      or p_encrypted_tokens !~ '^[A-Za-z0-9_-]+$'
      or pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or p_nonce !~ '^[A-Za-z0-9_-]{16}$'
      or p_access_expires_at is null
      or p_access_expires_at <= v_now + interval '7 days'
      or p_access_expires_at > v_now + interval '61 days'
      or p_granted_scopes is distinct from array['instagram_business_basic']::text[] then
    raise exception 'invalid_instagram_provider_identity' using errcode = '22023';
  end if;
  select * into v_attempt from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > v_now - interval '3 minutes'
    for update;
  if not found then
    raise exception 'instagram_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('instagram:' || p_provider_account_id, 710240003)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('instagram-app-user:' || p_app_scoped_user_id, 710240004)
  );
  if exists (
    select 1 from public.creator_social_connections connection
    where connection.platform = 'instagram'
      and connection.provider_account_id = p_provider_account_id
      and connection.state not in ('disconnected', 'revoked')
      and connection.creator_user_id <> v_attempt.creator_user_id
  ) then
    raise exception 'instagram_identity_already_linked' using errcode = '23505';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.platform = 'instagram'
      and connection.provider_account_id = p_provider_account_id
      and connection.creator_user_id = v_attempt.creator_user_id
    order by case when connection.state in ('disconnected', 'revoked') then 1 else 0 end,
      connection.updated_at desc, connection.id
    limit 1
    for update;
  if found then
    if exists (
      select 1 from cosign_private.instagram_connection_credentials credentials
      where credentials.app_scoped_user_id = p_app_scoped_user_id
        and credentials.connection_id <> v_connection.id
    ) then
      raise exception 'instagram_identity_already_linked' using errcode = '23505';
    end if;
    v_id := v_connection.id;
    update public.creator_social_connections connection
      set display_handle = p_display_handle,
          provider_display_name = null,
          state = 'connected',
          ownership_verified_at = v_now,
          last_synced_at = null,
          disconnected_at = null
      where connection.id = v_id;
  else
    if exists (
      select 1 from cosign_private.instagram_connection_credentials credentials
      where credentials.app_scoped_user_id = p_app_scoped_user_id
    ) then
      raise exception 'instagram_identity_already_linked' using errcode = '23505';
    end if;
    insert into public.creator_social_connections (
      creator_user_id, platform, provider_account_id, provider_display_name,
      display_handle, state, ownership_verified_at
    ) values (
      v_attempt.creator_user_id, 'instagram', p_provider_account_id, null,
      p_display_handle, 'connected', v_now
    ) returning * into v_connection;
    v_id := v_connection.id;
  end if;
  insert into cosign_private.instagram_connection_credentials (
    connection_id, creator_user_id, app_scoped_user_id, encrypted_tokens,
    nonce, access_expires_at, granted_scopes
  ) values (
    v_id, v_attempt.creator_user_id, p_app_scoped_user_id, p_encrypted_tokens,
    p_nonce, p_access_expires_at, p_granted_scopes
  ) on conflict (connection_id) do update set
    app_scoped_user_id = excluded.app_scoped_user_id,
    encrypted_tokens = excluded.encrypted_tokens,
    nonce = excluded.nonce,
    access_expires_at = excluded.access_expires_at,
    granted_scopes = excluded.granted_scopes;
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'completed', completed_at = v_now
    where attempt.state_hash = p_state_hash;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    v_attempt.creator_user_id, 'instagram_connection_verified',
    'social_connection', v_id,
    pg_catalog.jsonb_build_object('platform', 'instagram', 'scopes', p_granted_scopes)
  );
  return pg_catalog.jsonb_build_object(
    'id', v_id,
    'platform', 'instagram',
    'display_handle', p_display_handle,
    'state', 'connected',
    'ownership_verified_at', v_now
  );
end;
$$;
revoke all on function public.store_instagram_oauth_connection(
  text, text, text, text, text, text, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_instagram_oauth_connection(
  text, text, text, text, text, text, timestamptz, text[]
) to service_role;

create or replace function public.disconnect_instagram_oauth_connection(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_instagram_disconnect' using errcode = '22023';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
    for update;
  if not found then return null; end if;
  if v_connection.state = 'revoked' then
    delete from cosign_private.instagram_connection_credentials credentials
      where credentials.connection_id = v_connection.id
        and credentials.creator_user_id = p_creator_user_id;
    return pg_catalog.jsonb_build_object('id', v_connection.id, 'state', 'revoked');
  end if;
  delete from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = v_connection.id
      and credentials.creator_user_id = p_creator_user_id;
  if v_connection.state <> 'disconnected' then
    update public.creator_social_connections connection
      set state = 'disconnected', disconnected_at = pg_catalog.clock_timestamp()
      where connection.id = v_connection.id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      p_creator_user_id, 'instagram_connection_disconnected',
      'social_connection', v_connection.id,
      pg_catalog.jsonb_build_object('platform', 'instagram')
    );
  end if;
  return pg_catalog.jsonb_build_object('id', v_connection.id, 'state', 'disconnected');
end;
$$;
revoke all on function public.disconnect_instagram_oauth_connection(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.disconnect_instagram_oauth_connection(uuid, uuid)
  to service_role;

create table cosign_private.instagram_provider_callback_receipts (
  callback_hash text primary key check (callback_hash ~ '^[0-9a-f]{64}$'),
  callback_kind text not null check (callback_kind = 'deauthorization'),
  created_at timestamptz not null default now()
);
alter table cosign_private.instagram_provider_callback_receipts enable row level security;
revoke all on cosign_private.instagram_provider_callback_receipts
  from public, anon, authenticated, service_role;

create or replace function public.revoke_instagram_oauth_connections(
  p_callback_hash text,
  p_app_scoped_user_id text
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_inserted integer;
  v_connection_id uuid;
  v_creator_user_id uuid;
  v_state public.cosign_social_connection_state;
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
  select credentials.connection_id, credentials.creator_user_id, connection.state
    into v_connection_id, v_creator_user_id, v_state
    from cosign_private.instagram_connection_credentials credentials
    join public.creator_social_connections connection
      on connection.id = credentials.connection_id
        and connection.creator_user_id = credentials.creator_user_id
        and connection.platform = 'instagram'
    where credentials.app_scoped_user_id = p_app_scoped_user_id
    for update of credentials, connection;
  if not found then return 0; end if;
  if v_state <> 'revoked' then
    update public.creator_social_connections connection
      set state = 'revoked', disconnected_at = coalesce(
        connection.disconnected_at, pg_catalog.clock_timestamp()
      )
      where connection.id = v_connection_id
        and connection.creator_user_id = v_creator_user_id;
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
  return 1;
end;
$$;
revoke all on function public.revoke_instagram_oauth_connections(text, text)
  from public, anon, authenticated;
grant execute on function public.revoke_instagram_oauth_connections(text, text)
  to service_role;

-- Let a Creator explicitly choose one of the YouTube channels returned for
-- their Google account. OAuth tokens remain encrypted and server-only until
-- the selected channel is committed to the owner-bound connection.

alter table cosign_private.youtube_oauth_attempts
  drop constraint youtube_oauth_attempts_status_check,
  add constraint youtube_oauth_attempts_status_check
    check (status in ('pending', 'processing', 'selecting_channel', 'completed', 'failed', 'cancelled')),
  drop constraint youtube_oauth_attempt_claim_order,
  add constraint youtube_oauth_attempt_claim_order check (
    status not in ('processing', 'selecting_channel', 'completed') or claimed_at is not null
  ),
  add column channel_options jsonb,
  add column pending_encrypted_tokens text,
  add column pending_nonce text,
  add column pending_access_expires_at timestamptz,
  add column pending_granted_scopes text[],
  add column selection_expires_at timestamptz,
  add constraint youtube_oauth_channel_selection_shape check (
    (status = 'selecting_channel'
      and jsonb_typeof(channel_options) = 'array'
      and pending_encrypted_tokens is not null
      and pending_nonce is not null
      and pending_access_expires_at is not null
      and pending_granted_scopes is not null
      and selection_expires_at is not null)
    or (status <> 'selecting_channel'
      and channel_options is null
      and pending_encrypted_tokens is null
      and pending_nonce is null
      and pending_access_expires_at is null
      and pending_granted_scopes is null
      and selection_expires_at is null)
  );

-- Campaign post access must be authorized for the exact YouTube channel
-- already selected in that deal. The server derives the channel from the deal.
alter table cosign_private.youtube_oauth_attempts
  add column expected_channel_id text check (
    expected_channel_id is null or expected_channel_id ~ '^[A-Za-z0-9_-]{1,64}$'
  );

create or replace function public.claim_youtube_oauth_attempt(p_state_hash text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'processing', claimed_at = pg_catalog.clock_timestamp()
    where attempt.state_hash = p_state_hash
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp()
    returning attempt.* into v_attempt;
  if v_attempt.state_hash is null then return null; end if;
  return pg_catalog.jsonb_build_object(
    'creator_user_id', v_attempt.creator_user_id,
    'code_verifier', v_attempt.code_verifier,
    'redirect_uri', v_attempt.redirect_uri,
    'completion_surface', v_attempt.completion_surface,
    'completion_web_origin', v_attempt.completion_web_origin,
    'expected_channel_id', v_attempt.expected_channel_id
  );
end;
$$;
revoke all on function public.claim_youtube_oauth_attempt(text)
  from public, anon, authenticated;
grant execute on function public.claim_youtube_oauth_attempt(text) to service_role;

create function public.create_youtube_campaign_post_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_code_verifier text,
  p_redirect_uri text,
  p_deal_id uuid
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_recent integer;
  v_expiry timestamptz;
  v_channel_id text;
  v_selected_channel_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null
      or p_code_verifier is null or p_code_verifier !~ '^[A-Za-z0-9_-]{43,128}$'
      or p_redirect_uri is null
      or p_redirect_uri !~ '^https://[^?#]+/functions/v1/youtube-connection/callback$'
      or p_deal_id is null then
    raise exception 'invalid_youtube_oauth_attempt' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710280006)
  );
  select pg_catalog.count(*)::integer, pg_catalog.max(connection.provider_account_id)
    into v_selected_channel_count, v_channel_id
    from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
      and selection.creator_user_id = deal.creator_user_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'youtube'::public.cosign_social_platform
    where deal.id = p_deal_id and deal.creator_user_id = p_creator_user_id
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      )
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'youtube'
    ;
  if v_selected_channel_count <> 1
      or v_channel_id is null or v_channel_id !~ '^[A-Za-z0-9_-]{1,64}$' then
    raise exception 'youtube_campaign_channel_required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.creator_accounts creator
    where creator.user_id = p_creator_user_id
  ) then
    raise exception 'youtube_creator_required' using errcode = '42501';
  end if;
  delete from cosign_private.youtube_oauth_attempts attempt
    where attempt.created_at < v_now - interval '24 hours';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.youtube_oauth_attempts attempt
    where attempt.creator_user_id = p_creator_user_id
      and attempt.created_at >= v_now - interval '1 hour';
  if v_recent >= 5 then
    raise exception 'youtube_oauth_rate_limited' using errcode = '54000';
  end if;
  v_expiry := v_now + interval '10 minutes';
  insert into cosign_private.youtube_oauth_attempts (
    state_hash, creator_user_id, code_verifier, redirect_uri,
    expected_channel_id, created_at, expires_at
  ) values (
    p_state_hash, p_creator_user_id, p_code_verifier, p_redirect_uri,
    v_channel_id, v_now, v_expiry
  );
  return v_expiry;
end;
$$;
revoke all on function public.create_youtube_campaign_post_oauth_attempt(
  text, uuid, text, text, uuid
) from public, anon, authenticated;
grant execute on function public.create_youtube_campaign_post_oauth_attempt(
  text, uuid, text, text, uuid
) to service_role;

create or replace function public.save_youtube_oauth_channel_selection(
  p_state_hash text,
  p_channel_options jsonb,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz,
  p_granted_scopes text[]
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_count integer;
  v_distinct_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_channel_options is null or pg_catalog.jsonb_typeof(p_channel_options) <> 'array'
      or p_encrypted_tokens is null or pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or pg_catalog.char_length(p_nonce) <> 16
      or p_access_expires_at is null or p_access_expires_at <= v_now
      or p_granted_scopes is null
      or p_granted_scopes @> array[
        'https://www.googleapis.com/auth/youtube.readonly',
        'https://www.googleapis.com/auth/yt-analytics.readonly'
      ]::text[] is not true
      or p_granted_scopes <@ array[
        'https://www.googleapis.com/auth/youtube.readonly',
        'https://www.googleapis.com/auth/yt-analytics.readonly'
      ]::text[] is not true then
    raise exception 'invalid_youtube_channel_selection' using errcode = '22023';
  end if;
  if pg_catalog.jsonb_array_length(p_channel_options) not between 2 and 200 then
    raise exception 'invalid_youtube_channel_selection' using errcode = '22023';
  end if;
  if exists (
    select 1 from pg_catalog.jsonb_array_elements(p_channel_options) as channel_option(value)
    where pg_catalog.jsonb_typeof(channel_option.value) is distinct from 'object'
      or channel_option.value ->> 'channel_id' !~ '^[A-Za-z0-9_-]{1,64}$'
      or pg_catalog.char_length(pg_catalog.btrim(channel_option.value ->> 'display_name')) not between 1 and 120
  ) then
    raise exception 'invalid_youtube_channel_selection' using errcode = '22023';
  end if;
  select pg_catalog.count(*)::integer,
         pg_catalog.count(distinct channel_option.value ->> 'channel_id')::integer
    into v_count, v_distinct_count
    from pg_catalog.jsonb_array_elements(p_channel_options) as channel_option(value);
  if v_count <> v_distinct_count then
    raise exception 'invalid_youtube_channel_selection' using errcode = '22023';
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'selecting_channel', code_verifier = null,
        claimed_at = v_now, channel_options = p_channel_options,
        pending_encrypted_tokens = p_encrypted_tokens, pending_nonce = p_nonce,
        pending_access_expires_at = p_access_expires_at,
        pending_granted_scopes = p_granted_scopes,
        selection_expires_at = v_now + interval '5 minutes'
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > v_now - interval '3 minutes';
  return found;
end;
$$;
revoke all on function public.save_youtube_oauth_channel_selection(
  text, jsonb, text, text, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.save_youtube_oauth_channel_selection(
  text, jsonb, text, text, timestamptz, text[]
) to service_role;

create or replace function public.get_youtube_oauth_channel_options(
  p_state_hash text, p_creator_user_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
begin
  if auth.uid() is distinct from p_creator_user_id then
    raise exception 'youtube_owner_required' using errcode = '42501';
  end if;
  select * into v_attempt from cosign_private.youtube_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id;
  if v_attempt.state_hash is null or v_attempt.status <> 'selecting_channel' then
    return null;
  end if;
  if v_attempt.selection_expires_at <= pg_catalog.clock_timestamp() then
    return pg_catalog.jsonb_build_object('status', 'expired');
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'ready', 'channels', v_attempt.channel_options
  );
end;
$$;
revoke all on function public.get_youtube_oauth_channel_options(text, uuid)
  from public, anon;
grant execute on function public.get_youtube_oauth_channel_options(text, uuid)
  to authenticated;

create or replace function public.get_youtube_oauth_channel_selection_material(
  p_state_hash text, p_creator_user_id uuid, p_channel_id text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
  v_channel jsonb;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  select * into v_attempt from cosign_private.youtube_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'selecting_channel'
      and attempt.selection_expires_at > pg_catalog.clock_timestamp();
  if v_attempt.state_hash is null then return null; end if;
  select channel_option.value into v_channel
    from pg_catalog.jsonb_array_elements(v_attempt.channel_options) as channel_option(value)
    where channel_option.value ->> 'channel_id' = p_channel_id;
  if v_channel is null then return null; end if;
  return pg_catalog.jsonb_build_object(
    'state_hash', v_attempt.state_hash,
    'creator_user_id', v_attempt.creator_user_id,
    'channel_id', v_channel ->> 'channel_id',
    'display_name', v_channel ->> 'display_name',
    'encrypted_tokens', v_attempt.pending_encrypted_tokens,
    'nonce', v_attempt.pending_nonce,
    'access_expires_at', v_attempt.pending_access_expires_at,
    'granted_scopes', v_attempt.pending_granted_scopes
  );
end;
$$;
revoke all on function public.get_youtube_oauth_channel_selection_material(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.get_youtube_oauth_channel_selection_material(text, uuid, text)
  to service_role;

create or replace function public.cancel_youtube_oauth_channel_selection(
  p_state_hash text, p_creator_user_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  select * into v_attempt from cosign_private.youtube_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'selecting_channel'
    for update;
  if v_attempt.state_hash is null then
    return pg_catalog.jsonb_build_object('ok', false);
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'cancelled',
        expected_channel_id = null,
        channel_options = null, pending_encrypted_tokens = null, pending_nonce = null,
        pending_access_expires_at = null, pending_granted_scopes = null,
        selection_expires_at = null
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'selecting_channel';
  return pg_catalog.jsonb_build_object(
    'ok', true,
    'state_hash', v_attempt.state_hash,
    'creator_user_id', v_attempt.creator_user_id,
    'encrypted_tokens', v_attempt.pending_encrypted_tokens,
    'nonce', v_attempt.pending_nonce
  );
end;
$$;
revoke all on function public.cancel_youtube_oauth_channel_selection(text, uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_youtube_oauth_channel_selection(text, uuid)
  to service_role;

create or replace function public.fail_youtube_oauth_attempt(
  p_state_hash text, p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'failed', failure_code = p_failure_code,
        expected_channel_id = null,
        channel_options = null, pending_encrypted_tokens = null, pending_nonce = null,
        pending_access_expires_at = null, pending_granted_scopes = null,
        selection_expires_at = null
    where attempt.state_hash = p_state_hash
      and attempt.status in ('pending', 'processing', 'selecting_channel')
      and p_failure_code in (
        'provider_denied', 'token_exchange_failed', 'identity_unavailable',
        'scope_unavailable', 'connection_store_failed'
      );
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.fail_youtube_oauth_attempt(text, text)
  from public, anon, authenticated;
grant execute on function public.fail_youtube_oauth_attempt(text, text) to service_role;

create or replace function public.cancel_youtube_oauth_attempt(
  p_state_hash text, p_creator_user_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'cancelled',
        expected_channel_id = null,
        channel_options = null, pending_encrypted_tokens = null, pending_nonce = null,
        pending_access_expires_at = null, pending_granted_scopes = null,
        selection_expires_at = null
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp();
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.cancel_youtube_oauth_attempt(text, uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_youtube_oauth_attempt(text, uuid)
  to service_role;

create or replace function public.store_youtube_oauth_connection(
  p_state_hash text,
  p_channel_id text,
  p_display_name text,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz,
  p_granted_scopes text[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
  v_connection public.creator_social_connections%rowtype;
  v_channel_matches boolean;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_channel_id is null or p_channel_id !~ '^[A-Za-z0-9_-]{1,64}$'
      or p_display_name is null or pg_catalog.char_length(pg_catalog.btrim(p_display_name)) not between 1 and 120
      or p_encrypted_tokens is null or pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or pg_catalog.char_length(p_nonce) <> 16
      or p_access_expires_at <= v_now
      or p_granted_scopes is null
      or p_granted_scopes @> array[
        'https://www.googleapis.com/auth/youtube.readonly',
        'https://www.googleapis.com/auth/yt-analytics.readonly'
      ]::text[] is not true
      or p_granted_scopes <@ array[
        'https://www.googleapis.com/auth/youtube.readonly',
        'https://www.googleapis.com/auth/yt-analytics.readonly'
      ]::text[] is not true then
    raise exception 'invalid_youtube_connection' using errcode = '22023';
  end if;
  select * into v_attempt from cosign_private.youtube_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status in ('processing', 'selecting_channel')
    for update;
  if v_attempt.state_hash is null
      or (v_attempt.status = 'processing'
        and v_attempt.claimed_at <= v_now - interval '3 minutes')
      or (v_attempt.status = 'selecting_channel'
        and v_attempt.selection_expires_at <= v_now) then
    raise exception 'youtube_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  if v_attempt.status = 'selecting_channel' then
    select exists (
      select 1 from pg_catalog.jsonb_array_elements(v_attempt.channel_options) as channel_option(value)
      where channel_option.value ->> 'channel_id' = p_channel_id
        and channel_option.value ->> 'display_name' = p_display_name
    ) into v_channel_matches;
    if not v_channel_matches then
      raise exception 'youtube_channel_not_selected' using errcode = '42501';
    end if;
  end if;
  if v_attempt.expected_channel_id is not null
      and v_attempt.expected_channel_id <> p_channel_id then
    raise exception 'youtube_campaign_channel_mismatch' using errcode = '42501';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.platform = 'youtube'
      and connection.provider_account_id = p_channel_id
    for update;
  if v_connection.id is not null then
    if v_connection.creator_user_id <> v_attempt.creator_user_id then
      raise exception 'youtube_identity_already_claimed' using errcode = '23505';
    end if;
    update public.creator_social_connections connection
      set display_handle = p_display_name,
          state = 'connected',
          ownership_verified_at = v_now,
          last_synced_at = v_now,
          disconnected_at = null
      where connection.id = v_connection.id
      returning connection.* into v_connection;
  else
    insert into public.creator_social_connections (
      creator_user_id, platform, provider_account_id, display_handle,
      state, ownership_verified_at, last_synced_at
    ) values (
      v_attempt.creator_user_id, 'youtube', p_channel_id, p_display_name,
      'connected', v_now, v_now
    ) returning * into v_connection;
  end if;
  insert into cosign_private.youtube_connection_credentials (
    connection_id, creator_user_id, channel_id, encrypted_tokens, nonce,
    access_expires_at, granted_scopes
  ) values (
    v_connection.id, v_attempt.creator_user_id, p_channel_id,
    p_encrypted_tokens, p_nonce, p_access_expires_at, p_granted_scopes
  ) on conflict (connection_id) do update set
    creator_user_id = excluded.creator_user_id,
    channel_id = excluded.channel_id,
    encrypted_tokens = excluded.encrypted_tokens,
    nonce = excluded.nonce,
    access_expires_at = excluded.access_expires_at,
    granted_scopes = excluded.granted_scopes;
  insert into cosign_private.youtube_performance_sync_state (
    connection_id, creator_user_id
  ) values (v_connection.id, v_attempt.creator_user_id)
  on conflict (connection_id) do update set creator_user_id = excluded.creator_user_id;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'completed', connection_id = v_connection.id,
        completed_at = v_now, code_verifier = null,
        expected_channel_id = null,
        channel_options = null, pending_encrypted_tokens = null, pending_nonce = null,
        pending_access_expires_at = null, pending_granted_scopes = null,
        selection_expires_at = null
    where attempt.state_hash = p_state_hash;
  return pg_catalog.jsonb_build_object(
    'id', v_connection.id,
    'platform', v_connection.platform,
    'provider_account_id', v_connection.provider_account_id,
    'display_handle', v_connection.display_handle,
    'state', v_connection.state,
    'ownership_verified_at', v_connection.ownership_verified_at
  );
end;
$$;
revoke all on function public.store_youtube_oauth_connection(
  text, text, text, text, text, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_youtube_oauth_connection(
  text, text, text, text, text, timestamptz, text[]
) to service_role;

comment on column cosign_private.youtube_oauth_attempts.channel_options is
  'Short-lived owner-scoped YouTube channels returned by Google; no OAuth token is included.';
comment on column cosign_private.youtube_oauth_attempts.pending_encrypted_tokens is
  'Short-lived AES-GCM encrypted OAuth bundle, authenticated to owner and attempt hash until explicit channel selection.';
comment on column cosign_private.youtube_oauth_attempts.expected_channel_id is
  'Server-derived YouTube channel expected for a campaign post-access OAuth attempt; cleared on completion, failure, or cancellation.';

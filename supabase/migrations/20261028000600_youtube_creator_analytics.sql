-- Owner-consented YouTube channel identity and Analytics API snapshots.
-- OAuth material and raw observations stay in the private schema. All writes
-- are service-role RPCs; Creator reads are owner-fenced and return no tokens.

create table cosign_private.youtube_oauth_attempts (
  state_hash text primary key check (state_hash ~ '^[0-9a-f]{64}$'),
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  code_verifier text check (code_verifier is null or code_verifier ~ '^[A-Za-z0-9_-]{43,128}$'),
  redirect_uri text not null check (
    redirect_uri ~ '^https://[^?#]+/functions/v1/youtube-connection/callback$'
  ),
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'completed', 'failed', 'cancelled')),
  connection_id uuid,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  completed_at timestamptz,
  failure_code text check (failure_code is null or failure_code in (
    'provider_denied', 'token_exchange_failed', 'identity_unavailable',
    'scope_unavailable', 'connection_store_failed'
  )),
  constraint youtube_oauth_attempt_expiry_order check (expires_at > created_at),
  constraint youtube_oauth_attempt_claim_order check (
    status not in ('processing', 'completed') or claimed_at is not null
  ),
  constraint youtube_oauth_attempt_completion_order check (
    (status = 'completed') = (completed_at is not null)
  )
);
create index youtube_oauth_attempt_owner_recent_idx
  on cosign_private.youtube_oauth_attempts (creator_user_id, created_at desc);
alter table cosign_private.youtube_oauth_attempts enable row level security;
revoke all on cosign_private.youtube_oauth_attempts
  from public, anon, authenticated, service_role;

create table cosign_private.youtube_connection_credentials (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  channel_id text not null check (channel_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  encrypted_tokens text not null check (char_length(encrypted_tokens) between 16 and 16384),
  nonce text not null check (char_length(nonce) = 16),
  access_expires_at timestamptz not null,
  granted_scopes text[] not null check (
    granted_scopes @> array[
      'https://www.googleapis.com/auth/youtube.readonly',
      'https://www.googleapis.com/auth/yt-analytics.readonly'
    ]::text[]
    and granted_scopes <@ array[
      'https://www.googleapis.com/auth/youtube.readonly',
      'https://www.googleapis.com/auth/yt-analytics.readonly'
    ]::text[]
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint youtube_credentials_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create unique index youtube_credentials_channel_idx
  on cosign_private.youtube_connection_credentials (channel_id);
alter table cosign_private.youtube_connection_credentials enable row level security;
revoke all on cosign_private.youtube_connection_credentials
  from public, anon, authenticated, service_role;
create trigger youtube_credentials_updated_at
  before update on cosign_private.youtube_connection_credentials
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.youtube_performance_sync_state (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  last_attempt_at timestamptz,
  last_success_at timestamptz,
  state text not null default 'never_synced'
    check (state in ('never_synced', 'syncing', 'ready', 'unavailable')),
  failure_code text check (failure_code is null or failure_code in (
    'provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error'
  )),
  constraint youtube_sync_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.youtube_performance_sync_state enable row level security;
revoke all on cosign_private.youtube_performance_sync_state
  from public, anon, authenticated, service_role;

create table cosign_private.youtube_performance_snapshots (
  id bigint generated always as identity primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  connection_id uuid not null,
  provider text not null default 'youtube' check (provider = 'youtube'),
  channel_id text not null check (channel_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  video_id text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  reporting_period text not null default '28d' check (reporting_period = '28d'),
  period_start date not null,
  period_end date not null,
  view_count bigint not null check (view_count >= 0),
  like_count bigint not null check (like_count >= 0),
  comment_count bigint not null check (comment_count >= 0),
  share_count bigint not null check (share_count >= 0),
  estimated_minutes_watched bigint not null check (estimated_minutes_watched >= 0),
  retrieved_at timestamptz not null default now(),
  verified boolean not null default true check (verified),
  constraint youtube_snapshot_period_order check (period_end >= period_start),
  constraint youtube_snapshot_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade,
  constraint youtube_snapshot_unique_observation
    unique (connection_id, video_id, period_start, period_end)
);
create index youtube_performance_snapshots_owner_recent_idx
  on cosign_private.youtube_performance_snapshots
    (creator_user_id, connection_id, period_end desc, retrieved_at desc);
alter table cosign_private.youtube_performance_snapshots enable row level security;
revoke all on cosign_private.youtube_performance_snapshots
  from public, anon, authenticated, service_role;

create or replace function public.create_youtube_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_code_verifier text,
  p_redirect_uri text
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
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null
      or p_code_verifier is null or p_code_verifier !~ '^[A-Za-z0-9_-]{43,128}$'
      or p_redirect_uri is null
      or p_redirect_uri !~ '^https://[^?#]+/functions/v1/youtube-connection/callback$' then
    raise exception 'invalid_youtube_oauth_attempt' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710280006)
  );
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
    created_at, expires_at
  ) values (
    p_state_hash, p_creator_user_id, p_code_verifier, p_redirect_uri,
    v_now, v_expiry
  );
  return v_expiry;
end;
$$;
revoke all on function public.create_youtube_oauth_attempt(text, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.create_youtube_oauth_attempt(text, uuid, text, text)
  to service_role;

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
    'redirect_uri', v_attempt.redirect_uri
  );
end;
$$;
revoke all on function public.claim_youtube_oauth_attempt(text)
  from public, anon, authenticated;
grant execute on function public.claim_youtube_oauth_attempt(text) to service_role;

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
    set status = 'failed', failure_code = p_failure_code
    where attempt.state_hash = p_state_hash
      and attempt.status in ('pending', 'processing')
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
grant execute on function public.fail_youtube_oauth_attempt(text, text)
  to service_role;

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
    set status = 'cancelled'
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
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_channel_id is null or p_channel_id !~ '^[A-Za-z0-9_-]{1,64}$'
      or p_display_name is null or char_length(btrim(p_display_name)) not between 1 and 120
      or p_encrypted_tokens is null or char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or char_length(p_nonce) <> 16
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
      and attempt.status = 'processing'
      and attempt.claimed_at > v_now - interval '3 minutes'
    for update;
  if v_attempt.state_hash is null then
    raise exception 'youtube_oauth_attempt_unavailable' using errcode = '42501';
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
        completed_at = v_now, code_verifier = null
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

create or replace function public.get_youtube_oauth_completion(
  p_state_hash text, p_creator_user_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is distinct from p_creator_user_id then
    raise exception 'youtube_owner_required' using errcode = '42501';
  end if;
  return (
    select pg_catalog.jsonb_build_object(
      'id', connection.id,
      'platform', connection.platform,
      'display_handle', connection.display_handle,
      'state', connection.state,
      'ownership_verified_at', connection.ownership_verified_at
    )
    from cosign_private.youtube_oauth_attempts attempt
    join public.creator_social_connections connection
      on connection.id = attempt.connection_id
     and connection.creator_user_id = attempt.creator_user_id
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'completed'
      and attempt.completed_at > pg_catalog.clock_timestamp() - interval '15 minutes'
  );
end;
$$;
revoke all on function public.get_youtube_oauth_completion(text, uuid)
  from public, anon;
grant execute on function public.get_youtube_oauth_completion(text, uuid)
  to authenticated;

create or replace function public.begin_youtube_performance_sync(
  p_creator_user_id uuid, p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.youtube_connection_credentials%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    for update;
  if v_connection.id is null then
    return pg_catalog.jsonb_build_object('status', 'connection_unavailable');
  end if;
  select * into v_credentials from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id;
  if v_credentials.connection_id is null then
    return pg_catalog.jsonb_build_object('status', 'connection_unavailable');
  end if;
  if not (v_credentials.granted_scopes @> array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ]::text[]) then
    return pg_catalog.jsonb_build_object('status', 'permission_required');
  end if;
  update cosign_private.youtube_performance_sync_state sync_state
    set state = 'syncing', failure_code = null, last_attempt_at = pg_catalog.clock_timestamp()
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  return pg_catalog.jsonb_build_object(
    'status', 'ready', 'channel_id', v_credentials.channel_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at,
    'granted_scopes', v_credentials.granted_scopes
  );
end;
$$;
revoke all on function public.begin_youtube_performance_sync(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_youtube_performance_sync(uuid, uuid)
  to service_role;

create or replace function public.refresh_youtube_performance_credentials(
  p_creator_user_id uuid, p_connection_id uuid,
  p_encrypted_tokens text, p_nonce text, p_access_expires_at timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_connection_credentials credentials
    set encrypted_tokens = p_encrypted_tokens, nonce = p_nonce,
        access_expires_at = p_access_expires_at
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and p_access_expires_at > pg_catalog.clock_timestamp()
      and char_length(p_encrypted_tokens) between 16 and 16384
      and char_length(p_nonce) = 16;
  get diagnostics v_count = row_count;
  return v_count = 1;
end;
$$;
revoke all on function public.refresh_youtube_performance_credentials(uuid, uuid, text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.refresh_youtube_performance_credentials(uuid, uuid, text, text, timestamptz)
  to service_role;

create or replace function public.record_youtube_performance_snapshot(
  p_creator_user_id uuid, p_connection_id uuid, p_channel_id text,
  p_period_start date, p_period_end date, p_rows jsonb
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start
      or p_period_end > current_date - 1
      or p_period_start < p_period_end - 27
      or p_rows is null or pg_catalog.jsonb_typeof(p_rows) <> 'array'
      or pg_catalog.jsonb_array_length(p_rows) > 200 then
    raise exception 'invalid_youtube_snapshot' using errcode = '22023';
  end if;
  if not exists (
    select 1 from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.channel_id = p_channel_id
  ) then
    raise exception 'youtube_connection_unavailable' using errcode = '42501';
  end if;
  delete from cosign_private.youtube_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  insert into cosign_private.youtube_performance_snapshots (
    creator_user_id, connection_id, channel_id, video_id,
    period_start, period_end, view_count, like_count, comment_count,
    share_count, estimated_minutes_watched, retrieved_at
  )
  select p_creator_user_id, p_connection_id, p_channel_id, rows.video_id,
    p_period_start, p_period_end, rows.view_count, rows.like_count,
    rows.comment_count, rows.share_count, rows.estimated_minutes_watched,
    pg_catalog.clock_timestamp()
  from pg_catalog.jsonb_to_recordset(p_rows) as rows(
    video_id text, view_count bigint, like_count bigint,
    comment_count bigint, share_count bigint,
    estimated_minutes_watched bigint
  )
  where rows.video_id ~ '^[A-Za-z0-9_-]{11}$'
    and rows.view_count >= 0 and rows.like_count >= 0
    and rows.comment_count >= 0 and rows.share_count >= 0
    and rows.estimated_minutes_watched >= 0;
  get diagnostics v_count = row_count;
  if v_count <> pg_catalog.jsonb_array_length(p_rows) then
    raise exception 'invalid_youtube_snapshot_rows' using errcode = '22023';
  end if;
  update cosign_private.youtube_performance_sync_state sync_state
    set state = 'ready', failure_code = null,
        last_success_at = pg_catalog.clock_timestamp()
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  update public.creator_social_connections connection
    set last_synced_at = pg_catalog.clock_timestamp()
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube';
  return v_count;
end;
$$;
revoke all on function public.record_youtube_performance_snapshot(uuid, uuid, text, date, date, jsonb)
  from public, anon, authenticated;
grant execute on function public.record_youtube_performance_snapshot(uuid, uuid, text, date, date, jsonb)
  to service_role;

create or replace function public.fail_youtube_performance_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_performance_sync_state sync_state
    set state = 'unavailable', failure_code = p_failure_code
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id
      and p_failure_code in ('provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error');
  get diagnostics v_count = row_count;
  if p_failure_code = 'permission_revoked' then
    update public.creator_social_connections connection
      set state = 'permission_limited'
      where connection.id = p_connection_id
        and connection.creator_user_id = p_creator_user_id
        and connection.platform = 'youtube';
  end if;
  return v_count = 1;
end;
$$;
revoke all on function public.fail_youtube_performance_sync(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.fail_youtube_performance_sync(uuid, uuid, text)
  to service_role;

create or replace function public.get_my_youtube_performance()
returns table (
  connection_id uuid, platform text, display_handle text,
  connection_state text, last_synced_at timestamptz,
  sync_state text, failure_code text, last_success_at timestamptz,
  video_id text, video_url text, reporting_period text,
  period_start date, period_end date, view_count bigint,
  like_count bigint, comment_count bigint, share_count bigint,
  estimated_minutes_watched bigint, retrieved_at timestamptz, verified boolean
)
language sql stable security definer set search_path = ''
as $$
  select connection.id, connection.platform::text, connection.display_handle,
    connection.state::text, connection.last_synced_at,
    coalesce(sync_state.state, 'never_synced'), sync_state.failure_code,
    sync_state.last_success_at, snapshot.video_id,
    case when snapshot.video_id is null then null
      else 'https://www.youtube.com/watch?v=' || snapshot.video_id end,
    snapshot.reporting_period, snapshot.period_start, snapshot.period_end,
    snapshot.view_count, snapshot.like_count, snapshot.comment_count,
    snapshot.share_count, snapshot.estimated_minutes_watched,
    snapshot.retrieved_at, snapshot.verified
  from public.creator_social_connections connection
  left join cosign_private.youtube_performance_sync_state sync_state
    on sync_state.connection_id = connection.id
   and sync_state.creator_user_id = connection.creator_user_id
  left join cosign_private.youtube_performance_snapshots snapshot
    on snapshot.connection_id = connection.id
   and snapshot.creator_user_id = connection.creator_user_id
  where connection.creator_user_id = auth.uid()
    and connection.platform = 'youtube'
    and connection.state not in ('disconnected', 'revoked')
  order by connection.display_handle, snapshot.view_count desc nulls last;
$$;
revoke all on function public.get_my_youtube_performance() from public, anon;
grant execute on function public.get_my_youtube_performance() to authenticated;

create or replace function public.get_youtube_disconnect_material(
  p_creator_user_id uuid, p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  return (
    select pg_catalog.jsonb_build_object(
      'channel_id', credentials.channel_id,
      'encrypted_tokens', credentials.encrypted_tokens,
      'nonce', credentials.nonce,
      'access_expires_at', credentials.access_expires_at
    )
    from cosign_private.youtube_connection_credentials credentials
    join public.creator_social_connections connection
      on connection.id = credentials.connection_id
     and connection.creator_user_id = credentials.creator_user_id
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube'
      and connection.state not in ('disconnected', 'revoked')
  );
end;
$$;
revoke all on function public.get_youtube_disconnect_material(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_youtube_disconnect_material(uuid, uuid)
  to service_role;

create or replace function public.finish_youtube_disconnect(
  p_creator_user_id uuid, p_connection_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  delete from cosign_private.youtube_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  delete from cosign_private.youtube_performance_sync_state sync_state
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  delete from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id;
  update public.creator_social_connections connection
    set state = 'disconnected', disconnected_at = pg_catalog.clock_timestamp()
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube'
      and connection.state not in ('disconnected', 'revoked');
  get diagnostics v_count = row_count;
  return v_count = 1;
end;
$$;
revoke all on function public.finish_youtube_disconnect(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.finish_youtube_disconnect(uuid, uuid)
  to service_role;

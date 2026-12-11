-- Owner-consented, provider-sourced Creator performance snapshots.
-- TikTok video.list is the first supported source. No client writes metrics.
-- Disconnecting TikTok deletes the provider snapshots and sync state.

alter table cosign_private.tiktok_oauth_attempts
  add column requested_scopes text[] not null default array['user.info.basic']::text[];
alter table cosign_private.tiktok_oauth_attempts
  add constraint tiktok_oauth_attempt_scopes_valid check (
    requested_scopes @> array['user.info.basic']::text[]
    and requested_scopes <@ array['user.info.basic', 'video.list']::text[]
  );

create or replace function public.create_tiktok_performance_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_completion_surface text
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_expiry timestamptz;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  v_expiry := public.create_tiktok_oauth_attempt(
    p_state_hash, p_creator_user_id, p_completion_surface
  );
  update cosign_private.tiktok_oauth_attempts attempt
    set requested_scopes = array['user.info.basic', 'video.list']::text[]
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'pending';
  if not found then
    raise exception 'tiktok_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  return v_expiry;
end;
$$;
revoke all on function public.create_tiktok_performance_oauth_attempt(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.create_tiktok_performance_oauth_attempt(text, uuid, text)
  to service_role;

create or replace function public.get_tiktok_oauth_attempt_scopes(p_state_hash text)
returns text[]
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  return (
    select attempt.requested_scopes
    from cosign_private.tiktok_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > pg_catalog.clock_timestamp() - interval '3 minutes'
  );
end;
$$;
revoke all on function public.get_tiktok_oauth_attempt_scopes(text)
  from public, anon, authenticated;
grant execute on function public.get_tiktok_oauth_attempt_scopes(text)
  to service_role;

alter function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) rename to store_tiktok_oauth_connection_identity_only;
revoke all on function public.store_tiktok_oauth_connection_identity_only(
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
declare
  v_connection jsonb;
  v_connection_id uuid;
  v_owner_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_granted_scopes is null
      or not (p_granted_scopes @> array['user.info.basic']::text[])
      or not (p_granted_scopes <@ array['user.info.basic', 'video.list']::text[]) then
    raise exception 'invalid_tiktok_provider_scopes' using errcode = '22023';
  end if;
  select attempt.creator_user_id into v_owner_id
    from cosign_private.tiktok_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > pg_catalog.clock_timestamp() - interval '3 minutes';
  if v_owner_id is null then
    raise exception 'tiktok_oauth_attempt_unavailable' using errcode = '42501';
  end if;

  -- The legacy identity writer remains responsible for the established
  -- owner-binding, duplicate-account, attempt-consumption, and audit checks.
  -- This wrapper runs in the same transaction and persists the actual scopes.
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

alter function public.replace_tiktok_disconnect_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) rename to replace_tiktok_disconnect_credentials_identity_only;
revoke all on function public.replace_tiktok_disconnect_credentials_identity_only(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated, service_role;

create function public.replace_tiktok_disconnect_credentials(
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
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_granted_scopes is null
      or not (p_granted_scopes @> array['user.info.basic']::text[])
      or not (p_granted_scopes <@ array['user.info.basic', 'video.list']::text[]) then
    raise exception 'invalid_tiktok_provider_scopes' using errcode = '22023';
  end if;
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

create table cosign_private.creator_performance_sync_state (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  last_attempt_at timestamptz,
  last_success_at timestamptz,
  state text not null default 'never_synced'
    check (state in ('never_synced', 'syncing', 'ready', 'unavailable')),
  failure_code text check (failure_code is null or failure_code in (
    'provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error'
  )),
  constraint creator_performance_sync_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.creator_performance_sync_state enable row level security;
revoke all on cosign_private.creator_performance_sync_state
  from public, anon, authenticated, service_role;

create table cosign_private.creator_performance_snapshots (
  id bigint generated always as identity primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  connection_id uuid not null,
  provider text not null check (provider = 'tiktok'),
  provider_account_id text not null check (char_length(provider_account_id) between 1 and 256),
  content_id text not null check (content_id ~ '^[0-9]{1,32}$'),
  content_url text not null check (content_url ~ '^https://www[.]tiktok[.]com/'),
  content_created_at timestamptz not null,
  reporting_period text not null default 'lifetime_snapshot'
    check (reporting_period = 'lifetime_snapshot'),
  period_start_at timestamptz not null,
  period_end_at timestamptz not null,
  view_count bigint not null check (view_count >= 0),
  like_count bigint not null check (like_count >= 0),
  comment_count bigint not null check (comment_count >= 0),
  share_count bigint not null check (share_count >= 0),
  provider_returned_at timestamptz,
  retrieved_at timestamptz not null,
  granted_scopes text[] not null check (granted_scopes @> array['video.list']::text[]),
  verified boolean not null default true check (verified),
  constraint creator_performance_snapshot_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade,
  constraint creator_performance_snapshot_period_check
    check (period_start_at = content_created_at and period_end_at = retrieved_at),
  constraint creator_performance_snapshot_content_unique
    unique (connection_id, content_id)
);
create index creator_performance_snapshots_owner_recent_idx
  on cosign_private.creator_performance_snapshots (creator_user_id, retrieved_at desc);
alter table cosign_private.creator_performance_snapshots enable row level security;
revoke all on cosign_private.creator_performance_snapshots
  from public, anon, authenticated, service_role;

create or replace function public.begin_tiktok_performance_sync(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.tiktok_connection_credentials%rowtype;
  v_sync cosign_private.creator_performance_sync_state%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_performance_sync' using errcode = '22023';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    for update;
  if not found then return pg_catalog.jsonb_build_object('status', 'connection_unavailable'); end if;
  select * into v_credentials from cosign_private.tiktok_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and not credentials.revocation_pending;
  if not found then return pg_catalog.jsonb_build_object('status', 'connection_unavailable'); end if;
  if not (v_credentials.granted_scopes @> array['video.list']::text[]) then
    return pg_catalog.jsonb_build_object('status', 'permission_required');
  end if;
  select * into v_sync from cosign_private.creator_performance_sync_state state
    where state.connection_id = p_connection_id for update;
  if found and v_sync.last_attempt_at > v_now - interval '30 seconds' then
    return pg_catalog.jsonb_build_object('status', 'rate_limited');
  end if;
  insert into cosign_private.creator_performance_sync_state (
    connection_id, creator_user_id, last_attempt_at, state, failure_code
  ) values (
    p_connection_id, p_creator_user_id, v_now, 'syncing', null
  ) on conflict (connection_id) do update set
    last_attempt_at = excluded.last_attempt_at,
    state = 'syncing',
    failure_code = null;
  return pg_catalog.jsonb_build_object(
    'status', 'ready',
    'connection_id', v_connection.id,
    'provider_account_id', v_connection.provider_account_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at,
    'refresh_expires_at', v_credentials.refresh_expires_at,
    'granted_scopes', v_credentials.granted_scopes
  );
end;
$$;
revoke all on function public.begin_tiktok_performance_sync(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_tiktok_performance_sync(uuid, uuid)
  to service_role;

create or replace function public.refresh_tiktok_performance_credentials(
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
  v_updated integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null
      or p_encrypted_tokens is null or char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or char_length(p_nonce) <> 16
      or p_access_expires_at <= pg_catalog.clock_timestamp()
      or p_refresh_expires_at < p_access_expires_at
      or p_granted_scopes is null
      or not (p_granted_scopes @> array['user.info.basic', 'video.list']::text[])
      or not (p_granted_scopes <@ array['user.info.basic', 'video.list']::text[]) then
    raise exception 'invalid_performance_credentials' using errcode = '22023';
  end if;
  update cosign_private.tiktok_connection_credentials credentials
    set encrypted_tokens = p_encrypted_tokens,
        nonce = p_nonce,
        access_expires_at = p_access_expires_at,
        refresh_expires_at = p_refresh_expires_at,
        granted_scopes = p_granted_scopes
    from public.creator_social_connections connection
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and not credentials.revocation_pending
      and connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
      and connection.state in ('connected', 'healthy', 'permission_limited');
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;
revoke all on function public.refresh_tiktok_performance_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.refresh_tiktok_performance_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) to service_role;

create or replace function public.record_tiktok_performance_snapshot(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_provider_account_id text,
  p_granted_scopes text[],
  p_videos jsonb
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null
      or p_provider_account_id is null or char_length(p_provider_account_id) not between 1 and 256
      or p_granted_scopes is null
      or not (p_granted_scopes @> array['user.info.basic', 'video.list']::text[])
      or not (p_granted_scopes <@ array['user.info.basic', 'video.list']::text[]) then
    raise exception 'invalid_performance_snapshot' using errcode = '22023';
  end if;
  if pg_catalog.jsonb_typeof(p_videos) is distinct from 'array' then
    raise exception 'invalid_performance_snapshot' using errcode = '22023';
  end if;
  if pg_catalog.jsonb_array_length(p_videos) > 100 then
    raise exception 'invalid_performance_snapshot' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.creator_social_connections connection
      join cosign_private.tiktok_connection_credentials credentials
        on credentials.connection_id = connection.id
       and credentials.creator_user_id = connection.creator_user_id
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
      and connection.provider_account_id = p_provider_account_id
      and connection.state in ('connected', 'healthy', 'permission_limited')
      and not credentials.revocation_pending
      and credentials.granted_scopes @> array['video.list']::text[]
  ) then
    raise exception 'performance_connection_unavailable' using errcode = '42501';
  end if;
  if exists (
    select 1 from pg_catalog.jsonb_to_recordset(p_videos) as video(
      content_id text, content_url text, content_created_at timestamptz,
      view_count bigint, like_count bigint, comment_count bigint, share_count bigint
    )
    where video.content_id is null or video.content_id !~ '^[0-9]{1,32}$'
      or video.content_url is null or video.content_url !~ '^https://www[.]tiktok[.]com/'
      or video.content_created_at is null or video.content_created_at > v_now
      or video.view_count is null or video.view_count < 0
      or video.like_count is null or video.like_count < 0
      or video.comment_count is null or video.comment_count < 0
      or video.share_count is null or video.share_count < 0
  ) then
    raise exception 'invalid_performance_snapshot' using errcode = '22023';
  end if;
  if (select count(*) from pg_catalog.jsonb_to_recordset(p_videos) as video(content_id text))
      <> (select count(distinct video.content_id) from pg_catalog.jsonb_to_recordset(p_videos) as video(content_id text)) then
    raise exception 'duplicate_performance_content' using errcode = '22023';
  end if;
  delete from cosign_private.creator_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  insert into cosign_private.creator_performance_snapshots (
    creator_user_id, connection_id, provider, provider_account_id,
    content_id, content_url, content_created_at, period_start_at, period_end_at,
    view_count, like_count, comment_count, share_count,
    retrieved_at, granted_scopes, verified
  )
  select p_creator_user_id, p_connection_id, 'tiktok', p_provider_account_id,
    video.content_id, video.content_url, video.content_created_at,
    video.content_created_at, v_now,
    video.view_count, video.like_count, video.comment_count, video.share_count,
    v_now, p_granted_scopes, true
  from pg_catalog.jsonb_to_recordset(p_videos) as video(
    content_id text, content_url text, content_created_at timestamptz,
    view_count bigint, like_count bigint, comment_count bigint, share_count bigint
  );
  get diagnostics v_count = row_count;
  insert into cosign_private.creator_performance_sync_state (
    connection_id, creator_user_id, last_attempt_at, last_success_at, state, failure_code
  ) values (
    p_connection_id, p_creator_user_id, v_now, v_now, 'ready', null
  ) on conflict (connection_id) do update set
    last_success_at = excluded.last_success_at,
    state = 'ready', failure_code = null;
  return v_count;
end;
$$;
revoke all on function public.record_tiktok_performance_snapshot(uuid, uuid, text, text[], jsonb)
  from public, anon, authenticated;
grant execute on function public.record_tiktok_performance_snapshot(uuid, uuid, text, text[], jsonb)
  to service_role;

create or replace function public.fail_tiktok_performance_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_updated integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_failure_code is null or p_failure_code not in (
    'provider_unavailable', 'permission_revoked', 'token_expired', 'provider_error'
  ) then
    raise exception 'invalid_performance_failure' using errcode = '22023';
  end if;
  update cosign_private.creator_performance_sync_state state
    set state = 'unavailable', failure_code = p_failure_code
    where state.connection_id = p_connection_id
      and state.creator_user_id = p_creator_user_id;
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;
revoke all on function public.fail_tiktok_performance_sync(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.fail_tiktok_performance_sync(uuid, uuid, text)
  to service_role;

create or replace function public.get_my_creator_performance()
returns table (
  connection_id uuid,
  platform text,
  provider_display_name text,
  connection_state text,
  has_video_list_scope boolean,
  last_success_at timestamptz,
  sync_state text,
  failure_code text,
  content_id text,
  content_url text,
  content_created_at timestamptz,
  reporting_period text,
  period_start_at timestamptz,
  period_end_at timestamptz,
  view_count bigint,
  like_count bigint,
  comment_count bigint,
  share_count bigint,
  retrieved_at timestamptz,
  verified boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then raise exception 'auth_required' using errcode = '28000'; end if;
  return query
  select connection.id, connection.platform::text,
    connection.provider_display_name, connection.state::text,
    coalesce(credentials.granted_scopes @> array['video.list']::text[], false),
    sync.last_success_at, coalesce(sync.state, 'never_synced'), sync.failure_code,
    snapshot.content_id, snapshot.content_url, snapshot.content_created_at,
    snapshot.reporting_period, snapshot.period_start_at, snapshot.period_end_at,
    snapshot.view_count, snapshot.like_count, snapshot.comment_count, snapshot.share_count,
    snapshot.retrieved_at, snapshot.verified
  from public.creator_social_connections connection
  left join cosign_private.tiktok_connection_credentials credentials
    on credentials.connection_id = connection.id
   and credentials.creator_user_id = v_actor
   and not credentials.revocation_pending
  left join cosign_private.creator_performance_sync_state sync
    on sync.connection_id = connection.id and sync.creator_user_id = v_actor
  left join cosign_private.creator_performance_snapshots snapshot
    on snapshot.connection_id = connection.id and snapshot.creator_user_id = v_actor
  where connection.creator_user_id = v_actor
    and connection.platform = 'tiktok'
    and connection.state in ('connected', 'healthy', 'permission_limited')
  order by connection.updated_at desc, snapshot.content_created_at desc nulls last;
end;
$$;
revoke all on function public.get_my_creator_performance()
  from public, anon;
grant execute on function public.get_my_creator_performance()
  to authenticated;

create function cosign_private.purge_creator_performance_on_disconnect()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.platform = 'tiktok' and old.state not in ('disconnected', 'revoked')
      and new.state in ('disconnected', 'revoked') then
    delete from cosign_private.creator_performance_snapshots snapshot
      where snapshot.connection_id = new.id
        and snapshot.creator_user_id = new.creator_user_id;
    delete from cosign_private.creator_performance_sync_state state
      where state.connection_id = new.id
        and state.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.purge_creator_performance_on_disconnect()
  from public, anon, authenticated, service_role;
create trigger creator_performance_purge_on_disconnect
  after update of state on public.creator_social_connections
  for each row execute function cosign_private.purge_creator_performance_on_disconnect();

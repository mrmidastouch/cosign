-- Owner-only snapshots of Instagram professional-account profile counters.
-- Tokens remain encrypted in cosign_private and are only returned to the Edge
-- Function service role, never to an app client.

begin;

create table cosign_private.instagram_performance_sync_state (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  last_attempt_at timestamptz,
  last_success_at timestamptz,
  state text not null default 'never_synced'
    check (state in ('never_synced', 'syncing', 'ready', 'unavailable')),
  failure_code text check (failure_code is null or failure_code in (
    'permission_revoked', 'token_expired', 'provider_error'
  )),
  constraint instagram_performance_sync_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.instagram_performance_sync_state enable row level security;
revoke all on cosign_private.instagram_performance_sync_state
  from public, anon, authenticated, service_role;

create table cosign_private.instagram_performance_snapshots (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  follower_count bigint not null check (follower_count >= 0),
  media_count bigint not null check (media_count >= 0),
  retrieved_at timestamptz not null,
  verified boolean not null default true check (verified),
  constraint instagram_performance_snapshot_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index instagram_performance_snapshots_owner_idx
  on cosign_private.instagram_performance_snapshots (creator_user_id, retrieved_at desc);
alter table cosign_private.instagram_performance_snapshots enable row level security;
revoke all on cosign_private.instagram_performance_snapshots
  from public, anon, authenticated, service_role;

create or replace function cosign_private.clear_instagram_performance_on_disconnect()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.platform = 'instagram'
      and new.state in ('disconnected', 'revoked')
      and old.state not in ('disconnected', 'revoked') then
    delete from cosign_private.instagram_performance_sync_state sync
      where sync.connection_id = new.id and sync.creator_user_id = new.creator_user_id;
    delete from cosign_private.instagram_performance_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.clear_instagram_performance_on_disconnect()
  from public, anon, authenticated, service_role;
create trigger clear_instagram_performance_on_disconnect
  after update of state on public.creator_social_connections
  for each row execute function cosign_private.clear_instagram_performance_on_disconnect();

create or replace function public.begin_instagram_performance_sync(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.instagram_connection_credentials%rowtype;
  v_sync cosign_private.instagram_performance_sync_state%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_instagram_performance_sync' using errcode = '22023';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    for update;
  if not found then return pg_catalog.jsonb_build_object('status', 'connection_unavailable'); end if;
  select * into v_credentials from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.granted_scopes @> array['instagram_business_basic']::text[];
  if not found then return pg_catalog.jsonb_build_object('status', 'permission_unavailable'); end if;
  insert into cosign_private.instagram_performance_sync_state (connection_id, creator_user_id)
    values (p_connection_id, p_creator_user_id)
    on conflict (connection_id) do nothing;
  select * into v_sync from cosign_private.instagram_performance_sync_state sync
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id
    for update;
  if v_sync.state = 'syncing' and v_sync.last_attempt_at > v_now - interval '30 seconds' then
    return pg_catalog.jsonb_build_object('status', 'sync_in_progress');
  end if;
  if v_sync.state <> 'syncing' and v_sync.last_attempt_at > v_now - interval '2 minutes' then
    return pg_catalog.jsonb_build_object('status', 'rate_limited');
  end if;
  update cosign_private.instagram_performance_sync_state sync
    set last_attempt_at = v_now, state = 'syncing', failure_code = null
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id;
  return pg_catalog.jsonb_build_object(
    'status', 'ready',
    'provider_account_id', v_connection.provider_account_id,
    'app_scoped_user_id', v_credentials.app_scoped_user_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at,
    'granted_scopes', v_credentials.granted_scopes
  );
end;
$$;
revoke all on function public.begin_instagram_performance_sync(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_instagram_performance_sync(uuid, uuid) to service_role;

create or replace function public.update_instagram_performance_token(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_encrypted_tokens text,
  p_nonce text,
  p_access_expires_at timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null
      or p_encrypted_tokens is null or p_encrypted_tokens !~ '^[A-Za-z0-9_-]+$'
      or pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or p_nonce !~ '^[A-Za-z0-9_-]{16}$'
      or p_access_expires_at <= pg_catalog.clock_timestamp() + interval '7 days'
      or p_access_expires_at > pg_catalog.clock_timestamp() + interval '61 days' then
    raise exception 'invalid_instagram_performance_token' using errcode = '22023';
  end if;
  update cosign_private.instagram_connection_credentials credentials
    set encrypted_tokens = p_encrypted_tokens,
        nonce = p_nonce,
        access_expires_at = p_access_expires_at
    from public.creator_social_connections connection
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited');
  return found;
end;
$$;
revoke all on function public.update_instagram_performance_token(uuid, uuid, text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.update_instagram_performance_token(uuid, uuid, text, text, timestamptz)
  to service_role;

create or replace function public.finish_instagram_performance_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_follower_count bigint,
  p_media_count bigint,
  p_retrieved_at timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null
      or p_follower_count is null or p_follower_count < 0
      or p_media_count is null or p_media_count < 0
      or p_retrieved_at is null
      or p_retrieved_at < v_now - interval '5 minutes'
      or p_retrieved_at > v_now + interval '1 minute' then
    raise exception 'invalid_instagram_performance_snapshot' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
  ) then return false; end if;
  insert into cosign_private.instagram_performance_snapshots (
    connection_id, creator_user_id, follower_count, media_count, retrieved_at, verified
  ) values (p_connection_id, p_creator_user_id, p_follower_count, p_media_count, p_retrieved_at, true)
  on conflict (connection_id) do update set
    creator_user_id = excluded.creator_user_id,
    follower_count = excluded.follower_count,
    media_count = excluded.media_count,
    retrieved_at = excluded.retrieved_at,
    verified = true;
  update cosign_private.instagram_performance_sync_state sync
    set state = 'ready', last_success_at = p_retrieved_at, failure_code = null
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id;
  return found;
end;
$$;
revoke all on function public.finish_instagram_performance_sync(uuid, uuid, bigint, bigint, timestamptz)
  from public, anon, authenticated;
grant execute on function public.finish_instagram_performance_sync(uuid, uuid, bigint, bigint, timestamptz)
  to service_role;

create or replace function public.fail_instagram_performance_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_failure_code is null
      or p_failure_code not in ('permission_revoked', 'token_expired', 'provider_error') then
    raise exception 'invalid_instagram_performance_failure' using errcode = '22023';
  end if;
  update cosign_private.instagram_performance_sync_state sync
    set state = 'unavailable', failure_code = p_failure_code
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id;
  return found;
end;
$$;
revoke all on function public.fail_instagram_performance_sync(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.fail_instagram_performance_sync(uuid, uuid, text) to service_role;

create or replace function public.get_my_instagram_performance()
returns table (
  connection_id uuid,
  display_handle text,
  connection_state text,
  sync_state text,
  failure_code text,
  last_success_at timestamptz,
  follower_count bigint,
  media_count bigint,
  retrieved_at timestamptz,
  verified boolean
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  return query
    select connection.id, connection.display_handle, connection.state,
           coalesce(sync.state, 'never_synced'), sync.failure_code, sync.last_success_at,
           snapshot.follower_count, snapshot.media_count, snapshot.retrieved_at, snapshot.verified
    from public.creator_social_connections connection
    left join cosign_private.instagram_performance_sync_state sync
      on sync.connection_id = connection.id and sync.creator_user_id = connection.creator_user_id
    left join cosign_private.instagram_performance_snapshots snapshot
      on snapshot.connection_id = connection.id and snapshot.creator_user_id = connection.creator_user_id
    where connection.creator_user_id = auth.uid() and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    order by connection.display_handle collate "C", connection.id;
end;
$$;
revoke all on function public.get_my_instagram_performance() from public, anon;
grant execute on function public.get_my_instagram_performance() to authenticated;
comment on function public.get_my_instagram_performance() is
  'Returns only the signed-in Creator’s verified Instagram account counters; provider IDs and tokens remain private.';

-- Keep the Creator's new profile counters in the explicit account export too.
do $$
declare
  v_definition text;
  v_original text;
  v_marker constant text := $marker$  return pg_catalog.jsonb_build_object(
    'status', 'ready',$marker$;
  v_extension constant text := $extension$  v_data := coalesce(v_data, '{}'::jsonb) || pg_catalog.jsonb_build_object(
    'creator_instagram_performance_snapshots', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'follower_count', snapshot.follower_count,
        'media_count', snapshot.media_count,
        'retrieved_at', snapshot.retrieved_at,
        'verified', snapshot.verified
      ) order by snapshot.retrieved_at desc)
      from cosign_private.instagram_performance_snapshots snapshot
      where snapshot.creator_user_id = v_actor
    ), '[]'::jsonb)
  );

  return pg_catalog.jsonb_build_object(
    'status', 'ready',$extension$;
  v_version_marker constant text := '2026-10-29.v3';
begin
  select pg_catalog.pg_get_functiondef(
    'public.export_my_account_data(uuid)'::regprocedure
  ) into v_definition;
  v_original := v_definition;
  if pg_catalog.strpos(v_definition, v_marker) = 0
      or pg_catalog.length(v_definition) - pg_catalog.length(
        pg_catalog.replace(v_definition, v_version_marker, '')
      ) <> 2 * pg_catalog.char_length(v_version_marker) then
    raise exception 'account export changed; reconcile Instagram snapshot allowlist manually';
  end if;
  v_definition := pg_catalog.replace(v_definition, v_marker, v_extension);
  v_definition := pg_catalog.replace(v_definition, v_version_marker, '2026-10-30.v4');
  if v_definition = v_original then
    raise exception 'Instagram counters were not added to account export';
  end if;
  execute v_definition;
end;
$$;

alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-10-30.v4';
comment on function public.export_my_account_data(uuid) is
  'Returns the signed-in owner’s explicit allowlist, including verified Instagram profile counters but no provider credentials or account identifiers.';

commit;

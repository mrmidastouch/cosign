-- Server-side TikTok Login Kit connection boundary.
-- Forward intent: persist short-lived, owner-bound OAuth attempts and encrypted
-- provider credentials without exposing provider IDs or token material to clients.
-- Backfill: none. Existing connection rows are unchanged.
-- RLS: private state/token tables are server-only; safe provider display names
-- remain covered by the existing owner/selected-Brand connection policies.
-- Repair: use forward migration; do not truncate real connection history.
-- Test: supabase/tests/tiktok_connection_oauth.sql.

alter table public.creator_social_connections
  add column provider_display_name text;
alter table public.creator_social_connections
  add constraint creator_social_connections_provider_display_name_valid check (
    provider_display_name is null
    or (provider_display_name = btrim(provider_display_name)
      and char_length(provider_display_name) between 1 and 120
      and provider_display_name !~ '[[:cntrl:]]')
  );

revoke select on public.creator_social_connections from authenticated;
grant select (
  id, creator_user_id, platform, provider_display_name, display_handle,
  state, ownership_verified_at, last_synced_at, disconnected_at,
  created_at, updated_at
) on public.creator_social_connections to authenticated;

create or replace function public.get_my_creator_account_settings(p_profile_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select pg_catalog.jsonb_build_object(
      'profile_revision', p.profile_revision,
      'connections', coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'connection_id', c.id, 'platform', c.platform,
          'provider_display_name', c.provider_display_name,
          'display_handle', c.display_handle, 'state', c.state,
          'ownership_verified_at', c.ownership_verified_at,
          'last_synced_at', c.last_synced_at,
          'is_featured', featured.connection_id is not null
        ) order by c.platform, c.created_at, c.id
      ) filter (where c.id is not null), '[]'::jsonb)
    ) into v_result
    from public.profiles p
    join public.creator_accounts account
      on account.profile_id = p.id and account.user_id = v_user_id
        and account.onboarding_state = 'complete'
    left join public.creator_social_connections c
      on c.creator_user_id = account.user_id
    left join public.creator_featured_social_accounts featured
      on featured.creator_user_id = account.user_id
        and featured.connection_id = c.id
    where p.id = p_profile_id and p.kind = 'creator'
      and p.owner_user_id = v_user_id and p.published_at is not null
    group by p.profile_revision;
  if not found then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;
  return v_result;
end;
$$;
revoke all on function public.get_my_creator_account_settings(uuid)
  from public, anon;
grant execute on function public.get_my_creator_account_settings(uuid)
  to authenticated;

drop function public.list_public_creator_featured_accounts(text);
create function public.list_public_creator_featured_accounts(p_handle text)
returns table (
  platform public.cosign_social_platform,
  display_handle text,
  provider_display_name text
)
language sql stable security definer set search_path = ''
as $$
  select c.platform, c.display_handle, c.provider_display_name
  from public.profiles p
  join public.creator_accounts account on account.profile_id = p.id
  join public.creator_featured_social_accounts featured
    on featured.creator_user_id = account.user_id
  join public.creator_social_connections c
    on c.id = featured.connection_id
      and c.creator_user_id = featured.creator_user_id
  where p.handle = p_handle and p.kind = 'creator'
    and p.published_at is not null
    and c.ownership_verified_at is not null
    and c.state in ('connected', 'sync_pending', 'healthy', 'permission_limited')
  order by c.platform, c.display_handle, c.provider_display_name;
$$;
revoke all on function public.list_public_creator_featured_accounts(text)
  from public;
grant execute on function public.list_public_creator_featured_accounts(text)
  to anon, authenticated;
comment on function public.list_public_creator_featured_accounts(text) is
  'Lists only verified accounts explicitly featured on a published Creator profile; provider display names are nullable and are not handles.';

-- Extend the explicit export allowlist without returning provider identifiers or
-- credentials. Assert the source fragment exists so a future upstream rewrite
-- fails this migration visibly instead of silently skipping the new field.
do $$
declare
  v_definition text;
  v_original text;
  v_handle_fragment constant text := $old$'display_handle', row_data.display_handle, 'state', row_data.state,$old$;
  v_named_fragment constant text := $new$'display_handle', row_data.display_handle,
        'provider_display_name', row_data.provider_display_name, 'state', row_data.state,$new$;
begin
  select pg_catalog.pg_get_functiondef(
    'public.export_my_account_data(uuid)'::regprocedure
  ) into v_definition;
  v_original := v_definition;
  if pg_catalog.strpos(v_definition, v_handle_fragment) = 0 then
    raise exception 'account export social allowlist changed; reconcile TikTok display-name field manually';
  end if;
  v_definition := pg_catalog.replace(v_definition, v_handle_fragment, v_named_fragment);
  if v_definition = v_original then
    raise exception 'account export social allowlist did not change';
  end if;
  v_definition := pg_catalog.replace(v_definition, '2026-10-22.v1', '2026-10-23.v1');
  execute v_definition;
end;
$$;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-10-23.v1';

create table cosign_private.tiktok_oauth_attempts (
  state_hash text primary key check (state_hash ~ '^[0-9a-f]{64}$'),
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  completion_surface text not null check (completion_surface in ('web', 'ios')),
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'completed', 'failed', 'cancelled')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  completed_at timestamptz,
  failure_code text,
  constraint tiktok_oauth_attempt_expiry_order check (expires_at > created_at),
  constraint tiktok_oauth_attempt_claim_order check (
    status not in ('processing', 'completed') or claimed_at is not null
  ),
  constraint tiktok_oauth_attempt_completion_order check (
    (status = 'completed') = (completed_at is not null)
  )
);
create index tiktok_oauth_attempts_owner_recent_idx
  on cosign_private.tiktok_oauth_attempts (creator_user_id, created_at desc);
alter table cosign_private.tiktok_oauth_attempts enable row level security;
revoke all on cosign_private.tiktok_oauth_attempts
  from public, anon, authenticated, service_role;

create table cosign_private.tiktok_connection_credentials (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  encrypted_tokens text not null
    check (char_length(encrypted_tokens) between 16 and 16384),
  nonce text not null check (char_length(nonce) = 16),
  access_expires_at timestamptz not null,
  refresh_expires_at timestamptz not null,
  granted_scopes text[] not null,
  revocation_pending boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tiktok_credentials_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade,
  constraint tiktok_credentials_refresh_after_access check (
    refresh_expires_at >= access_expires_at
  )
);
alter table cosign_private.tiktok_connection_credentials enable row level security;
revoke all on cosign_private.tiktok_connection_credentials
  from public, anon, authenticated, service_role;
create trigger tiktok_connection_credentials_updated_at
  before update on cosign_private.tiktok_connection_credentials
  for each row execute function cosign_private.set_updated_at();

create or replace function public.create_tiktok_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_completion_surface text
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
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null or p_completion_surface is null
      or p_completion_surface not in ('web', 'ios') then
    raise exception 'invalid_tiktok_oauth_attempt' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710230013)
  );
  if not exists (
    select 1 from public.creator_accounts creator
    where creator.user_id = p_creator_user_id
  ) then
    raise exception 'tiktok_creator_required' using errcode = '42501';
  end if;
  delete from cosign_private.tiktok_oauth_attempts attempt
    where attempt.created_at < v_now - interval '24 hours';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.tiktok_oauth_attempts attempt
    where attempt.creator_user_id = p_creator_user_id
      and attempt.created_at >= v_now - interval '1 hour';
  if v_recent >= 5 then
    raise exception 'tiktok_oauth_rate_limited' using errcode = '54000';
  end if;
  v_expiry := v_now + interval '10 minutes';
  insert into cosign_private.tiktok_oauth_attempts (
    state_hash, creator_user_id, completion_surface, created_at, expires_at
  ) values (
    p_state_hash, p_creator_user_id, p_completion_surface, v_now, v_expiry
  );
  return v_expiry;
end;
$$;
revoke all on function public.create_tiktok_oauth_attempt(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.create_tiktok_oauth_attempt(text, uuid, text)
  to service_role;

create or replace function public.claim_tiktok_oauth_attempt(
  p_state_hash text,
  p_completion_surface text,
  p_expected_creator_user_id uuid
)
returns table (creator_user_id uuid, completion_surface text)
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_completion_surface is null
      or p_completion_surface not in ('web', 'ios')
      or (p_completion_surface = 'ios' and p_expected_creator_user_id is null)
      or (p_completion_surface = 'web' and p_expected_creator_user_id is not null) then
    raise exception 'invalid_tiktok_oauth_attempt' using errcode = '22023';
  end if;
  return query
  update cosign_private.tiktok_oauth_attempts attempt
    set status = 'processing', claimed_at = pg_catalog.clock_timestamp()
    where attempt.state_hash = p_state_hash
      and attempt.completion_surface = p_completion_surface
      and (p_completion_surface = 'web'
        or attempt.creator_user_id = p_expected_creator_user_id)
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp()
    returning attempt.creator_user_id, attempt.completion_surface;
end;
$$;
revoke all on function public.claim_tiktok_oauth_attempt(text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_tiktok_oauth_attempt(text, text, uuid)
  to service_role;

create or replace function public.cancel_tiktok_oauth_attempt(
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
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null then
    raise exception 'invalid_tiktok_oauth_attempt' using errcode = '22023';
  end if;
  update cosign_private.tiktok_oauth_attempts attempt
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
revoke all on function public.cancel_tiktok_oauth_attempt(text, uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_tiktok_oauth_attempt(text, uuid)
  to service_role;

create or replace function public.fail_tiktok_oauth_attempt(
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
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_failure_code is null
      or p_failure_code not in ('provider_denied', 'token_exchange_failed',
        'identity_verification_failed', 'connection_store_failed') then
    raise exception 'invalid_tiktok_oauth_attempt' using errcode = '22023';
  end if;
  update cosign_private.tiktok_oauth_attempts attempt
    set status = 'failed', failure_code = p_failure_code
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing';
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.fail_tiktok_oauth_attempt(text, text)
  from public, anon, authenticated;
grant execute on function public.fail_tiktok_oauth_attempt(text, text)
  to service_role;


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
  v_attempt cosign_private.tiktok_oauth_attempts%rowtype;
  v_connection public.creator_social_connections%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_provider_account_id is null
      or char_length(p_provider_account_id) not between 1 and 256
      or (p_provider_display_name is not null and (
        p_provider_display_name <> pg_catalog.btrim(p_provider_display_name)
        or char_length(p_provider_display_name) not between 1 and 120
        or p_provider_display_name ~ '[[:cntrl:]]'
      ))
      or p_encrypted_tokens is null
      or char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or char_length(p_nonce) <> 16
      or p_access_expires_at <= v_now
      or p_access_expires_at > v_now + interval '90 days'
      or p_refresh_expires_at < p_access_expires_at
      or p_refresh_expires_at > v_now + interval '5 years'
      or p_granted_scopes is distinct from array['user.info.basic']::text[] then
    raise exception 'invalid_tiktok_provider_identity' using errcode = '22023';
  end if;
  select * into v_attempt from cosign_private.tiktok_oauth_attempts attempt
    where attempt.state_hash = p_state_hash
      and attempt.status = 'processing'
      and attempt.claimed_at > v_now - interval '3 minutes'
    for update;
  if not found then
    raise exception 'tiktok_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('tiktok:' || p_provider_account_id, 710230014)
  );
  if exists (
    select 1 from public.creator_social_connections connection
    where connection.platform = 'tiktok'
      and connection.provider_account_id = p_provider_account_id
      and connection.state not in ('disconnected', 'revoked')
      and connection.creator_user_id <> v_attempt.creator_user_id
  ) then
    raise exception 'tiktok_identity_already_linked' using errcode = '23505';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.platform = 'tiktok'
      and connection.provider_account_id = p_provider_account_id
      and connection.creator_user_id = v_attempt.creator_user_id
    order by case when connection.state in ('disconnected', 'revoked') then 1 else 0 end,
      connection.updated_at desc, connection.id
    limit 1
    for update;
  if found then
    if exists (
      select 1 from cosign_private.tiktok_connection_credentials credentials
        where credentials.connection_id = v_connection.id
          and credentials.revocation_pending
    ) then
      raise exception 'tiktok_revocation_pending' using errcode = '55000';
    end if;
    v_id := v_connection.id;
    update public.creator_social_connections connection
      set provider_display_name = p_provider_display_name,
          display_handle = null,
          state = 'connected',
          ownership_verified_at = v_now,
          last_synced_at = null,
          disconnected_at = null
      where connection.id = v_id;
  else
    if exists (
      select 1 from cosign_private.tiktok_connection_credentials credentials
        join public.creator_social_connections connection
          on connection.id = credentials.connection_id
        where connection.platform = 'tiktok'
          and connection.provider_account_id = p_provider_account_id
          and credentials.revocation_pending
    ) then
      raise exception 'tiktok_revocation_pending' using errcode = '55000';
    end if;
    insert into public.creator_social_connections (
      creator_user_id, platform, provider_account_id, provider_display_name,
      display_handle, state, ownership_verified_at
    ) values (
      v_attempt.creator_user_id, 'tiktok', p_provider_account_id,
      p_provider_display_name, null, 'connected', v_now
    ) returning * into v_connection;
    v_id := v_connection.id;
  end if;
  insert into cosign_private.tiktok_connection_credentials (
    connection_id, creator_user_id, encrypted_tokens, nonce,
    access_expires_at, refresh_expires_at, granted_scopes, revocation_pending
  ) values (
    v_id, v_attempt.creator_user_id, p_encrypted_tokens, p_nonce,
    p_access_expires_at, p_refresh_expires_at, p_granted_scopes, false
  ) on conflict (connection_id) do update set
    encrypted_tokens = excluded.encrypted_tokens,
    nonce = excluded.nonce,
    access_expires_at = excluded.access_expires_at,
    refresh_expires_at = excluded.refresh_expires_at,
    granted_scopes = excluded.granted_scopes,
    revocation_pending = false;
  update cosign_private.tiktok_oauth_attempts attempt
    set status = 'completed', completed_at = v_now
    where attempt.state_hash = p_state_hash;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    v_attempt.creator_user_id, 'tiktok_connection_verified',
    'social_connection', v_id,
    pg_catalog.jsonb_build_object('platform', 'tiktok', 'scopes', p_granted_scopes)
  );
  return pg_catalog.jsonb_build_object(
    'id', v_id,
    'platform', 'tiktok',
    'provider_display_name', p_provider_display_name,
    'display_handle', null,
    'state', 'connected',
    'ownership_verified_at', v_now
  );
end;
$$;
revoke all on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.store_tiktok_oauth_connection(
  text, text, text, text, text, timestamptz, timestamptz, text[]
) to service_role;

create or replace function public.get_tiktok_disconnect_material(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.tiktok_connection_credentials%rowtype;
  v_was_active boolean;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_tiktok_disconnect' using errcode = '22023';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
    for update;
  if not found then return null; end if;
  select * into v_credentials from cosign_private.tiktok_connection_credentials credentials
    where credentials.connection_id = v_connection.id
      and credentials.creator_user_id = p_creator_user_id
    for update;
  v_was_active := v_connection.state not in ('disconnected', 'revoked');
  if v_was_active then
    update public.creator_social_connections connection
      set state = 'disconnected', disconnected_at = pg_catalog.clock_timestamp()
      where connection.id = v_connection.id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      p_creator_user_id, 'tiktok_connection_disconnected',
      'social_connection', v_connection.id,
      pg_catalog.jsonb_build_object('platform', 'tiktok')
    );
  end if;
  if v_credentials.connection_id is not null then
    update cosign_private.tiktok_connection_credentials credentials
      set revocation_pending = true
      where credentials.connection_id = v_connection.id;
  end if;
  return pg_catalog.jsonb_build_object(
    'id', v_connection.id,
    'state', case when v_was_active then 'disconnected' else v_connection.state end,
    'credentials_present', v_credentials.connection_id is not null,
    'provider_account_id', v_connection.provider_account_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at,
    'refresh_expires_at', v_credentials.refresh_expires_at,
    'granted_scopes', v_credentials.granted_scopes,
    'revocation_pending', coalesce(v_credentials.revocation_pending, false)
  );
end;
$$;
revoke all on function public.get_tiktok_disconnect_material(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_tiktok_disconnect_material(uuid, uuid)
  to service_role;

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
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null
      or p_encrypted_tokens is null
      or char_length(p_encrypted_tokens) not between 16 and 16384
      or p_nonce is null or char_length(p_nonce) <> 16
      or p_access_expires_at <= pg_catalog.clock_timestamp()
      or p_refresh_expires_at < p_access_expires_at
      or p_granted_scopes is distinct from array['user.info.basic']::text[] then
    raise exception 'invalid_tiktok_disconnect_credentials' using errcode = '22023';
  end if;
  update cosign_private.tiktok_connection_credentials credentials
    set encrypted_tokens = p_encrypted_tokens,
        nonce = p_nonce,
        access_expires_at = p_access_expires_at,
        refresh_expires_at = p_refresh_expires_at,
        granted_scopes = p_granted_scopes
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.revocation_pending;
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.replace_tiktok_disconnect_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) from public, anon, authenticated;
grant execute on function public.replace_tiktok_disconnect_credentials(
  uuid, uuid, text, text, timestamptz, timestamptz, text[]
) to service_role;

create or replace function public.finish_tiktok_disconnect(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_revoked boolean
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_has_credentials boolean;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'tiktok_service_role_required' using errcode = '42501';
  end if;
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
    for update;
  if not found then return null; end if;
  select exists (
    select 1 from cosign_private.tiktok_connection_credentials credentials
      where credentials.connection_id = v_connection.id
        and credentials.creator_user_id = p_creator_user_id
  ) into v_has_credentials;
  if p_revoked then
    delete from cosign_private.tiktok_connection_credentials credentials
      where credentials.connection_id = v_connection.id
        and credentials.creator_user_id = p_creator_user_id;
    update public.creator_social_connections connection
      set state = 'revoked', disconnected_at = coalesce(
        connection.disconnected_at, pg_catalog.clock_timestamp()
      )
      where connection.id = v_connection.id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      p_creator_user_id, 'tiktok_provider_access_revoked',
      'social_connection', v_connection.id,
      pg_catalog.jsonb_build_object('platform', 'tiktok')
    );
  elsif v_has_credentials then
    update cosign_private.tiktok_connection_credentials credentials
      set revocation_pending = true
      where credentials.connection_id = v_connection.id
        and credentials.creator_user_id = p_creator_user_id;
    update public.creator_social_connections connection
      set state = 'disconnected', disconnected_at = coalesce(
        connection.disconnected_at, pg_catalog.clock_timestamp()
      )
      where connection.id = v_connection.id;
  else
    update public.creator_social_connections connection
      set state = 'disconnected', disconnected_at = coalesce(
        connection.disconnected_at, pg_catalog.clock_timestamp()
      )
      where connection.id = v_connection.id;
  end if;
  return pg_catalog.jsonb_build_object(
    'id', v_connection.id,
    'state', case when p_revoked then 'revoked' else 'disconnected' end,
    'provider_revocation', case
      when p_revoked then 'complete'
      when v_has_credentials then 'pending'
      else 'not_required'
    end
  );
end;
$$;
revoke all on function public.finish_tiktok_disconnect(uuid, uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.finish_tiktok_disconnect(uuid, uuid, boolean)
  to service_role;

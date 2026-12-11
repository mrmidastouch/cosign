-- Fence manual, campaign, and scheduled video reads to one current grant.
begin;

create table cosign_private.tiktok_sync_leases (
  connection_id uuid primary key,
  creator_user_id uuid not null,
  sync_id uuid not null unique,
  deal_id uuid references public.deals(id) on delete cascade,
  credential_nonce text not null check (char_length(credential_nonce) = 16),
  expires_at timestamptz not null,
  foreign key (connection_id, creator_user_id)
    references public.creator_social_connections(id, creator_user_id) on delete cascade
);
alter table cosign_private.tiktok_sync_leases enable row level security;
revoke all on cosign_private.tiktok_sync_leases from public, anon, authenticated, service_role;

create function cosign_private.reset_tiktok_sync_after_connection_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.platform <> 'tiktok' then return new; end if;
  if new.state in ('disconnected', 'revoked') and new.state is distinct from old.state then
    delete from cosign_private.tiktok_sync_leases lease where lease.connection_id = new.id;
  elsif new.state = 'connected' and new.ownership_verified_at is not null
      and old.ownership_verified_at is distinct from new.ownership_verified_at then
    delete from cosign_private.tiktok_sync_leases lease where lease.connection_id = new.id;
    delete from cosign_private.creator_performance_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
    delete from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = new.id and sync.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.reset_tiktok_sync_after_connection_change()
  from public, anon, authenticated, service_role;
create trigger reset_tiktok_sync_after_connection_change
  after update of state, ownership_verified_at on public.creator_social_connections
  for each row execute function cosign_private.reset_tiktok_sync_after_connection_change();

create function cosign_private.lock_tiktok_sync_deal(
  p_creator_user_id uuid, p_connection_id uuid, p_deal_id uuid
)
returns boolean language plpgsql set search_path = '' as $$
begin
  perform 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
      and selection.creator_user_id = deal.creator_user_id
      and selection.connection_id = p_connection_id
    where deal.id = p_deal_id and deal.creator_user_id = p_creator_user_id
      and deal.stage in ('signed_pre_start', 'in_progress', 'creator_marked_complete', 'brand_dispute')
      and ugc.creator_account_setup = 'existing_account'
      and lower(btrim(ugc.posting_model)) = 'creator posts to an existing account'
      and lower(btrim(ugc.required_platform)) = 'tiktok'
    for share of deal, selection;
  return found;
end;
$$;

create function cosign_private.lock_tiktok_sync_connection(
  p_creator_user_id uuid, p_connection_id uuid
)
returns boolean language plpgsql set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  perform 1 from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    for update;
  return found;
end;
$$;

create function cosign_private.tiktok_sync_lease_is_current(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid
)
returns boolean language plpgsql set search_path = '' as $$
declare v_deal_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  -- Follow the existing campaign lock order. Verify the lease again after
  -- locking so a reconnect or a replacement lease cannot race the writer.
  select lease.deal_id into v_deal_id from cosign_private.tiktok_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.sync_id = p_sync_id;
  if not found then return false; end if;
  if v_deal_id is not null and not cosign_private.lock_tiktok_sync_deal(
      p_creator_user_id, p_connection_id, v_deal_id) then return false; end if;
  if not cosign_private.lock_tiktok_sync_connection(p_creator_user_id, p_connection_id) then
    return false;
  end if;
  perform 1 from cosign_private.tiktok_sync_leases lease
    join cosign_private.tiktok_connection_credentials credentials using (connection_id, creator_user_id)
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.sync_id = p_sync_id and lease.expires_at > pg_catalog.clock_timestamp()
      and lease.credential_nonce = credentials.nonce and not credentials.revocation_pending
      and credentials.granted_scopes @> array['video.list']::text[]
    for update of credentials;
  return found;
end;
$$;
revoke all on function cosign_private.lock_tiktok_sync_deal(uuid, uuid, uuid),
  cosign_private.lock_tiktok_sync_connection(uuid, uuid),
  cosign_private.tiktok_sync_lease_is_current(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

create function public.begin_tiktok_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_deal_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_material jsonb;
  v_sync_id uuid;
  v_nonce text;
  v_failure_code text;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_deal_id is not null and not cosign_private.lock_tiktok_sync_deal(
      p_creator_user_id, p_connection_id, p_deal_id) then
    return jsonb_build_object('status', 'campaign_post_tracking_unavailable');
  end if;
  if not cosign_private.lock_tiktok_sync_connection(p_creator_user_id, p_connection_id) then
    return jsonb_build_object('status', 'connection_unavailable');
  end if;
  select credentials.nonce into v_nonce from cosign_private.tiktok_connection_credentials credentials
    where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id
      and not credentials.revocation_pending
    for update;
  if not found then return jsonb_build_object('status', 'connection_unavailable'); end if;

  select sync.failure_code into v_failure_code from cosign_private.creator_performance_sync_state sync
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id;
  if v_failure_code = 'token_expired' then
    return jsonb_build_object('status', 'reconnect_required');
  end if;
  if exists (select 1 from cosign_private.tiktok_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.credential_nonce = v_nonce and lease.expires_at > pg_catalog.clock_timestamp()) then
    return jsonb_build_object('status', 'sync_in_progress');
  end if;

  v_material := public.begin_tiktok_performance_sync(p_creator_user_id, p_connection_id);
  if v_material->>'status' is distinct from 'ready' then return v_material; end if;
  v_sync_id := gen_random_uuid();
  insert into cosign_private.tiktok_sync_leases (
    connection_id, creator_user_id, sync_id, deal_id, credential_nonce, expires_at
  ) values (
    p_connection_id, p_creator_user_id, v_sync_id, p_deal_id, v_nonce,
    pg_catalog.clock_timestamp() + interval '3 minutes'
  ) on conflict (connection_id) do update set
    sync_id = excluded.sync_id, deal_id = excluded.deal_id,
    credential_nonce = excluded.credential_nonce, expires_at = excluded.expires_at;
  return v_material || jsonb_build_object('sync_id', v_sync_id);
end;
$$;

create function public.refresh_tiktok_sync_credentials(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid,
  p_encrypted_tokens text, p_nonce text, p_access_expires_at timestamptz,
  p_refresh_expires_at timestamptz, p_granted_scopes text[]
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not cosign_private.tiktok_sync_lease_is_current(p_creator_user_id, p_connection_id, p_sync_id) then
    return false;
  end if;
  if not exists (select 1 from cosign_private.tiktok_sync_leases lease
    where lease.sync_id = p_sync_id and lease.credential_nonce <> p_nonce)
      or p_access_expires_at is null or not pg_catalog.isfinite(p_access_expires_at)
      or p_refresh_expires_at is null or not pg_catalog.isfinite(p_refresh_expires_at) then
    return false;
  end if;
  if p_granted_scopes = array['user.info.basic']::text[] then
    -- A valid refresh can rotate both tokens while reducing the grant. Keep
    -- the replacement for identity and revocation after ending video access.
    if p_access_expires_at <= pg_catalog.clock_timestamp()
        or p_refresh_expires_at < p_access_expires_at then return false; end if;
    if not public.fail_tiktok_sync(p_creator_user_id, p_connection_id, p_sync_id, 'permission_revoked') then
      return false;
    end if;
    update cosign_private.tiktok_connection_credentials credentials
      set encrypted_tokens = p_encrypted_tokens, nonce = p_nonce,
          access_expires_at = p_access_expires_at, refresh_expires_at = p_refresh_expires_at
      where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id;
    return found;
  end if;
  if not public.refresh_tiktok_performance_credentials(
    p_creator_user_id, p_connection_id, p_encrypted_tokens, p_nonce,
    p_access_expires_at, p_refresh_expires_at, p_granted_scopes
  ) then return false; end if;
  update cosign_private.tiktok_sync_leases lease set credential_nonce = p_nonce
    where lease.sync_id = p_sync_id;
  return true;
end;
$$;

create function public.finish_tiktok_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid, p_provider_account_id text,
  p_granted_scopes text[], p_videos jsonb, p_feed_coverage_complete boolean,
  p_record_daily_evidence boolean
)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if not cosign_private.tiktok_sync_lease_is_current(p_creator_user_id, p_connection_id, p_sync_id) then
    raise exception 'tiktok_sync_lease_stale' using errcode = '55000';
  end if;
  if p_record_daily_evidence and exists (select 1 from cosign_private.tiktok_sync_leases lease
    where lease.sync_id = p_sync_id and lease.deal_id is null) then
    v_count := public.record_tiktok_performance_snapshot_with_daily_evidence(
      p_creator_user_id, p_connection_id, p_provider_account_id, p_granted_scopes,
      p_videos, p_feed_coverage_complete);
  else
    v_count := public.record_tiktok_performance_snapshot_with_coverage(
      p_creator_user_id, p_connection_id, p_provider_account_id, p_granted_scopes,
      p_videos, p_feed_coverage_complete);
  end if;
  delete from cosign_private.tiktok_sync_leases lease where lease.sync_id = p_sync_id;
  return v_count;
end;
$$;

create function public.fail_tiktok_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid, p_failure_code text
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not cosign_private.tiktok_sync_lease_is_current(p_creator_user_id, p_connection_id, p_sync_id) then
    return false;
  end if;
  if not public.fail_tiktok_performance_sync(p_creator_user_id, p_connection_id, p_failure_code) then
    return false;
  end if;
  if p_failure_code in ('permission_revoked', 'token_expired') then
    -- Keep the Identity connection and revocation material. Only the current
    -- video grant and its snapshots are invalid. Published links stand alone.
    update cosign_private.tiktok_connection_credentials credentials
      set granted_scopes = array_remove(credentials.granted_scopes, 'video.list')
      where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id;
    delete from cosign_private.creator_performance_snapshots snapshot
      where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
    update cosign_private.creator_performance_sync_state sync
      set last_success_at = null, feed_coverage_complete = false
      where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id;
  end if;
  delete from cosign_private.tiktok_sync_leases lease where lease.sync_id = p_sync_id;
  return true;
end;
$$;

revoke all on function public.begin_tiktok_sync_lease(uuid, uuid, uuid),
  public.refresh_tiktok_sync_credentials(uuid, uuid, uuid, text, text, timestamptz, timestamptz, text[]),
  public.finish_tiktok_sync(uuid, uuid, uuid, text, text[], jsonb, boolean, boolean),
  public.fail_tiktok_sync(uuid, uuid, uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.begin_tiktok_sync_lease(uuid, uuid, uuid),
  public.refresh_tiktok_sync_credentials(uuid, uuid, uuid, text, text, timestamptz, timestamptz, text[]),
  public.finish_tiktok_sync(uuid, uuid, uuid, text, text[], jsonb, boolean, boolean),
  public.fail_tiktok_sync(uuid, uuid, uuid, text) to service_role;

commit;

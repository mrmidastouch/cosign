-- Bind the two YouTube sync routes to one active lease and the exact current
-- encrypted credentials. Historical linked posts remain in their own tables.
begin;

create table cosign_private.youtube_sync_leases (
  connection_id uuid primary key,
  creator_user_id uuid not null,
  sync_id uuid not null unique,
  sync_kind text not null check (sync_kind in ('campaign', 'performance')),
  deal_id uuid references public.deals(id) on delete cascade,
  credential_nonce text not null check (char_length(credential_nonce) = 16),
  expires_at timestamptz not null,
  check (deal_id is null or sync_kind = 'campaign'),
  foreign key (connection_id, creator_user_id)
    references public.creator_social_connections(id, creator_user_id) on delete cascade
);
alter table cosign_private.youtube_sync_leases enable row level security;
revoke all on cosign_private.youtube_sync_leases from public, anon, authenticated, service_role;

-- Google can narrow an existing grant on renewal. OAuth still requests the
-- original approved scopes. A narrowed credential can retain public uploads.
alter table cosign_private.youtube_connection_credentials
  drop constraint youtube_connection_credentials_granted_scopes_check;
alter table cosign_private.youtube_connection_credentials
  add constraint youtube_connection_credentials_granted_scopes_check check (
    granted_scopes @> array['https://www.googleapis.com/auth/youtube.readonly']::text[]
    and granted_scopes <@ array[
      'https://www.googleapis.com/auth/youtube.readonly',
      'https://www.googleapis.com/auth/yt-analytics.readonly'
    ]::text[]
  );

create function cosign_private.reset_youtube_sync_after_connection_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.platform <> 'youtube' then return new; end if;
  if new.state in ('disconnected', 'revoked') and old.state is distinct from new.state then
    delete from cosign_private.youtube_sync_leases lease
      where lease.connection_id = new.id and lease.creator_user_id = new.creator_user_id;
  elsif new.state in ('connected', 'healthy') and new.ownership_verified_at is not null
      and old.ownership_verified_at is distinct from new.ownership_verified_at then
    -- Reauthorization replaces the grant even when the selected channel ID
    -- stays the same. Saved campaign links remain independently readable.
    delete from cosign_private.youtube_sync_leases lease
      where lease.connection_id = new.id and lease.creator_user_id = new.creator_user_id;
    delete from cosign_private.youtube_campaign_media_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
    delete from cosign_private.youtube_performance_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
    delete from cosign_private.youtube_campaign_media_sync_state state
      where state.connection_id = new.id and state.creator_user_id = new.creator_user_id;
    delete from cosign_private.youtube_performance_sync_state state
      where state.connection_id = new.id and state.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.reset_youtube_sync_after_connection_change()
  from public, anon, authenticated, service_role;
create trigger reset_youtube_sync_after_connection_change
  after update of state, ownership_verified_at on public.creator_social_connections
  for each row execute function cosign_private.reset_youtube_sync_after_connection_change();

create function cosign_private.lock_youtube_sync_connection(p_creator_user_id uuid, p_connection_id uuid)
returns public.cosign_social_connection_state language plpgsql set search_path = '' as $$
declare v_state public.cosign_social_connection_state;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_sync_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_youtube_sync_lease' using errcode = '22023';
  end if;
  -- Keep the original order used by campaign sync and disconnect. OAuth
  -- completion acquires the connection row before replacing credentials.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:youtube-campaign-media:' || p_connection_id::text, 0));
  select connection.state into v_state from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube' for update;
  return v_state;
end;
$$;
revoke all on function cosign_private.lock_youtube_sync_connection(uuid,uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.youtube_campaign_sync_deal_matches(
  p_creator_user_id uuid, p_connection_id uuid, p_deal_id uuid
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection on selection.application_id = deal.application_id
      and selection.creator_user_id = deal.creator_user_id and selection.connection_id = p_connection_id
    where deal.id = p_deal_id and deal.creator_user_id = p_creator_user_id
      and deal.stage in ('signed_pre_start', 'in_progress', 'creator_marked_complete', 'brand_dispute')
      and ugc.creator_account_setup = 'existing_account'
      and lower(btrim(ugc.posting_model)) = 'creator posts to an existing account'
      and lower(btrim(ugc.required_platform)) = 'youtube'
  );
$$;
revoke all on function cosign_private.youtube_campaign_sync_deal_matches(uuid,uuid,uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.youtube_sync_lease_is_current(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_sync_id uuid
)
returns boolean language plpgsql set search_path = '' as $$
declare v_state public.cosign_social_connection_state;
begin
  v_state := cosign_private.lock_youtube_sync_connection(p_creator_user_id, p_connection_id);
  if v_state is null or v_state not in ('connected', 'healthy') then return false; end if;
  return exists (
    select 1 from cosign_private.youtube_sync_leases lease
    join cosign_private.youtube_connection_credentials credentials using (connection_id, creator_user_id)
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.sync_kind = p_sync_kind and lease.sync_id = p_sync_id
      and lease.expires_at > pg_catalog.clock_timestamp() and lease.credential_nonce = credentials.nonce
      and (lease.deal_id is null or cosign_private.youtube_campaign_sync_deal_matches(
        p_creator_user_id, p_connection_id, lease.deal_id))
  );
end;
$$;
revoke all on function cosign_private.youtube_sync_lease_is_current(uuid,uuid,text,uuid)
  from public, anon, authenticated, service_role;

create function public.begin_youtube_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_deal_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_state public.cosign_social_connection_state;
  v_material jsonb;
  v_nonce text;
  v_lease cosign_private.youtube_sync_leases%rowtype;
  v_sync_id uuid;
  v_old_deal_matches boolean;
begin
  v_state := cosign_private.lock_youtube_sync_connection(p_creator_user_id, p_connection_id);
  if coalesce(p_sync_kind, '') not in ('campaign', 'performance')
      or (p_sync_kind = 'performance' and p_deal_id is not null) then
    raise exception 'invalid_youtube_sync_lease' using errcode = '22023';
  end if;
  if p_deal_id is not null and not cosign_private.youtube_campaign_sync_deal_matches(
      p_creator_user_id, p_connection_id, p_deal_id) then
    return jsonb_build_object('status', 'connection_unavailable');
  end if;
  if v_state = 'permission_limited' then
    if exists (select 1 from cosign_private.youtube_performance_sync_state state
      where state.connection_id = p_connection_id and state.creator_user_id = p_creator_user_id
        and state.failure_code = 'token_expired') then
      return jsonb_build_object('status', 'token_expired');
    end if;
    return jsonb_build_object('status', 'permission_required');
  end if;
  if v_state is null or v_state not in ('connected', 'healthy') then
    return jsonb_build_object('status', 'connection_unavailable');
  end if;
  select credentials.nonce into v_nonce from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id;
  if v_nonce is null then return jsonb_build_object('status', 'connection_unavailable'); end if;
  select lease.* into v_lease from cosign_private.youtube_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id;

  v_old_deal_matches := v_lease.deal_id is null or cosign_private.youtube_campaign_sync_deal_matches(
    p_creator_user_id, p_connection_id, v_lease.deal_id);
  if v_lease.credential_nonce = v_nonce and v_lease.expires_at > pg_catalog.clock_timestamp()
      and v_old_deal_matches then
    return jsonb_build_object('status', 'sync_in_progress');
  end if;
  if v_lease.sync_kind = 'campaign' and (v_lease.credential_nonce is distinct from v_nonce or not v_old_deal_matches) then
    -- A replaced grant or withdrawn selection can make an old attempt obsolete
    -- before its ordinary timeout.
    update cosign_private.youtube_campaign_media_sync_state state
      set state = 'never_synced', last_attempt_at = null, failure_code = null
      where state.connection_id = p_connection_id and state.creator_user_id = p_creator_user_id
        and state.state = 'syncing';
  elsif v_lease.credential_nonce is distinct from v_nonce and v_lease.sync_kind = 'performance' then
    update cosign_private.youtube_performance_sync_state state
      set state = 'never_synced', last_attempt_at = null, failure_code = null
      where state.connection_id = p_connection_id and state.creator_user_id = p_creator_user_id
        and state.state = 'syncing';
  end if;

  if p_sync_kind = 'performance' then
    v_material := public.begin_youtube_performance_sync(p_creator_user_id, p_connection_id);
  else
    v_material := public.begin_youtube_campaign_media_sync(p_creator_user_id, p_connection_id);
  end if;
  if v_material->>'status' is distinct from 'ready' then return v_material; end if;

  v_sync_id := pg_catalog.gen_random_uuid();
  insert into cosign_private.youtube_sync_leases (
    connection_id, creator_user_id, sync_kind, sync_id, deal_id, credential_nonce, expires_at
  ) values (p_connection_id, p_creator_user_id, p_sync_kind, v_sync_id, p_deal_id, v_nonce,
    pg_catalog.clock_timestamp() + interval '3 minutes')
  on conflict (connection_id) do update set sync_kind = excluded.sync_kind,
    sync_id = excluded.sync_id, deal_id = excluded.deal_id, credential_nonce = excluded.credential_nonce, expires_at = excluded.expires_at;
  return v_material || jsonb_build_object('sync_id', v_sync_id);
end;
$$;

create function public.refresh_youtube_sync_credentials(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_sync_id uuid,
  p_encrypted_tokens text, p_nonce text, p_access_expires_at timestamptz, p_granted_scopes text[] default null
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_scopes text[];
begin
  if not cosign_private.youtube_sync_lease_is_current(p_creator_user_id, p_connection_id, p_sync_kind, p_sync_id) then
    return false;
  end if;
  select coalesce(p_granted_scopes, credentials.granted_scopes) into v_scopes
    from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id
      and credentials.nonce <> p_nonce
      and p_access_expires_at > pg_catalog.clock_timestamp() and pg_catalog.isfinite(p_access_expires_at)
      and (p_granted_scopes is null or p_granted_scopes <@ credentials.granted_scopes);
  if v_scopes is null or not (v_scopes @> array['https://www.googleapis.com/auth/youtube.readonly']::text[]) then
    return false;
  end if;
  if not public.refresh_youtube_performance_credentials(p_creator_user_id, p_connection_id,
      p_encrypted_tokens, p_nonce, p_access_expires_at) then return false; end if;
  update cosign_private.youtube_connection_credentials credentials set granted_scopes = v_scopes
    where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id
      and credentials.granted_scopes is distinct from v_scopes;
  update cosign_private.youtube_sync_leases lease set credential_nonce = p_nonce
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id and lease.sync_id = p_sync_id;
  if not (v_scopes @> array['https://www.googleapis.com/auth/yt-analytics.readonly']::text[]) then
    delete from cosign_private.youtube_performance_snapshots snapshot
      where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
    update cosign_private.youtube_performance_sync_state state set
      state = 'unavailable', failure_code = 'permission_revoked', last_success_at = null
      where state.connection_id = p_connection_id and state.creator_user_id = p_creator_user_id;
  end if;
  return true;
end;
$$;

create function public.finish_youtube_campaign_media_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid, p_channel_id text, p_rows jsonb, p_coverage text
)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if not cosign_private.youtube_sync_lease_is_current(p_creator_user_id, p_connection_id, 'campaign', p_sync_id) then
    raise exception 'youtube_sync_lease_stale' using errcode = '55000';
  end if;
  v_count := public.record_youtube_campaign_media_snapshot(
    p_creator_user_id, p_connection_id, p_channel_id, p_rows, p_coverage);
  delete from cosign_private.youtube_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id and lease.sync_id = p_sync_id;
  return v_count;
end;
$$;

create function public.finish_youtube_performance_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_id uuid, p_channel_id text,
  p_period_start date, p_period_end date, p_rows jsonb, p_with_daily_evidence boolean
)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if not cosign_private.youtube_sync_lease_is_current(p_creator_user_id, p_connection_id, 'performance', p_sync_id)
      or not exists (select 1 from cosign_private.youtube_connection_credentials credentials
        where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id
          and credentials.granted_scopes @> array['https://www.googleapis.com/auth/yt-analytics.readonly']::text[]) then
    raise exception 'youtube_sync_lease_stale' using errcode = '55000';
  end if;
  if p_with_daily_evidence then
    v_count := public.record_youtube_performance_snapshot_with_daily_evidence(
      p_creator_user_id, p_connection_id, p_channel_id, p_period_start, p_period_end, p_rows);
  else
    v_count := public.record_youtube_performance_snapshot(
      p_creator_user_id, p_connection_id, p_channel_id, p_period_start, p_period_end, p_rows);
  end if;
  delete from cosign_private.youtube_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id and lease.sync_id = p_sync_id;
  return v_count;
end;
$$;

create function public.fail_youtube_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_sync_id uuid, p_failure_code text
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not cosign_private.youtube_sync_lease_is_current(p_creator_user_id, p_connection_id, p_sync_kind, p_sync_id) then
    return false;
  end if;
  if coalesce(p_failure_code, '') not in ('token_expired', 'permission_revoked', 'provider_error', 'provider_unavailable')
      or (p_sync_kind = 'campaign' and p_failure_code = 'provider_unavailable') then
    raise exception 'invalid_youtube_sync_failure' using errcode = '22023';
  end if;
  if p_failure_code = 'token_expired' or (p_sync_kind = 'campaign' and p_failure_code = 'permission_revoked') then
    update public.creator_social_connections connection set state = 'permission_limited', last_synced_at = null
      where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id;
    delete from cosign_private.youtube_campaign_media_snapshots snapshot
      where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
    delete from cosign_private.youtube_performance_snapshots snapshot
      where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
    insert into cosign_private.youtube_campaign_media_sync_state (connection_id, creator_user_id, state, failure_code)
      values (p_connection_id, p_creator_user_id, 'unavailable', p_failure_code)
      on conflict (connection_id) do update set state = 'unavailable', failure_code = excluded.failure_code, last_success_at = null;
    insert into cosign_private.youtube_performance_sync_state (connection_id, creator_user_id, state, failure_code)
      values (p_connection_id, p_creator_user_id, 'unavailable', p_failure_code)
      on conflict (connection_id) do update set state = 'unavailable', failure_code = excluded.failure_code, last_success_at = null;
  elsif p_failure_code = 'permission_revoked' then
    -- The Analytics scope can fail while the Data API grant is still valid.
    delete from cosign_private.youtube_performance_snapshots snapshot
      where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
    update cosign_private.youtube_performance_sync_state state set
      state = 'unavailable', failure_code = p_failure_code, last_success_at = null
      where state.connection_id = p_connection_id and state.creator_user_id = p_creator_user_id;
  elsif p_sync_kind = 'campaign' then
    perform public.fail_youtube_campaign_media_sync(p_creator_user_id, p_connection_id, p_failure_code);
  else
    perform public.fail_youtube_performance_sync(p_creator_user_id, p_connection_id, p_failure_code);
  end if;
  delete from cosign_private.youtube_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id and lease.sync_id = p_sync_id;
  return true;
end;
$$;

revoke all on function public.begin_youtube_sync_lease(uuid,uuid,text,uuid),
  public.refresh_youtube_sync_credentials(uuid,uuid,text,uuid,text,text,timestamptz,text[]),
  public.finish_youtube_campaign_media_sync(uuid,uuid,uuid,text,jsonb,text),
  public.finish_youtube_performance_sync(uuid,uuid,uuid,text,date,date,jsonb,boolean),
  public.fail_youtube_sync(uuid,uuid,text,uuid,text) from public, anon, authenticated;
grant execute on function public.begin_youtube_sync_lease(uuid,uuid,text,uuid),
  public.refresh_youtube_sync_credentials(uuid,uuid,text,uuid,text,text,timestamptz,text[]),
  public.finish_youtube_campaign_media_sync(uuid,uuid,uuid,text,jsonb,text),
  public.finish_youtube_performance_sync(uuid,uuid,uuid,text,date,date,jsonb,boolean),
  public.fail_youtube_sync(uuid,uuid,text,uuid,text) to service_role;

-- Existing reducers are used only through the lease-checked wrappers. Both
-- updated Edge routes must be deployed before their rollout flags are opened.
revoke execute on function public.begin_youtube_campaign_media_sync(uuid,uuid),
  public.begin_youtube_campaign_media_sync_for_deal(uuid,uuid,uuid),
  public.begin_youtube_performance_sync(uuid,uuid),
  public.refresh_youtube_performance_credentials(uuid,uuid,text,text,timestamptz),
  public.record_youtube_campaign_media_snapshot(uuid,uuid,text,jsonb,text),
  public.record_youtube_performance_snapshot(uuid,uuid,text,date,date,jsonb),
  public.record_youtube_performance_snapshot_with_daily_evidence(uuid,uuid,text,date,date,jsonb),
  public.fail_youtube_campaign_media_sync(uuid,uuid,text),
  public.fail_youtube_performance_sync(uuid,uuid,text) from service_role;

commit;

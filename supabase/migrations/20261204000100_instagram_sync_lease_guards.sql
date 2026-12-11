-- Bind read-only profile and campaign refresh to the current Unified Login
-- grant. Saved campaign post links and receipts have their own retention.
begin;

create table cosign_private.instagram_sync_leases (
  connection_id uuid primary key,
  creator_user_id uuid not null,
  sync_kind text not null check (sync_kind in ('campaign', 'performance')),
  deal_id uuid references public.deals(id) on delete cascade,
  lease_id uuid not null unique,
  credential_nonce text not null check (char_length(credential_nonce) = 16),
  expires_at timestamptz not null,
  check ((sync_kind = 'campaign') = (deal_id is not null)),
  foreign key (connection_id, creator_user_id)
    references public.creator_social_connections(id, creator_user_id) on delete cascade
);
alter table cosign_private.instagram_sync_leases enable row level security;
revoke all on cosign_private.instagram_sync_leases from public, anon, authenticated, service_role;

create function cosign_private.clear_instagram_sync_cache(
  p_creator_user_id uuid, p_connection_id uuid
)
returns void language plpgsql set search_path = '' as $$
begin
  delete from cosign_private.instagram_campaign_media_snapshots snapshot
    where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
  delete from cosign_private.instagram_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id and snapshot.creator_user_id = p_creator_user_id;
end;
$$;

create function cosign_private.reset_instagram_sync_after_connection_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.platform <> 'instagram' then return new; end if;
  if new.state in ('disconnected', 'revoked') and old.state is distinct from new.state then
    delete from cosign_private.instagram_sync_leases lease
      where lease.connection_id = new.id and lease.creator_user_id = new.creator_user_id;
  elsif new.state in ('connected', 'healthy') and new.ownership_verified_at is not null
      and old.ownership_verified_at is distinct from new.ownership_verified_at then
    delete from cosign_private.instagram_sync_leases lease
      where lease.connection_id = new.id and lease.creator_user_id = new.creator_user_id;
    perform cosign_private.clear_instagram_sync_cache(new.creator_user_id, new.id);
    delete from cosign_private.instagram_campaign_media_sync_state sync
      where sync.connection_id = new.id and sync.creator_user_id = new.creator_user_id;
    delete from cosign_private.instagram_performance_sync_state sync
      where sync.connection_id = new.id and sync.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
create trigger reset_instagram_sync_after_connection_change
  after update of state, ownership_verified_at on public.creator_social_connections
  for each row execute function cosign_private.reset_instagram_sync_after_connection_change();

create function cosign_private.lock_instagram_sync_connection(
  p_creator_user_id uuid, p_connection_id uuid
)
returns public.cosign_social_connection_state language plpgsql set search_path = '' as $$
declare v_state public.cosign_social_connection_state;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_sync_service_role_required' using errcode = '42501';
  end if;
  select connection.state into v_state from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
    for update;
  return v_state;
end;
$$;

create function cosign_private.instagram_sync_deal_matches(
  p_creator_user_id uuid, p_connection_id uuid, p_deal_id uuid
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id and selection.creator_user_id = deal.creator_user_id
    where deal.id = p_deal_id and deal.creator_user_id = p_creator_user_id
      and selection.connection_id = p_connection_id
      and deal.stage in ('signed_pre_start', 'in_progress', 'creator_marked_complete', 'brand_dispute')
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) = 'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'instagram'
  );
$$;

create function cosign_private.instagram_sync_lease_is_current(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_lease_id uuid
)
returns boolean language plpgsql set search_path = '' as $$
declare v_state public.cosign_social_connection_state;
begin
  v_state := cosign_private.lock_instagram_sync_connection(p_creator_user_id, p_connection_id);
  if v_state is null or v_state not in ('connected', 'healthy') then return false; end if;
  return exists (
    select 1 from cosign_private.instagram_sync_leases lease
    join cosign_private.instagram_connection_credentials credentials using (connection_id, creator_user_id)
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.sync_kind = p_sync_kind and lease.lease_id = p_lease_id
      and lease.expires_at > pg_catalog.clock_timestamp()
      and lease.credential_nonce = credentials.nonce
      and (lease.deal_id is null or cosign_private.instagram_sync_deal_matches(
        p_creator_user_id, p_connection_id, lease.deal_id))
  );
end;
$$;

create function public.begin_instagram_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_deal_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_state public.cosign_social_connection_state;
  v_nonce text;
  v_material jsonb;
  v_lease_id uuid;
begin
  v_state := cosign_private.lock_instagram_sync_connection(p_creator_user_id, p_connection_id);
  if p_creator_user_id is null or p_connection_id is null
      or coalesce(p_sync_kind, '') not in ('campaign', 'performance')
      or ((p_sync_kind = 'campaign') <> (p_deal_id is not null)) then
    raise exception 'invalid_instagram_sync_lease' using errcode = '22023';
  end if;
  if (p_deal_id is not null and not cosign_private.instagram_sync_deal_matches(
      p_creator_user_id, p_connection_id, p_deal_id))
      or v_state is null or v_state not in ('connected', 'healthy', 'permission_limited') then
    return pg_catalog.jsonb_build_object('status', 'connection_unavailable');
  end if;
  if v_state = 'permission_limited' then
    return pg_catalog.jsonb_build_object('status', 'permission_unavailable');
  end if;
  select credentials.nonce into v_nonce from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = p_connection_id and credentials.creator_user_id = p_creator_user_id;
  if v_nonce is null then return pg_catalog.jsonb_build_object('status', 'permission_unavailable'); end if;
  if exists (
    select 1 from cosign_private.instagram_sync_leases lease
    where lease.connection_id = p_connection_id and lease.creator_user_id = p_creator_user_id
      and lease.credential_nonce = v_nonce and lease.expires_at > pg_catalog.clock_timestamp()
      and (lease.deal_id is null or cosign_private.instagram_sync_deal_matches(
        p_creator_user_id, p_connection_id, lease.deal_id))
  ) then
    return pg_catalog.jsonb_build_object('status', 'sync_in_progress');
  end if;

  if p_sync_kind = 'campaign' then
    v_material := public.begin_instagram_media_sync(p_creator_user_id, p_connection_id);
    v_lease_id := (v_material ->> 'lease_id')::uuid;
  else
    v_material := public.begin_instagram_performance_sync(p_creator_user_id, p_connection_id);
    v_lease_id := pg_catalog.gen_random_uuid();
  end if;
  if v_material ->> 'status' is distinct from 'ready' then return v_material; end if;
  insert into cosign_private.instagram_sync_leases (
    connection_id, creator_user_id, sync_kind, deal_id, lease_id, credential_nonce, expires_at
  ) values (
    p_connection_id, p_creator_user_id, p_sync_kind, p_deal_id, v_lease_id,
    v_material ->> 'nonce', pg_catalog.clock_timestamp() + interval '3 minutes'
  )
  on conflict (connection_id) do update
    set sync_kind = excluded.sync_kind, deal_id = excluded.deal_id, lease_id = excluded.lease_id,
        credential_nonce = excluded.credential_nonce, expires_at = excluded.expires_at;
  return v_material || pg_catalog.jsonb_build_object('lease_id', v_lease_id);
end;
$$;

create function public.finish_instagram_campaign_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_lease_id uuid,
  p_media jsonb, p_coverage text, p_retrieved_at timestamptz
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not cosign_private.instagram_sync_lease_is_current(
      p_creator_user_id, p_connection_id, 'campaign', p_lease_id) then return false; end if;
  if not public.finish_instagram_media_sync(
      p_creator_user_id, p_connection_id, p_lease_id, p_media, p_coverage, p_retrieved_at) then return false; end if;
  delete from cosign_private.instagram_sync_leases lease where lease.connection_id = p_connection_id;
  return true;
end;
$$;

create function public.finish_instagram_performance_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_lease_id uuid, p_follower_count bigint,
  p_media_count bigint, p_retrieved_at timestamptz, p_record_daily_evidence boolean default false
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_saved boolean;
begin
  if not cosign_private.instagram_sync_lease_is_current(
      p_creator_user_id, p_connection_id, 'performance', p_lease_id) then return false; end if;
  if p_record_daily_evidence then
    v_saved := public.finish_instagram_performance_sync_with_daily_evidence(
      p_creator_user_id, p_connection_id, p_follower_count, p_media_count, p_retrieved_at);
  else
    v_saved := public.finish_instagram_performance_sync(
      p_creator_user_id, p_connection_id, p_follower_count, p_media_count, p_retrieved_at);
  end if;
  if not v_saved then return false; end if;
  delete from cosign_private.instagram_sync_leases lease where lease.connection_id = p_connection_id;
  return true;
end;
$$;

create function public.fail_instagram_sync_lease(
  p_creator_user_id uuid, p_connection_id uuid, p_sync_kind text, p_lease_id uuid, p_failure_code text
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not cosign_private.instagram_sync_lease_is_current(
      p_creator_user_id, p_connection_id, p_sync_kind, p_lease_id) then return false; end if;
  if coalesce(p_failure_code, '') not in ('token_expired', 'permission_revoked', 'provider_error') then
    raise exception 'invalid_instagram_sync_failure' using errcode = '22023';
  end if;
  if p_sync_kind = 'campaign' then
    if not public.fail_instagram_media_sync(
        p_creator_user_id, p_connection_id, p_lease_id, p_failure_code) then return false; end if;
  else
    if not public.fail_instagram_performance_sync(
        p_creator_user_id, p_connection_id, p_failure_code) then return false; end if;
  end if;
  delete from cosign_private.instagram_sync_leases lease where lease.connection_id = p_connection_id;
  if p_failure_code = 'provider_error' then return true; end if;

  -- Both reads use the same instagram_basic grant. Keep the credential so a
  -- later signed deauthorization callback can still find this connection.
  update public.creator_social_connections connection
    set state = 'permission_limited', last_synced_at = null
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id;
  perform cosign_private.clear_instagram_sync_cache(p_creator_user_id, p_connection_id);
  insert into cosign_private.instagram_campaign_media_sync_state as sync (
    connection_id, creator_user_id, state, failure_code
  ) values (p_connection_id, p_creator_user_id, 'unavailable', p_failure_code)
  on conflict (connection_id) do update
    set state = excluded.state, failure_code = excluded.failure_code, last_success_at = null, lease_id = null;
  insert into cosign_private.instagram_performance_sync_state as sync (
    connection_id, creator_user_id, state, failure_code
  ) values (p_connection_id, p_creator_user_id, 'unavailable', p_failure_code)
  on conflict (connection_id) do update
    set state = excluded.state, failure_code = excluded.failure_code, last_success_at = null;
  return true;
end;
$$;

revoke all on function cosign_private.clear_instagram_sync_cache(uuid,uuid),
  cosign_private.reset_instagram_sync_after_connection_change(),
  cosign_private.lock_instagram_sync_connection(uuid,uuid),
  cosign_private.instagram_sync_deal_matches(uuid,uuid,uuid),
  cosign_private.instagram_sync_lease_is_current(uuid,uuid,text,uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.begin_instagram_sync_lease(uuid,uuid,text,uuid),
  public.finish_instagram_campaign_sync_lease(uuid,uuid,uuid,jsonb,text,timestamptz),
  public.finish_instagram_performance_sync_lease(uuid,uuid,uuid,bigint,bigint,timestamptz,boolean),
  public.fail_instagram_sync_lease(uuid,uuid,text,uuid,text) from public, anon, authenticated;
grant execute on function public.begin_instagram_sync_lease(uuid,uuid,text,uuid),
  public.finish_instagram_campaign_sync_lease(uuid,uuid,uuid,jsonb,text,timestamptz),
  public.finish_instagram_performance_sync_lease(uuid,uuid,uuid,bigint,bigint,timestamptz,boolean),
  public.fail_instagram_sync_lease(uuid,uuid,text,uuid,text) to service_role;

-- The Edge handlers switch to the lease-aware routes as part of this rollout.
revoke execute on function public.begin_instagram_media_sync(uuid,uuid),
  public.begin_instagram_media_sync_for_deal(uuid,uuid,uuid),
  public.finish_instagram_media_sync(uuid,uuid,uuid,jsonb,text,timestamptz),
  public.fail_instagram_media_sync(uuid,uuid,uuid,text),
  public.begin_instagram_performance_sync(uuid,uuid),
  public.update_instagram_performance_token(uuid,uuid,text,text,timestamptz),
  public.finish_instagram_performance_sync(uuid,uuid,bigint,bigint,timestamptz),
  public.finish_instagram_performance_sync_with_daily_evidence(uuid,uuid,bigint,bigint,timestamptz),
  public.fail_instagram_performance_sync(uuid,uuid,text) from service_role;

-- Calendar offers reconnection after access loss and still reads saved links.
create or replace function public.list_my_creator_instagram_campaign_post_candidates(
  p_deal_id uuid
)
returns table (
  deal_id uuid,
  connection_id uuid,
  account_display_name text,
  connection_state text,
  has_video_list_scope boolean,
  sync_state text,
  last_success_at timestamptz,
  provider_content_id text,
  provider_content_url text,
  published_at timestamptz,
  linked_at timestamptz,
  is_late boolean,
  is_in_latest_sync boolean,
  provider text
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '22023';
  end if;

  return query
  with eligible as (
    select deal.id as deal_id, deal.creator_user_id,
      deal.application_id, version.due_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id
      and ugc.version = deal.campaign_version
    where deal.id = p_deal_id
      and deal.creator_user_id = v_actor
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      )
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'instagram'
  ), selected as (
    select eligible.deal_id, eligible.creator_user_id, eligible.due_at,
      connection.id as connection_id,
      coalesce(nullif(pg_catalog.btrim(connection.display_handle), ''),
        'Connected Instagram account') as account_display_name,
      connection.state::text as connection_state,
      coalesce(credentials.granted_scopes @> array['instagram_basic']::text[]
        and connection.state in (
          'connected'::public.cosign_social_connection_state,
          'healthy'::public.cosign_social_connection_state
        ), false) as has_video_list_scope,
      coalesce(sync.state, 'never_synced') as sync_state,
      sync.last_success_at
    from eligible
    join public.application_account_selections selection
      on selection.application_id = eligible.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = eligible.creator_user_id
      and connection.platform = 'instagram'::public.cosign_social_platform
    left join cosign_private.instagram_connection_credentials credentials
      on credentials.connection_id = connection.id
      and credentials.creator_user_id = eligible.creator_user_id
    left join cosign_private.instagram_campaign_media_sync_state sync
      on sync.connection_id = connection.id
      and sync.creator_user_id = eligible.creator_user_id
  ), feed_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, snapshot.content_id, snapshot.content_url,
      snapshot.content_created_at, link.linked_at,
      (selected.due_at is not null
        and snapshot.content_created_at > selected.due_at) as is_late,
      true as is_in_latest_sync,
      'instagram'::text as provider
    from selected
    join cosign_private.instagram_campaign_media_snapshots snapshot
      on snapshot.connection_id = selected.connection_id
      and snapshot.creator_user_id = selected.creator_user_id
      and snapshot.verified
    left join cosign_private.creator_instagram_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.creator_user_id = selected.creator_user_id
      and link.provider_content_id = snapshot.content_id
    where selected.has_video_list_scope or link.linked_at is not null
  ), saved_only_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, link.provider_content_id,
      link.provider_content_url, link.published_at, link.linked_at,
      (selected.due_at is not null
        and link.published_at > selected.due_at) as is_late,
      false as is_in_latest_sync,
      'instagram'::text as provider
    from selected
    join cosign_private.creator_instagram_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.creator_user_id = selected.creator_user_id
    where not exists (
      select 1 from cosign_private.instagram_campaign_media_snapshots snapshot
      where snapshot.connection_id = link.connection_id
        and snapshot.creator_user_id = link.creator_user_id
        and snapshot.content_id = link.provider_content_id
        and snapshot.verified
    )
  ), placeholder_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, null::text as content_id,
      null::text as content_url, null::timestamptz as content_created_at,
      null::timestamptz as linked_at,
      false as is_late,
      false as is_in_latest_sync,
      'instagram'::text as provider
    from selected
    where not selected.has_video_list_scope
       or (not exists (
         select 1 from cosign_private.instagram_campaign_media_snapshots snapshot
         where snapshot.connection_id = selected.connection_id
           and snapshot.creator_user_id = selected.creator_user_id
           and snapshot.verified
       ) and not exists (
         select 1 from cosign_private.creator_instagram_campaign_post_links link
         where link.deal_id = selected.deal_id
           and link.connection_id = selected.connection_id
       ))
  ), candidates as (
    select * from feed_rows
    union all select * from saved_only_rows
    union all select * from placeholder_rows
  )
  select candidates.deal_id, candidates.connection_id,
    candidates.account_display_name, candidates.connection_state,
    candidates.has_video_list_scope, candidates.sync_state,
    candidates.last_success_at, candidates.content_id, candidates.content_url,
    candidates.content_created_at, candidates.linked_at, candidates.is_late,
    candidates.is_in_latest_sync, candidates.provider
  from candidates
  order by candidates.account_display_name,
    candidates.content_created_at desc nulls last,
    candidates.content_id nulls last;
end;
$$;

commit;

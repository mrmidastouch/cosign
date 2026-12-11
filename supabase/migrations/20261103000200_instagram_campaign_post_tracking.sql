-- Owner-authorized Instagram media feed and campaign matching.
-- Only the Creator's own API-returned post ID, permalink, media type, and
-- publish time are retained. Tokens remain in the existing encrypted table.
-- Both sync and linking are default-off until Meta access and Staging are accepted.

begin;

create table cosign_private.instagram_campaign_media_sync_state (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  last_attempt_at timestamptz,
  last_success_at timestamptz,
  state text not null default 'never_synced'
    check (state in ('never_synced', 'syncing', 'ready', 'partial', 'unavailable')),
  failure_code text check (failure_code is null or failure_code in (
    'permission_revoked', 'token_expired', 'provider_error'
  )),
  lease_id uuid,
  constraint instagram_campaign_media_sync_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.instagram_campaign_media_sync_state enable row level security;
revoke all on cosign_private.instagram_campaign_media_sync_state
  from public, anon, authenticated, service_role;

create table cosign_private.instagram_campaign_media_snapshots (
  connection_id uuid not null,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  content_id text not null check (content_id ~ '^[0-9]{1,32}$'),
  content_url text not null check (
    content_url ~ '^https://www[.]instagram[.]com/(p|reel|tv)/[A-Za-z0-9_-]+/?$'
  ),
  media_type text not null check (media_type in ('IMAGE', 'VIDEO', 'CAROUSEL_ALBUM')),
  content_created_at timestamptz not null,
  retrieved_at timestamptz not null,
  verified boolean not null default true check (verified),
  primary key (connection_id, content_id),
  constraint instagram_campaign_media_snapshot_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index instagram_campaign_media_snapshot_recent_idx
  on cosign_private.instagram_campaign_media_snapshots
    (creator_user_id, connection_id, content_created_at desc);
alter table cosign_private.instagram_campaign_media_snapshots enable row level security;
revoke all on cosign_private.instagram_campaign_media_snapshots
  from public, anon, authenticated, service_role;

create table cosign_private.creator_instagram_campaign_post_links (
  deal_id uuid not null references public.deals (id) on delete cascade,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  connection_id uuid not null,
  provider_content_id text not null check (provider_content_id ~ '^[0-9]{1,32}$'),
  provider_content_url text not null check (
    provider_content_url ~ '^https://www[.]instagram[.]com/(p|reel|tv)/[A-Za-z0-9_-]+/?$'
  ),
  published_at timestamptz not null,
  provider_verified boolean not null default true check (provider_verified),
  linked_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint creator_instagram_campaign_post_links_deal_content_key
    unique (deal_id, provider_content_id),
  constraint creator_instagram_campaign_post_links_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index creator_instagram_campaign_post_links_owner_deal_idx
  on cosign_private.creator_instagram_campaign_post_links
    (creator_user_id, deal_id, linked_at desc);
alter table cosign_private.creator_instagram_campaign_post_links enable row level security;
revoke all on cosign_private.creator_instagram_campaign_post_links
  from public, anon, authenticated, service_role;

create table cosign_private.creator_instagram_campaign_post_link_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  deal_id uuid not null references public.deals (id) on delete cascade,
  connection_id uuid not null,
  provider_content_id text not null check (provider_content_id ~ '^[0-9]{1,32}$'),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id),
  constraint creator_instagram_post_requests_connection_owner_fk
    foreign key (connection_id, actor_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.creator_instagram_campaign_post_link_requests enable row level security;
revoke all on cosign_private.creator_instagram_campaign_post_link_requests
  from public, anon, authenticated, service_role;

drop function public.list_my_creator_campaign_deadlines(timestamptz, uuid, integer);

create function public.list_my_creator_campaign_deadlines(
  p_before_due_at timestamptz default null,
  p_before_deal_id uuid default null,
  p_limit integer default 30
)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  due_at timestamptz,
  deal_stage public.cosign_deal_stage,
  title text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text,
  post_tracking_eligible boolean,
  linked_post_count integer,
  post_tracking_platform text
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_due_at is null) <> (p_before_deal_id is null) then
    raise exception 'invalid_creator_calendar_query' using errcode = '22023';
  end if;
  return query
  select deal.id, deal.campaign_id, deal.campaign_version, version.due_at,
    deal.stage, version.title, brand.id, brand.handle, brand.display_name,
    exists (
      select 1
      from public.campaign_ugc_details ugc
      join public.application_account_selections selection
        on selection.application_id = deal.application_id
      join public.creator_social_connections connection
        on connection.id = selection.connection_id
        and connection.creator_user_id = deal.creator_user_id
      where ugc.campaign_id = deal.campaign_id
        and ugc.version = deal.campaign_version
        and ugc.creator_account_setup = 'existing_account'
        and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
          'creator posts to an existing account'
        and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) in ('tiktok', 'instagram')
        and connection.platform::text =
          pg_catalog.lower(pg_catalog.btrim(ugc.required_platform))
    ),
    ((select pg_catalog.count(*)::integer
        from cosign_private.creator_campaign_post_links link
        where link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id
          and link.provider_verified)
      + (select pg_catalog.count(*)::integer
        from cosign_private.creator_instagram_campaign_post_links link
        where link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id
          and link.provider_verified))
    , (select pg_catalog.lower(pg_catalog.btrim(ugc.required_platform))
        from public.campaign_ugc_details ugc
        join public.application_account_selections selection
          on selection.application_id = deal.application_id
        join public.creator_social_connections connection
          on connection.id = selection.connection_id
          and connection.creator_user_id = deal.creator_user_id
        where ugc.campaign_id = deal.campaign_id
          and ugc.version = deal.campaign_version
          and ugc.creator_account_setup = 'existing_account'
          and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
            'creator posts to an existing account'
          and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) in ('tiktok', 'instagram')
          and connection.platform::text =
            pg_catalog.lower(pg_catalog.btrim(ugc.required_platform))
        limit 1)
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  join public.brand_workspaces workspace on workspace.id = deal.brand_workspace_id
  join public.profiles brand
    on brand.id = workspace.profile_id and brand.kind = 'brand'::public.cosign_profile_kind
  where deal.creator_user_id = v_actor
    and deal.stage in (
      'signed_pre_start'::public.cosign_deal_stage,
      'in_progress'::public.cosign_deal_stage,
      'creator_marked_complete'::public.cosign_deal_stage,
      'brand_dispute'::public.cosign_deal_stage
    )
    and version.due_at is not null
    and (p_before_due_at is null or (version.due_at, deal.id) > (p_before_due_at, p_before_deal_id))
  order by version.due_at, deal.id
  limit p_limit;
end;
$$;
revoke all on function public.list_my_creator_campaign_deadlines(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_campaign_deadlines(timestamptz, uuid, integer)
  to authenticated;

create function cosign_private.clear_instagram_campaign_media_on_disconnect()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.platform = 'instagram'
      and new.state in ('disconnected', 'revoked')
      and old.state not in ('disconnected', 'revoked') then
    delete from cosign_private.instagram_campaign_media_sync_state sync
      where sync.connection_id = new.id and sync.creator_user_id = new.creator_user_id;
    delete from cosign_private.instagram_campaign_media_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.clear_instagram_campaign_media_on_disconnect()
  from public, anon, authenticated, service_role;
create trigger clear_instagram_campaign_media_on_disconnect
  after update of state on public.creator_social_connections
  for each row execute function cosign_private.clear_instagram_campaign_media_on_disconnect();

create function public.begin_instagram_media_sync(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.instagram_connection_credentials%rowtype;
  v_sync cosign_private.instagram_campaign_media_sync_state%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_lease uuid := pg_catalog.gen_random_uuid();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_instagram_media_sync' using errcode = '22023';
  end if;
  select * into v_connection
    from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    for update;
  if not found then
    return pg_catalog.jsonb_build_object('status', 'connection_unavailable');
  end if;
  select * into v_credentials
    from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.granted_scopes @> array['instagram_business_basic']::text[];
  if not found then
    return pg_catalog.jsonb_build_object('status', 'permission_unavailable');
  end if;
  insert into cosign_private.instagram_campaign_media_sync_state (connection_id, creator_user_id)
    values (p_connection_id, p_creator_user_id)
    on conflict (connection_id) do nothing;
  select * into v_sync
    from cosign_private.instagram_campaign_media_sync_state sync
    where sync.connection_id = p_connection_id and sync.creator_user_id = p_creator_user_id
    for update;
  if v_sync.state = 'syncing'
      and v_sync.last_attempt_at > v_now - interval '30 seconds' then
    return pg_catalog.jsonb_build_object('status', 'sync_in_progress');
  end if;
  if v_sync.state <> 'syncing'
      and v_sync.last_attempt_at > v_now - interval '2 minutes' then
    return pg_catalog.jsonb_build_object('status', 'rate_limited');
  end if;
  update cosign_private.instagram_campaign_media_sync_state sync
    set last_attempt_at = v_now, state = 'syncing', failure_code = null,
        lease_id = v_lease
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id;
  return pg_catalog.jsonb_build_object(
    'status', 'ready',
    'lease_id', v_lease,
    'provider_account_id', v_connection.provider_account_id,
    'app_scoped_user_id', v_credentials.app_scoped_user_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at,
    'granted_scopes', v_credentials.granted_scopes
  );
end;
$$;
revoke all on function public.begin_instagram_media_sync(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_instagram_media_sync(uuid, uuid) to service_role;

create function public.finish_instagram_media_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_lease_id uuid,
  p_media jsonb,
  p_coverage text,
  p_retrieved_at timestamptz
)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_count integer;
  v_unique_count integer;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_lease_id is null
      or p_coverage not in ('ready', 'partial') or p_retrieved_at is null
      or p_retrieved_at < v_now - interval '10 minutes'
      or p_retrieved_at > v_now + interval '1 minute'
      or pg_catalog.jsonb_typeof(p_media) <> 'array'
      or pg_catalog.jsonb_array_length(p_media) > 200 then
    raise exception 'invalid_instagram_media_snapshot' using errcode = '22023';
  end if;
  select pg_catalog.count(*)::integer,
         pg_catalog.count(distinct item.value ->> 'content_id')::integer
    into v_count, v_unique_count
    from pg_catalog.jsonb_array_elements(p_media) item(value);
  if exists (
    select 1 from pg_catalog.jsonb_array_elements(p_media) item(value)
    where pg_catalog.jsonb_typeof(item.value) <> 'object'
      or pg_catalog.jsonb_typeof(item.value -> 'content_id') <> 'string'
      or item.value ->> 'content_id' !~ '^[0-9]{1,32}$'
      or pg_catalog.jsonb_typeof(item.value -> 'content_url') <> 'string'
      or item.value ->> 'content_url' !~ '^https://www[.]instagram[.]com/(p|reel|tv)/[A-Za-z0-9_-]+/?$'
      or item.value ->> 'media_type' not in ('IMAGE', 'VIDEO', 'CAROUSEL_ALBUM')
      or pg_catalog.jsonb_typeof(item.value -> 'content_created_at') <> 'string'
      or not pg_catalog.isfinite((item.value ->> 'content_created_at')::timestamptz)
  ) then
    raise exception 'invalid_instagram_media_snapshot' using errcode = '22023';
  end if;
  if v_count <> v_unique_count then
    raise exception 'duplicate_instagram_media_snapshot' using errcode = '22023';
  end if;

  perform 1 from cosign_private.instagram_campaign_media_sync_state sync
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id
      and sync.state = 'syncing'
      and sync.lease_id = p_lease_id
    for update;
  if not found or not exists (
    select 1 from public.creator_social_connections connection
    join cosign_private.instagram_connection_credentials credentials
      on credentials.connection_id = connection.id
      and credentials.creator_user_id = connection.creator_user_id
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
      and credentials.granted_scopes @> array['instagram_business_basic']::text[]
  ) then
    return false;
  end if;

  delete from cosign_private.instagram_campaign_media_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  insert into cosign_private.instagram_campaign_media_snapshots (
    connection_id, creator_user_id, content_id, content_url, media_type,
    content_created_at, retrieved_at, verified
  )
  select p_connection_id, p_creator_user_id,
    item.value ->> 'content_id', item.value ->> 'content_url',
    item.value ->> 'media_type',
    (item.value ->> 'content_created_at')::timestamptz,
    p_retrieved_at, true
  from pg_catalog.jsonb_array_elements(p_media) item(value);

  update cosign_private.instagram_campaign_media_sync_state sync
    set state = p_coverage, failure_code = null, last_success_at = p_retrieved_at,
        lease_id = null
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id
      and sync.lease_id = p_lease_id;
  return found;
end;
$$;
revoke all on function public.finish_instagram_media_sync(uuid, uuid, uuid, jsonb, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.finish_instagram_media_sync(uuid, uuid, uuid, jsonb, text, timestamptz)
  to service_role;

create function public.fail_instagram_media_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_lease_id uuid,
  p_failure_code text
)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_lease_id is null
      or p_failure_code not in ('permission_revoked', 'token_expired', 'provider_error') then
    raise exception 'invalid_instagram_media_failure' using errcode = '22023';
  end if;
  update cosign_private.instagram_campaign_media_sync_state sync
    set state = 'unavailable', failure_code = p_failure_code, lease_id = null
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id
      and sync.lease_id = p_lease_id;
  return found;
end;
$$;
revoke all on function public.fail_instagram_media_sync(uuid, uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.fail_instagram_media_sync(uuid, uuid, uuid, text) to service_role;

create function public.list_my_creator_instagram_campaign_post_candidates(p_deal_id uuid)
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
    select deal.id as deal_id, deal.creator_user_id, deal.application_id, version.due_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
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
      coalesce(credentials.granted_scopes @> array['instagram_business_basic']::text[]
        and connection.state in (
          'connected'::public.cosign_social_connection_state,
          'healthy'::public.cosign_social_connection_state,
          'permission_limited'::public.cosign_social_connection_state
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
    select selected.deal_id, selected.connection_id, selected.account_display_name,
      selected.connection_state, selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, snapshot.content_id, snapshot.content_url,
      snapshot.content_created_at, link.linked_at,
      (selected.due_at is not null and snapshot.content_created_at > selected.due_at),
      true, 'instagram'::text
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
    select selected.deal_id, selected.connection_id, selected.account_display_name,
      selected.connection_state, selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, link.provider_content_id, link.provider_content_url,
      link.published_at, link.linked_at,
      (selected.due_at is not null and link.published_at > selected.due_at),
      false, 'instagram'::text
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
    select selected.deal_id, selected.connection_id, selected.account_display_name,
      selected.connection_state, selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, null::text, null::text, null::timestamptz,
      null::timestamptz, false, false, 'instagram'::text
    from selected
    where not selected.has_video_list_scope
       or (not exists (
         select 1 from cosign_private.instagram_campaign_media_snapshots snapshot
         where snapshot.connection_id = selected.connection_id
           and snapshot.creator_user_id = selected.creator_user_id and snapshot.verified
       ) and not exists (
         select 1 from cosign_private.creator_instagram_campaign_post_links link
         where link.deal_id = selected.deal_id and link.connection_id = selected.connection_id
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
    candidates.content_created_at desc nulls last, candidates.content_id nulls last;
end;
$$;
revoke all on function public.list_my_creator_instagram_campaign_post_candidates(uuid)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_instagram_campaign_post_candidates(uuid)
  to authenticated;

create function public.link_my_creator_instagram_campaign_post(
  p_deal_id uuid,
  p_connection_id uuid,
  p_provider_content_id text,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  connection_id uuid,
  provider_content_id text,
  provider_content_url text,
  published_at timestamptz,
  linked_at timestamptz,
  is_late boolean,
  provider text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_prior cosign_private.creator_instagram_campaign_post_link_requests%rowtype;
  v_link cosign_private.creator_instagram_campaign_post_links%rowtype;
  v_content_url text;
  v_published_at timestamptz;
  v_due_at timestamptz;
  v_campaign_id uuid;
  v_workspace_id uuid;
  v_inserted integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_connection_id is null or p_request_id is null
      or p_provider_content_id is null or p_provider_content_id !~ '^[0-9]{1,32}$' then
    raise exception 'invalid_campaign_post_link' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:creator-instagram-post-link:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_prior
    from cosign_private.creator_instagram_campaign_post_link_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.deal_id <> p_deal_id or v_prior.connection_id <> p_connection_id
        or v_prior.provider_content_id <> p_provider_content_id then
      raise exception 'campaign_post_request_conflict' using errcode = '23505';
    end if;
    select * into v_link from cosign_private.creator_instagram_campaign_post_links link
      where link.deal_id = v_prior.deal_id and link.connection_id = v_prior.connection_id
        and link.provider_content_id = v_prior.provider_content_id
        and link.creator_user_id = v_actor;
    if not found then
      raise exception 'campaign_post_link_unavailable' using errcode = '55000';
    end if;
    select version.due_at into v_due_at
      from public.deals deal
      join public.campaign_versions version
        on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
      where deal.id = v_link.deal_id and deal.creator_user_id = v_actor;
    return query select v_link.deal_id, v_link.connection_id, v_link.provider_content_id,
      v_link.provider_content_url, v_link.published_at, v_link.linked_at,
      (v_due_at is not null and v_link.published_at > v_due_at), 'instagram'::text;
    return;
  end if;

  perform 1
    from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id and selection.connection_id = p_connection_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
    join cosign_private.instagram_connection_credentials credentials
      on credentials.connection_id = connection.id and credentials.creator_user_id = deal.creator_user_id
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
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
      and connection.platform = 'instagram'::public.cosign_social_platform
      and connection.state in (
        'connected'::public.cosign_social_connection_state,
        'healthy'::public.cosign_social_connection_state,
        'permission_limited'::public.cosign_social_connection_state
      )
      and credentials.granted_scopes @> array['instagram_business_basic']::text[]
    for update of deal;
  if not found then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;

  select snapshot.content_url, snapshot.content_created_at into v_content_url, v_published_at
    from cosign_private.instagram_campaign_media_snapshots snapshot
    where snapshot.creator_user_id = v_actor and snapshot.connection_id = p_connection_id
      and snapshot.content_id = p_provider_content_id and snapshot.verified
    for share;
  if not found then
    raise exception 'campaign_post_not_in_verified_provider_feed' using errcode = 'P0001';
  end if;

  select deal.campaign_id, deal.brand_workspace_id, version.due_at
    into v_campaign_id, v_workspace_id, v_due_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
    where deal.id = p_deal_id and deal.creator_user_id = v_actor;
  insert into cosign_private.creator_instagram_campaign_post_links (
    deal_id, creator_user_id, connection_id, provider_content_id,
    provider_content_url, published_at, provider_verified
  ) values (p_deal_id, v_actor, p_connection_id, p_provider_content_id,
    v_content_url, v_published_at, true)
  on conflict (deal_id, provider_content_id) do nothing;
  get diagnostics v_inserted = row_count;
  select * into v_link from cosign_private.creator_instagram_campaign_post_links link
    where link.deal_id = p_deal_id and link.provider_content_id = p_provider_content_id
      and link.creator_user_id = v_actor;
  if not found or v_link.connection_id <> p_connection_id then
    raise exception 'campaign_post_already_linked_to_deal' using errcode = '23505';
  end if;
  insert into cosign_private.creator_instagram_campaign_post_link_requests (
    actor_user_id, request_id, deal_id, connection_id, provider_content_id
  ) values (v_actor, p_request_id, p_deal_id, p_connection_id, p_provider_content_id);

  if v_inserted = 1 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'creator_campaign_post_linked', 'deal', p_deal_id, p_request_id,
      pg_catalog.jsonb_build_object('campaign_id', v_campaign_id, 'deal_id', p_deal_id,
        'connection_id', p_connection_id, 'provider', 'instagram',
        'provider_content_id', p_provider_content_id, 'published_at', v_published_at,
        'is_late', v_due_at is not null and v_published_at > v_due_at)
    );
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
      campaign_id, deal_id, brand_workspace_id, target_path, created_at
    )
    select membership.user_id, 'brand', 'campaign_post_linked', 'campaign_post_link',
      p_request_id, v_campaign_id, p_deal_id, v_workspace_id,
      '/brand/inbox/' || p_deal_id::text || '?workspace=' || v_workspace_id::text,
      v_link.linked_at
    from public.brand_memberships membership
    where membership.workspace_id = v_workspace_id and membership.revoked_at is null
      and (membership.role = 'owner' or exists (
        select 1 from public.brand_workspace_member_access access
        where access.workspace_id = membership.workspace_id
          and access.user_id = membership.user_id and access.can_approve_deliverables
          and exists (
            select 1 from public.brand_workspace_campaign_assignments assignment
            where assignment.workspace_id = membership.workspace_id
              and assignment.user_id = membership.user_id
              and assignment.campaign_id = v_campaign_id
          )
      ))
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  end if;

  return query select v_link.deal_id, v_link.connection_id, v_link.provider_content_id,
    v_link.provider_content_url, v_link.published_at, v_link.linked_at,
    (v_due_at is not null and v_link.published_at > v_due_at), 'instagram'::text;
end;
$$;
revoke all on function public.link_my_creator_instagram_campaign_post(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.link_my_creator_instagram_campaign_post(uuid, uuid, text, uuid)
  to authenticated;

create function public.list_brand_deal_creator_instagram_post_links(p_deal_id uuid)
returns table (
  deal_id uuid,
  tracking_eligible boolean,
  provider_content_id text,
  provider_content_url text,
  published_at timestamptz,
  linked_at timestamptz,
  is_late boolean,
  provider text
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_workspace_id uuid;
  v_campaign_id uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '22023';
  end if;
  select deal.brand_workspace_id, deal.campaign_id into v_workspace_id, v_campaign_id
    from public.deals deal where deal.id = p_deal_id;
  if v_workspace_id is null or v_campaign_id is null
      or not cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, v_actor, 'approve_deliverables', v_campaign_id
      ) then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'instagram'::public.cosign_social_platform
    where deal.id = p_deal_id
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'instagram'
  ) then return; end if;

  return query
  select deal.id, true, link.provider_content_id, link.provider_content_url,
    link.published_at, link.linked_at,
    coalesce(version.due_at is not null and link.published_at > version.due_at, false),
    'instagram'::text
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  join public.application_account_selections selection
    on selection.application_id = deal.application_id
  join public.creator_social_connections connection
    on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
    and connection.platform = 'instagram'::public.cosign_social_platform
  left join cosign_private.creator_instagram_campaign_post_links link
    on link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id
    and link.connection_id = connection.id and link.provider_verified
  where deal.id = p_deal_id
  order by link.linked_at desc nulls last, link.provider_content_id;
end;
$$;
revoke all on function public.list_brand_deal_creator_instagram_post_links(uuid)
  from public, anon, authenticated;
grant execute on function public.list_brand_deal_creator_instagram_post_links(uuid) to authenticated;

-- Extend the current owner export so Creator-owned sync snapshots and linked
-- Instagram references are included without ever exporting OAuth credentials.
alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_instagram_posts_base;
revoke all on function public.export_my_account_data_instagram_posts_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_data jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  v_export := public.export_my_account_data_instagram_posts_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);
  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-03.v1',
    'data', v_data || pg_catalog.jsonb_build_object(
      'creator_instagram_post_snapshots', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'content_url', snapshot.content_url,
          'media_type', snapshot.media_type,
          'published_at', snapshot.content_created_at,
          'retrieved_at', snapshot.retrieved_at,
          'provider_verified', snapshot.verified
        ) order by snapshot.content_created_at desc)
        from cosign_private.instagram_campaign_media_snapshots snapshot
        where snapshot.creator_user_id = v_actor
      ), '[]'::jsonb),
      'creator_campaign_linked_instagram_posts', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', deal.campaign_id,
          'campaign_version', deal.campaign_version,
          'deal_id', link.deal_id,
          'content_url', link.provider_content_url,
          'published_at', link.published_at,
          'linked_at', link.linked_at,
          'provider_verified', link.provider_verified
        ) order by link.linked_at desc)
        from cosign_private.creator_instagram_campaign_post_links link
        join public.deals deal on deal.id = link.deal_id
        where link.creator_user_id = v_actor
      ), '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-03.v1';

comment on function public.begin_instagram_media_sync(uuid, uuid) is
  'Service-role only; leases an owner-bound Instagram connection with the already-granted basic permission.';
comment on function public.finish_instagram_media_sync(uuid, uuid, uuid, jsonb, text, timestamptz) is
  'Persists only validated provider-returned Instagram media IDs, permalinks, media types, and publish times for an active lease.';
comment on function public.list_my_creator_instagram_campaign_post_candidates(uuid) is
  'Returns only verified Instagram posts from the account selected for this eligible accepted UGC deal, plus that Creator’s linked historical references.';
comment on function public.link_my_creator_instagram_campaign_post(uuid, uuid, text, uuid) is
  'Idempotently links a verified post from the exact selected Instagram account to the Creator’s eligible accepted deal; URL and timestamp come from server snapshots.';
comment on function public.list_brand_deal_creator_instagram_post_links(uuid) is
  'Returns only Creator-linked, provider-verified Instagram post references for the exact deal to Brand members assigned deliverable approval permission.';
comment on function public.export_my_account_data(uuid) is
  'Returns the signed-in owner’s explicit data allowlist, including owner-private Instagram post snapshots and linked campaign-post references but no provider credentials.';

commit;

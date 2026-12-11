-- Add verified YouTube campaign-post matching to the existing Creator
-- Calendar. Videos and publish dates come from YouTube's uploads playlist;
-- the app never accepts a typed URL or client-supplied timestamp.

begin;

create table cosign_private.youtube_campaign_media_sync_state (
  connection_id uuid primary key,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  last_attempt_at timestamptz,
  last_success_at timestamptz,
  state text not null default 'never_synced'
    check (state in ('never_synced', 'syncing', 'ready', 'partial', 'unavailable')),
  failure_code text check (failure_code is null or failure_code in (
    'permission_revoked', 'token_expired', 'provider_error'
  )),
  constraint youtube_campaign_media_sync_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.youtube_campaign_media_sync_state enable row level security;
revoke all on cosign_private.youtube_campaign_media_sync_state
  from public, anon, authenticated, service_role;

create table cosign_private.youtube_campaign_media_snapshots (
  connection_id uuid not null,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  video_id text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  video_url text not null check (
    video_url ~ '^https://www[.]youtube[.]com/watch[?]v=[A-Za-z0-9_-]{11}$'
  ),
  title text not null check (pg_catalog.length(title) between 1 and 200),
  published_at timestamptz not null,
  retrieved_at timestamptz not null default pg_catalog.clock_timestamp(),
  verified boolean not null default true check (verified),
  primary key (connection_id, video_id),
  constraint youtube_campaign_media_snapshot_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index youtube_campaign_media_snapshot_recent_idx
  on cosign_private.youtube_campaign_media_snapshots
    (creator_user_id, connection_id, published_at desc);
alter table cosign_private.youtube_campaign_media_snapshots enable row level security;
revoke all on cosign_private.youtube_campaign_media_snapshots
  from public, anon, authenticated, service_role;

create table cosign_private.creator_youtube_campaign_post_links (
  deal_id uuid not null references public.deals (id) on delete cascade,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  connection_id uuid not null,
  video_id text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  video_url text not null check (
    video_url ~ '^https://www[.]youtube[.]com/watch[?]v=[A-Za-z0-9_-]{11}$'
  ),
  published_at timestamptz not null,
  provider_verified boolean not null default true check (provider_verified),
  linked_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint creator_youtube_campaign_post_links_deal_video_key
    unique (deal_id, video_id),
  constraint creator_youtube_campaign_post_links_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index creator_youtube_campaign_post_links_owner_deal_idx
  on cosign_private.creator_youtube_campaign_post_links
    (creator_user_id, deal_id, linked_at desc);
alter table cosign_private.creator_youtube_campaign_post_links enable row level security;
revoke all on cosign_private.creator_youtube_campaign_post_links
  from public, anon, authenticated, service_role;

create table cosign_private.creator_youtube_campaign_post_link_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  deal_id uuid not null references public.deals (id) on delete cascade,
  connection_id uuid not null,
  video_id text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id),
  constraint creator_youtube_post_requests_connection_owner_fk
    foreign key (connection_id, actor_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.creator_youtube_campaign_post_link_requests enable row level security;
revoke all on cosign_private.creator_youtube_campaign_post_link_requests
  from public, anon, authenticated, service_role;

create function cosign_private.clear_youtube_campaign_media_on_disconnect()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.platform = 'youtube'
      and new.state in ('disconnected', 'revoked')
      and old.state not in ('disconnected', 'revoked') then
    delete from cosign_private.youtube_campaign_media_sync_state state
      where state.connection_id = new.id and state.creator_user_id = new.creator_user_id;
    delete from cosign_private.youtube_campaign_media_snapshots snapshot
      where snapshot.connection_id = new.id and snapshot.creator_user_id = new.creator_user_id;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.clear_youtube_campaign_media_on_disconnect()
  from public, anon, authenticated, service_role;
create trigger clear_youtube_campaign_media_on_disconnect
  after update of state on public.creator_social_connections
  for each row execute function cosign_private.clear_youtube_campaign_media_on_disconnect();

create function public.begin_youtube_campaign_media_sync(
  p_creator_user_id uuid, p_connection_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_connection public.creator_social_connections%rowtype;
  v_credentials cosign_private.youtube_connection_credentials%rowtype;
  v_sync_state cosign_private.youtube_campaign_media_sync_state%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_youtube_campaign_media_sync' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:youtube-campaign-media:' || p_connection_id::text, 0
  ));
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube'
      and connection.state in ('connected', 'healthy')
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
    'https://www.googleapis.com/auth/youtube.readonly'
  ]::text[]) then
    return pg_catalog.jsonb_build_object('status', 'permission_required');
  end if;
  select * into v_sync_state from cosign_private.youtube_campaign_media_sync_state sync
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id
    for update;
  if found and v_sync_state.state = 'syncing'
      and v_sync_state.last_attempt_at > pg_catalog.clock_timestamp() - interval '3 minutes' then
    return pg_catalog.jsonb_build_object('status', 'sync_in_progress');
  end if;
  if found and v_sync_state.last_attempt_at > pg_catalog.clock_timestamp() - interval '30 seconds' then
    return pg_catalog.jsonb_build_object('status', 'rate_limited');
  end if;
  insert into cosign_private.youtube_campaign_media_sync_state (
    connection_id, creator_user_id, state, last_attempt_at
  ) values (p_connection_id, p_creator_user_id, 'syncing', pg_catalog.clock_timestamp())
  on conflict (connection_id) do update set
    state = 'syncing', failure_code = null,
    last_attempt_at = pg_catalog.clock_timestamp();
  return pg_catalog.jsonb_build_object(
    'status', 'ready', 'channel_id', v_credentials.channel_id,
    'encrypted_tokens', v_credentials.encrypted_tokens,
    'nonce', v_credentials.nonce,
    'access_expires_at', v_credentials.access_expires_at
  );
end;
$$;
revoke all on function public.begin_youtube_campaign_media_sync(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_youtube_campaign_media_sync(uuid, uuid)
  to service_role;

create function public.record_youtube_campaign_media_snapshot(
  p_creator_user_id uuid, p_connection_id uuid, p_channel_id text,
  p_rows jsonb, p_coverage text
)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_count integer;
  v_connection public.creator_social_connections%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_youtube_campaign_media_snapshot' using errcode = '22023';
  end if;
  if p_channel_id is null or p_channel_id !~ '^[A-Za-z0-9_-]{1,64}$'
      or p_rows is null or pg_catalog.jsonb_typeof(p_rows) <> 'array'
      or pg_catalog.jsonb_array_length(p_rows) > 200
      or p_coverage not in ('ready', 'partial') then
    raise exception 'invalid_youtube_campaign_media_snapshot' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:youtube-campaign-media:' || p_connection_id::text, 0
  ));
  -- Serialize against disconnect: if a disconnect wins this row lock, the
  -- subsequent credential check fails; if this sync wins, the disconnect
  -- trigger clears the snapshot after this transaction commits.
  select * into v_connection from public.creator_social_connections connection
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube'
      and connection.state in ('connected', 'healthy')
    for update;
  if v_connection.id is null or not exists (
    select 1 from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.channel_id = p_channel_id
      and credentials.granted_scopes @> array[
        'https://www.googleapis.com/auth/youtube.readonly'
      ]::text[]
  ) then
    raise exception 'youtube_connection_unavailable' using errcode = '42501';
  end if;
  delete from cosign_private.youtube_campaign_media_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  insert into cosign_private.youtube_campaign_media_snapshots (
    connection_id, creator_user_id, video_id, video_url, title, published_at
  )
  select p_connection_id, p_creator_user_id, rows.video_id,
    'https://www.youtube.com/watch?v=' || rows.video_id,
    rows.title, rows.published_at
  from pg_catalog.jsonb_to_recordset(p_rows) as rows(
    video_id text, title text, published_at timestamptz
  )
  where rows.video_id ~ '^[A-Za-z0-9_-]{11}$'
    and rows.title is not null and pg_catalog.length(rows.title) between 1 and 200
    and rows.published_at is not null and rows.published_at <= pg_catalog.clock_timestamp();
  get diagnostics v_count = row_count;
  if v_count <> pg_catalog.jsonb_array_length(p_rows) then
    raise exception 'invalid_youtube_campaign_media_rows' using errcode = '22023';
  end if;
  insert into cosign_private.youtube_campaign_media_sync_state (
    connection_id, creator_user_id, state, failure_code, last_success_at
  ) values (
    p_connection_id, p_creator_user_id, p_coverage, null, pg_catalog.clock_timestamp()
  ) on conflict (connection_id) do update set
    state = excluded.state, failure_code = null,
    last_success_at = excluded.last_success_at;
  update public.creator_social_connections connection
    set last_synced_at = pg_catalog.clock_timestamp()
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube';
  return v_count;
end;
$$;
revoke all on function public.record_youtube_campaign_media_snapshot(uuid, uuid, text, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.record_youtube_campaign_media_snapshot(uuid, uuid, text, jsonb, text)
  to service_role;

create function public.fail_youtube_campaign_media_sync(
  p_creator_user_id uuid, p_connection_id uuid, p_failure_code text
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_youtube_campaign_media_sync' using errcode = '22023';
  end if;
  if p_failure_code not in ('permission_revoked', 'token_expired', 'provider_error') then
    raise exception 'invalid_youtube_campaign_media_failure' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:youtube-campaign-media:' || p_connection_id::text, 0
  ));
  update cosign_private.youtube_campaign_media_sync_state state
    set state = 'unavailable', failure_code = p_failure_code
    where state.connection_id = p_connection_id
      and state.creator_user_id = p_creator_user_id
      and state.state = 'syncing';
  get diagnostics v_count = row_count;
  if v_count = 1 and p_failure_code = 'permission_revoked' then
    delete from cosign_private.youtube_campaign_media_snapshots snapshot
      where snapshot.connection_id = p_connection_id
        and snapshot.creator_user_id = p_creator_user_id;
    update public.creator_social_connections connection
      set state = 'permission_limited'
      where connection.id = p_connection_id
        and connection.creator_user_id = p_creator_user_id
        and connection.platform = 'youtube'
        and connection.state in ('connected', 'healthy');
  end if;
  return v_count = 1;
end;
$$;
revoke all on function public.fail_youtube_campaign_media_sync(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.fail_youtube_campaign_media_sync(uuid, uuid, text)
  to service_role;

create function public.list_my_creator_youtube_campaign_post_candidates(p_deal_id uuid)
returns table (
  deal_id uuid, connection_id uuid, account_display_name text,
  connection_state text, has_video_list_scope boolean, sync_state text,
  last_success_at timestamptz, provider_content_id text,
  provider_content_url text, published_at timestamptz, linked_at timestamptz,
  is_late boolean, is_in_latest_sync boolean, provider text,
  provider_content_title text
)
language plpgsql stable security definer set search_path = '' as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or not exists (
    select 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      ) and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'youtube'
  ) then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;
  return query
  with selected as (
    select deal.id as deal_id, deal.creator_user_id, version.due_at,
      connection.id as connection_id,
      coalesce(nullif(pg_catalog.btrim(connection.display_handle), ''),
        'Connected YouTube channel') as account_display_name,
      connection.state::text as connection_state,
      coalesce(credentials.granted_scopes @> array[
        'https://www.googleapis.com/auth/youtube.readonly'
      ]::text[] and connection.state in (
        'connected'::public.cosign_social_connection_state,
        'healthy'::public.cosign_social_connection_state
      ), false) as has_scope,
      coalesce(sync.state, 'never_synced') as sync_state,
      sync.last_success_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'youtube'::public.cosign_social_platform
    left join cosign_private.youtube_connection_credentials credentials
      on credentials.connection_id = connection.id
      and credentials.creator_user_id = deal.creator_user_id
    left join cosign_private.youtube_campaign_media_sync_state sync
      on sync.connection_id = connection.id
      and sync.creator_user_id = deal.creator_user_id
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
  ), feed_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_scope, selected.sync_state, selected.last_success_at,
      snapshot.video_id as video_id, snapshot.video_url as video_url,
      snapshot.published_at as published_at,
      link.linked_at,
      (selected.due_at is not null and snapshot.published_at > selected.due_at) as is_late,
      true as is_in_latest_sync, 'youtube'::text as provider,
      snapshot.title as provider_content_title
    from selected
    join cosign_private.youtube_campaign_media_snapshots snapshot
      on snapshot.connection_id = selected.connection_id
      and snapshot.creator_user_id = selected.creator_user_id
      and snapshot.verified
    left join cosign_private.creator_youtube_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.creator_user_id = selected.creator_user_id
      and link.video_id = snapshot.video_id
    where selected.has_scope or link.linked_at is not null
  ), saved_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_scope, selected.sync_state, selected.last_success_at,
      link.video_id, link.video_url, link.published_at, link.linked_at,
      (selected.due_at is not null and link.published_at > selected.due_at),
      false, 'youtube'::text, snapshot.title
    from selected
    join cosign_private.creator_youtube_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.creator_user_id = selected.creator_user_id
    left join cosign_private.youtube_campaign_media_snapshots snapshot
      on snapshot.connection_id = link.connection_id
      and snapshot.creator_user_id = link.creator_user_id
      and snapshot.video_id = link.video_id and snapshot.verified
    where not exists (
      select 1 from cosign_private.youtube_campaign_media_snapshots latest
      where latest.connection_id = link.connection_id
        and latest.creator_user_id = link.creator_user_id
        and latest.video_id = link.video_id and latest.verified
    )
  ), placeholder_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_scope, selected.sync_state, selected.last_success_at,
      null::text, null::text, null::timestamptz, null::timestamptz,
      false, false, 'youtube'::text, null::text
    from selected
    where not selected.has_scope or (
      not exists (select 1 from cosign_private.youtube_campaign_media_snapshots snapshot
        where snapshot.connection_id = selected.connection_id
          and snapshot.creator_user_id = selected.creator_user_id and snapshot.verified)
      and not exists (select 1 from cosign_private.creator_youtube_campaign_post_links link
        where link.deal_id = selected.deal_id and link.connection_id = selected.connection_id)
    )
  )
  select candidates.deal_id, candidates.connection_id,
    candidates.account_display_name, candidates.connection_state,
    candidates.has_scope, candidates.sync_state, candidates.last_success_at,
    candidates.video_id, candidates.video_url, candidates.published_at,
    candidates.linked_at, candidates.is_late, candidates.is_in_latest_sync,
    candidates.provider, candidates.provider_content_title
  from (
    select * from feed_rows union all select * from saved_rows
    union all select * from placeholder_rows
  ) candidates
  order by candidates.account_display_name, candidates.published_at desc nulls last,
    candidates.video_id nulls last;
end;
$$;
revoke all on function public.list_my_creator_youtube_campaign_post_candidates(uuid)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_youtube_campaign_post_candidates(uuid)
  to authenticated;

create function public.link_my_creator_youtube_campaign_post(
  p_deal_id uuid, p_connection_id uuid, p_video_id text, p_request_id uuid
)
returns table (
  deal_id uuid, connection_id uuid, provider_content_id text,
  provider_content_url text, published_at timestamptz, linked_at timestamptz,
  is_late boolean, provider text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_prior cosign_private.creator_youtube_campaign_post_link_requests%rowtype;
  v_link cosign_private.creator_youtube_campaign_post_links%rowtype;
  v_url text; v_published_at timestamptz; v_due_at timestamptz;
  v_campaign_id uuid; v_workspace_id uuid; v_inserted integer;
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if p_deal_id is null or p_connection_id is null or p_request_id is null
      or p_video_id is null or p_video_id !~ '^[A-Za-z0-9_-]{11}$' then
    raise exception 'invalid_campaign_post_link' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:creator-youtube-post-link:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_prior from cosign_private.creator_youtube_campaign_post_link_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.deal_id <> p_deal_id or v_prior.connection_id <> p_connection_id
        or v_prior.video_id <> p_video_id then
      raise exception 'campaign_post_request_conflict' using errcode = '23505';
    end if;
    select * into v_link from cosign_private.creator_youtube_campaign_post_links link
      where link.deal_id = v_prior.deal_id and link.connection_id = v_prior.connection_id
        and link.video_id = v_prior.video_id and link.creator_user_id = v_actor;
    if not found then raise exception 'campaign_post_link_unavailable' using errcode = '55000'; end if;
    select version.due_at into v_due_at from public.deals deal
      join public.campaign_versions version
        on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
      where deal.id = v_link.deal_id and deal.creator_user_id = v_actor;
    return query select v_link.deal_id, v_link.connection_id, v_link.video_id,
      v_link.video_url, v_link.published_at, v_link.linked_at,
      (v_due_at is not null and v_link.published_at > v_due_at), 'youtube'::text;
    return;
  end if;
  perform 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id and selection.connection_id = p_connection_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
    join cosign_private.youtube_connection_credentials credentials
      on credentials.connection_id = connection.id and credentials.creator_user_id = deal.creator_user_id
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      ) and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'youtube'
      and connection.platform = 'youtube'::public.cosign_social_platform
      and connection.state in (
        'connected'::public.cosign_social_connection_state,
        'healthy'::public.cosign_social_connection_state
      ) and credentials.granted_scopes @> array[
        'https://www.googleapis.com/auth/youtube.readonly'
      ]::text[]
    for update of deal;
  if not found then raise exception 'campaign_post_tracking_unavailable' using errcode = '42501'; end if;
  select snapshot.video_url, snapshot.published_at into v_url, v_published_at
    from cosign_private.youtube_campaign_media_snapshots snapshot
    where snapshot.creator_user_id = v_actor and snapshot.connection_id = p_connection_id
      and snapshot.video_id = p_video_id and snapshot.verified
    for share;
  if not found then raise exception 'campaign_post_not_in_verified_provider_feed' using errcode = 'P0001'; end if;
  select deal.campaign_id, deal.brand_workspace_id, version.due_at
    into v_campaign_id, v_workspace_id, v_due_at
    from public.deals deal join public.campaign_versions version
      on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
    where deal.id = p_deal_id and deal.creator_user_id = v_actor;
  insert into cosign_private.creator_youtube_campaign_post_links (
    deal_id, creator_user_id, connection_id, video_id, video_url, published_at
  ) values (p_deal_id, v_actor, p_connection_id, p_video_id, v_url, v_published_at)
  on conflict on constraint creator_youtube_campaign_post_links_deal_video_key do nothing;
  get diagnostics v_inserted = row_count;
  select * into v_link from cosign_private.creator_youtube_campaign_post_links link
    where link.deal_id = p_deal_id and link.video_id = p_video_id
      and link.creator_user_id = v_actor;
  if not found or v_link.connection_id <> p_connection_id then
    raise exception 'campaign_post_already_linked_to_deal' using errcode = '23505';
  end if;
  insert into cosign_private.creator_youtube_campaign_post_link_requests (
    actor_user_id, request_id, deal_id, connection_id, video_id
  ) values (v_actor, p_request_id, p_deal_id, p_connection_id, p_video_id);
  if v_inserted = 1 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (v_actor, 'creator_campaign_post_linked', 'deal', p_deal_id, p_request_id,
      pg_catalog.jsonb_build_object('campaign_id', v_campaign_id, 'deal_id', p_deal_id,
        'connection_id', p_connection_id, 'provider', 'youtube', 'provider_content_id', p_video_id,
        'published_at', v_published_at, 'is_late', v_due_at is not null and v_published_at > v_due_at));
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
      campaign_id, deal_id, brand_workspace_id, target_path, created_at
    )
    select membership.user_id, 'brand', 'campaign_post_linked', 'campaign_post_link',
      p_request_id, v_campaign_id, p_deal_id, v_workspace_id,
      '/brand/inbox/' || p_deal_id::text || '?workspace=' || v_workspace_id::text, v_link.linked_at
    from public.brand_memberships membership
    where membership.workspace_id = v_workspace_id and membership.revoked_at is null
      and (membership.role = 'owner' or exists (
        select 1 from public.brand_workspace_member_access access
        where access.workspace_id = membership.workspace_id
          and access.user_id = membership.user_id and access.can_approve_deliverables
          and exists (
            select 1 from public.brand_workspace_campaign_assignments assignment
            where assignment.workspace_id = membership.workspace_id
              and assignment.user_id = membership.user_id and assignment.campaign_id = v_campaign_id
          )
      ))
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  end if;
  return query select v_link.deal_id, v_link.connection_id, v_link.video_id,
    v_link.video_url, v_link.published_at, v_link.linked_at,
    (v_due_at is not null and v_link.published_at > v_due_at), 'youtube'::text;
end;
$$;
revoke all on function public.link_my_creator_youtube_campaign_post(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.link_my_creator_youtube_campaign_post(uuid, uuid, text, uuid)
  to authenticated;

create function public.list_brand_deal_creator_youtube_post_links(p_deal_id uuid)
returns table (
  deal_id uuid, tracking_eligible boolean, provider_content_id text,
  provider_content_url text, published_at timestamptz, linked_at timestamptz,
  is_late boolean, provider text
)
language plpgsql stable security definer set search_path = '' as $$
declare v_actor uuid := auth.uid(); v_workspace_id uuid; v_campaign_id uuid;
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if p_deal_id is null then raise exception 'campaign_post_tracking_unavailable' using errcode = '22023'; end if;
  select deal.brand_workspace_id, deal.campaign_id into v_workspace_id, v_campaign_id
    from public.deals deal where deal.id = p_deal_id;
  if v_workspace_id is null or v_campaign_id is null
      or not cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, v_actor, 'approve_deliverables', v_campaign_id
      ) then raise exception 'campaign_post_tracking_unavailable' using errcode = '42501'; end if;
  if not exists (
    select 1 from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
    join public.application_account_selections selection on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'youtube'::public.cosign_social_platform
    where deal.id = p_deal_id and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'youtube'
  ) then return; end if;
  return query
  select deal.id, true, link.video_id, link.video_url, link.published_at,
    link.linked_at, coalesce(version.due_at is not null and link.published_at > version.due_at, false),
    'youtube'::text
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  join public.application_account_selections selection on selection.application_id = deal.application_id
  join public.creator_social_connections connection
    on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
    and connection.platform = 'youtube'::public.cosign_social_platform
  left join cosign_private.creator_youtube_campaign_post_links link
    on link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id
    and link.connection_id = connection.id and link.provider_verified
  where deal.id = p_deal_id
  order by link.linked_at desc nulls last, link.video_id;
end;
$$;
revoke all on function public.list_brand_deal_creator_youtube_post_links(uuid)
  from public, anon, authenticated;
grant execute on function public.list_brand_deal_creator_youtube_post_links(uuid)
  to authenticated;

-- Extend the calendar's supported platforms and counters without changing its
-- owner scope, cursor contract, or eligible deal stages.
create or replace function public.list_my_creator_campaign_deadlines(
  p_before_due_at timestamptz default null,
  p_before_deal_id uuid default null,
  p_limit integer default 30
)
returns table (
  deal_id uuid, campaign_id uuid, campaign_version integer, due_at timestamptz,
  deal_stage public.cosign_deal_stage, title text, brand_profile_id uuid,
  brand_handle text, brand_display_name text, post_tracking_eligible boolean,
  linked_post_count integer, post_tracking_platform text
)
language plpgsql stable security definer set search_path = '' as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_due_at is null) <> (p_before_deal_id is null) then
    raise exception 'invalid_creator_calendar_query' using errcode = '22023';
  end if;
  return query
  select deal.id, deal.campaign_id, deal.campaign_version, version.due_at,
    deal.stage, version.title, brand.id, brand.handle, brand.display_name,
    tracked.platform is not null,
    (select count(*)::integer from cosign_private.creator_campaign_post_links link
      where link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id and link.provider_verified)
      + (select count(*)::integer from cosign_private.creator_instagram_campaign_post_links link
      where link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id and link.provider_verified)
      + (select count(*)::integer from cosign_private.creator_youtube_campaign_post_links link
      where link.deal_id = deal.id and link.creator_user_id = deal.creator_user_id and link.provider_verified),
    tracked.platform
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  join public.brand_workspaces workspace on workspace.id = deal.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
    and brand.kind = 'brand'::public.cosign_profile_kind
  left join lateral (
    select pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) as platform
    from public.campaign_ugc_details ugc
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id and connection.creator_user_id = deal.creator_user_id
      and connection.platform::text = pg_catalog.lower(pg_catalog.btrim(ugc.required_platform))
    where ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) = 'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) in ('tiktok', 'instagram', 'youtube')
    limit 1
  ) tracked on true
  where deal.creator_user_id = v_actor
    and deal.stage in (
      'signed_pre_start'::public.cosign_deal_stage,
      'in_progress'::public.cosign_deal_stage,
      'creator_marked_complete'::public.cosign_deal_stage,
      'brand_dispute'::public.cosign_deal_stage
    ) and version.due_at is not null
    and (p_before_due_at is null or (version.due_at, deal.id) > (p_before_due_at, p_before_deal_id))
  order by version.due_at, deal.id limit p_limit;
end;
$$;
revoke all on function public.list_my_creator_campaign_deadlines(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_campaign_deadlines(timestamptz, uuid, integer)
  to authenticated;

-- Add YouTube feed and the Creator's linked references to the same explicit
-- export allowlist; never export channel IDs or OAuth credentials.
alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_youtube_posts_base;
revoke all on function public.export_my_account_data_youtube_posts_base(uuid)
  from public, anon, authenticated;
create function public.export_my_account_data(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_actor uuid := auth.uid(); v_export jsonb; v_data jsonb;
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  v_export := public.export_my_account_data_youtube_posts_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);
  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-13.v1',
    'data', v_data || pg_catalog.jsonb_build_object(
      'creator_youtube_post_snapshots', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'video_url', snapshot.video_url, 'title', snapshot.title,
          'published_at', snapshot.published_at, 'retrieved_at', snapshot.retrieved_at,
          'provider_verified', snapshot.verified
        ) order by snapshot.published_at desc)
        from cosign_private.youtube_campaign_media_snapshots snapshot
        where snapshot.creator_user_id = v_actor
      ), '[]'::jsonb),
      'creator_campaign_linked_youtube_posts', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', deal.campaign_id, 'campaign_version', deal.campaign_version,
          'deal_id', link.deal_id, 'video_url', link.video_url,
          'published_at', link.published_at, 'linked_at', link.linked_at,
          'provider_verified', link.provider_verified
        ) order by link.linked_at desc)
        from cosign_private.creator_youtube_campaign_post_links link
        join public.deals deal on deal.id = link.deal_id
        where link.creator_user_id = v_actor
      ), '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.export_my_account_data(uuid) from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-13.v1';

-- Match the connection-before-cache lock order used by sync. Marking the
-- connection disconnected first fires the cache-clearing trigger before the
-- remaining analytics credentials are removed.
create or replace function public.finish_youtube_disconnect(
  p_creator_user_id uuid, p_connection_id uuid
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null then
    raise exception 'invalid_youtube_disconnect' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:youtube-campaign-media:' || p_connection_id::text, 0
  ));
  delete from cosign_private.youtube_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  delete from cosign_private.youtube_performance_sync_state sync_state
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  delete from cosign_private.youtube_campaign_media_sync_state sync_state
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  delete from cosign_private.youtube_campaign_media_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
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

comment on function public.list_my_creator_youtube_campaign_post_candidates(uuid) is
  'Returns only verified YouTube uploads from the account selected for the eligible accepted UGC deal and the Creator’s linked historical references.';
comment on function public.link_my_creator_youtube_campaign_post(uuid, uuid, text, uuid) is
  'Idempotently links only a verified YouTube upload from the exact selected account; URL and publish time come from the server provider snapshot.';
comment on function public.list_brand_deal_creator_youtube_post_links(uuid) is
  'Returns only Creator-linked verified YouTube posts for the exact deal to Brand members authorized to approve deliverables.';
comment on function public.export_my_account_data(uuid) is
  'Owner-scoped account export includes verified YouTube post snapshots and linked campaign-post references without channel identifiers or OAuth credentials.';

commit;

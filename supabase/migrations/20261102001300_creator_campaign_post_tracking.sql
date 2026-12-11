-- Let Creators attach verified TikTok videos from the provider feed to an
-- accepted UGC campaign whose pinned brief explicitly requires an existing
-- Creator TikTok account. No manual URL or client-supplied metrics are accepted.
-- Backfill: none. Existing deals remain unchanged until a Creator links a post.
-- Access: all provider rows and persistent links are read/written through
-- owner-scoped RPCs. A successful new match emits an in-app-only Brand alert;
-- its event has no email or push delivery category.
-- Disconnect/deletion: linked references remain historical on disconnect and
-- cascade away when their social connection or deal is removed.

begin;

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
  linked_post_count integer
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
    select deal.id, deal.campaign_id, deal.campaign_version,
      version.due_at, deal.stage, version.title,
      brand.id, brand.handle, brand.display_name,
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
          and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'tiktok'
          and connection.platform = 'tiktok'::public.cosign_social_platform
      ),
      (select pg_catalog.count(*)::integer
        from cosign_private.creator_campaign_post_links link
        where link.deal_id = deal.id
          and link.creator_user_id = deal.creator_user_id
          and link.provider_verified)
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand
      on brand.id = workspace.profile_id
        and brand.kind = 'brand'::public.cosign_profile_kind
    where deal.creator_user_id = v_actor
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      )
      and version.due_at is not null
      and (p_before_due_at is null
        or (version.due_at, deal.id) > (p_before_due_at, p_before_deal_id))
    order by version.due_at, deal.id
    limit p_limit;
end;
$$;

revoke all on function public.list_my_creator_campaign_deadlines(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_my_creator_campaign_deadlines(
  timestamptz, uuid, integer
) to authenticated;

create table cosign_private.creator_campaign_post_links (
  deal_id uuid not null references public.deals (id) on delete cascade,
  creator_user_id uuid not null references auth.users (id) on delete cascade,
  connection_id uuid not null,
  provider_content_id text not null
    check (provider_content_id ~ '^[0-9]{1,32}$'),
  provider_content_url text not null
    check (provider_content_url ~ '^https://www[.]tiktok[.]com/'),
  published_at timestamptz not null,
  provider_verified boolean not null default true check (provider_verified),
  linked_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint creator_campaign_post_links_deal_content_key
    unique (deal_id, provider_content_id),
  constraint creator_campaign_post_links_connection_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
create index creator_campaign_post_links_owner_deal_idx
  on cosign_private.creator_campaign_post_links
    (creator_user_id, deal_id, linked_at desc);
alter table cosign_private.creator_campaign_post_links enable row level security;
revoke all on cosign_private.creator_campaign_post_links
  from public, anon, authenticated, service_role;

create table cosign_private.creator_campaign_post_link_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  deal_id uuid not null references public.deals (id) on delete cascade,
  connection_id uuid not null,
  provider_content_id text not null
    check (provider_content_id ~ '^[0-9]{1,32}$'),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id),
  constraint creator_campaign_post_link_requests_connection_owner_fk
    foreign key (connection_id, actor_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade
);
alter table cosign_private.creator_campaign_post_link_requests enable row level security;
revoke all on cosign_private.creator_campaign_post_link_requests
  from public, anon, authenticated, service_role;

create function public.list_my_creator_campaign_post_candidates(p_deal_id uuid)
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
  is_in_latest_sync boolean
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
  if not exists (
    select 1
    from public.deals deal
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
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'tiktok'
  ) then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;

  return query
  with eligible as (
    select deal.id as deal_id, deal.creator_user_id, deal.application_id,
      version.due_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
  ), selected as (
    select eligible.deal_id, eligible.due_at, connection.id as connection_id,
      coalesce(nullif(pg_catalog.btrim(connection.display_handle), ''),
        'Connected TikTok account') as account_display_name,
      connection.state::text as connection_state,
      coalesce(credentials.granted_scopes @> array['video.list']::text[]
        and not credentials.revocation_pending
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
      and connection.platform = 'tiktok'::public.cosign_social_platform
    left join cosign_private.tiktok_connection_credentials credentials
      on credentials.connection_id = connection.id
      and credentials.creator_user_id = eligible.creator_user_id
    left join cosign_private.creator_performance_sync_state sync
      on sync.connection_id = connection.id
      and sync.creator_user_id = eligible.creator_user_id
  ), feed_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, snapshot.content_id,
      snapshot.content_url, snapshot.content_created_at,
      link.linked_at,
      (eligible.due_at is not null
        and snapshot.content_created_at > eligible.due_at) as is_late,
      true as is_in_latest_sync
    from selected
    join eligible on eligible.deal_id = selected.deal_id
    join cosign_private.creator_performance_snapshots snapshot
      on snapshot.connection_id = selected.connection_id
      and snapshot.creator_user_id = eligible.creator_user_id
      and snapshot.verified
    left join cosign_private.creator_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.provider_content_id = snapshot.content_id
    where selected.has_video_list_scope or link.linked_at is not null
  ), saved_only_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, link.provider_content_id,
      link.provider_content_url, link.published_at, link.linked_at,
      (eligible.due_at is not null and link.published_at > eligible.due_at),
      false
    from selected
    join eligible on eligible.deal_id = selected.deal_id
    join cosign_private.creator_campaign_post_links link
      on link.deal_id = selected.deal_id
      and link.connection_id = selected.connection_id
      and link.creator_user_id = eligible.creator_user_id
    where not exists (
      select 1 from cosign_private.creator_performance_snapshots snapshot
      where snapshot.connection_id = link.connection_id
        and snapshot.creator_user_id = link.creator_user_id
        and snapshot.content_id = link.provider_content_id
        and snapshot.verified
    )
  ), placeholder_rows as (
    select selected.deal_id, selected.connection_id,
      selected.account_display_name, selected.connection_state,
      selected.has_video_list_scope, selected.sync_state,
      selected.last_success_at, null::text, null::text, null::timestamptz,
      null::timestamptz, false, false
    from selected
    where not selected.has_video_list_scope
       or (not exists (
         select 1 from cosign_private.creator_performance_snapshots snapshot
         where snapshot.connection_id = selected.connection_id
           and snapshot.verified
       ) and not exists (
         select 1 from cosign_private.creator_campaign_post_links link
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
    candidates.last_success_at, candidates.content_id,
    candidates.content_url, candidates.content_created_at,
    candidates.linked_at, candidates.is_late,
    candidates.is_in_latest_sync
  from candidates
  order by candidates.account_display_name,
    candidates.content_created_at desc nulls last,
    candidates.content_id nulls last;
end;
$$;
revoke all on function public.list_my_creator_campaign_post_candidates(uuid)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_campaign_post_candidates(uuid)
  to authenticated;

create function public.link_my_creator_campaign_post(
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
  is_late boolean
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_prior cosign_private.creator_campaign_post_link_requests%rowtype;
  v_link cosign_private.creator_campaign_post_links%rowtype;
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
      or p_provider_content_id is null
      or p_provider_content_id !~ '^[0-9]{1,32}$' then
    raise exception 'invalid_campaign_post_link' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:creator-campaign-post-link:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_prior
  from cosign_private.creator_campaign_post_link_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.deal_id <> p_deal_id
        or v_prior.connection_id <> p_connection_id
        or v_prior.provider_content_id <> p_provider_content_id then
      raise exception 'campaign_post_request_conflict' using errcode = '23505';
    end if;
    select * into v_link
    from cosign_private.creator_campaign_post_links link
    where link.deal_id = v_prior.deal_id
      and link.connection_id = v_prior.connection_id
      and link.provider_content_id = v_prior.provider_content_id
      and link.creator_user_id = v_actor;
    if not found then
      raise exception 'campaign_post_link_unavailable' using errcode = '55000';
    end if;
    select deal.campaign_id, version.due_at into v_campaign_id, v_due_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    where deal.id = v_link.deal_id and deal.creator_user_id = v_actor;
    return query select v_link.deal_id, v_link.connection_id,
      v_link.provider_content_id, v_link.provider_content_url,
      v_link.published_at, v_link.linked_at,
      (v_due_at is not null and v_link.published_at > v_due_at);
    return;
  end if;

  perform 1 from public.deals deal
  join public.campaign_ugc_details ugc
    on ugc.campaign_id = deal.campaign_id
    and ugc.version = deal.campaign_version
  join public.application_account_selections selection
    on selection.application_id = deal.application_id
    and selection.connection_id = p_connection_id
  join public.creator_social_connections connection
    on connection.id = selection.connection_id
    and connection.creator_user_id = deal.creator_user_id
  join cosign_private.tiktok_connection_credentials credentials
    on credentials.connection_id = connection.id
    and credentials.creator_user_id = deal.creator_user_id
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
    and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'tiktok'
    and connection.platform = 'tiktok'::public.cosign_social_platform
    and connection.state in (
      'connected'::public.cosign_social_connection_state,
      'healthy'::public.cosign_social_connection_state,
      'permission_limited'::public.cosign_social_connection_state
    )
    and not credentials.revocation_pending
    and credentials.granted_scopes @> array['video.list']::text[]
  for update of deal;
  if not found then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;

  select snapshot.content_url, snapshot.content_created_at
    into v_content_url, v_published_at
  from cosign_private.creator_performance_snapshots snapshot
  where snapshot.creator_user_id = v_actor
    and snapshot.connection_id = p_connection_id
    and snapshot.content_id = p_provider_content_id
    and snapshot.verified
  for share;
  if not found then
    raise exception 'campaign_post_not_in_verified_provider_feed' using errcode = 'P0001';
  end if;

  select deal.campaign_id, deal.brand_workspace_id, version.due_at
    into v_campaign_id, v_workspace_id, v_due_at
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id
    and version.version = deal.campaign_version
  where deal.id = p_deal_id and deal.creator_user_id = v_actor;

  insert into cosign_private.creator_campaign_post_links (
    deal_id, creator_user_id, connection_id, provider_content_id,
    provider_content_url, published_at, provider_verified
  ) values (
    p_deal_id, v_actor, p_connection_id, p_provider_content_id,
    v_content_url, v_published_at, true
  ) on conflict (deal_id, provider_content_id) do nothing;
  get diagnostics v_inserted = row_count;

  select * into v_link
  from cosign_private.creator_campaign_post_links link
  where link.deal_id = p_deal_id
    and link.provider_content_id = p_provider_content_id
    and link.creator_user_id = v_actor;
  if not found or v_link.connection_id <> p_connection_id then
    raise exception 'campaign_post_already_linked_to_deal' using errcode = '23505';
  end if;

  insert into cosign_private.creator_campaign_post_link_requests (
    actor_user_id, request_id, deal_id, connection_id, provider_content_id
  ) values (
    v_actor, p_request_id, p_deal_id, p_connection_id, p_provider_content_id
  );
  if v_inserted = 1 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'creator_campaign_post_linked', 'deal', p_deal_id,
      p_request_id,
      pg_catalog.jsonb_build_object(
        'campaign_id', v_campaign_id,
        'deal_id', p_deal_id,
        'connection_id', p_connection_id,
        'provider', 'tiktok',
        'provider_content_id', p_provider_content_id,
        'published_at', v_published_at,
        'is_late', v_due_at is not null and v_published_at > v_due_at
      )
    );

    -- In-app only. campaign_post_linked has no notification delivery category,
    -- so the existing email and push queue triggers leave both channels off.
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
      select membership.user_id, 'brand', 'campaign_post_linked',
        'campaign_post_link', p_request_id, v_campaign_id, p_deal_id,
        v_workspace_id,
        '/brand/inbox/' || p_deal_id::text || '?workspace=' || v_workspace_id::text,
        v_link.linked_at
      from public.brand_memberships membership
      where membership.workspace_id = v_workspace_id
        and membership.revoked_at is null
        and (
          membership.role = 'owner'
          or exists (
            select 1 from public.brand_workspace_member_access access
            where access.workspace_id = membership.workspace_id
              and access.user_id = membership.user_id
              and access.can_approve_deliverables
              and exists (
                select 1 from public.brand_workspace_campaign_assignments assignment
                where assignment.workspace_id = membership.workspace_id
                  and assignment.user_id = membership.user_id
                  and assignment.campaign_id = v_campaign_id
              )
          )
        )
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  end if;

  return query select v_link.deal_id, v_link.connection_id,
    v_link.provider_content_id, v_link.provider_content_url,
    v_link.published_at, v_link.linked_at,
    (v_due_at is not null and v_link.published_at > v_due_at);
end;
$$;
revoke all on function public.link_my_creator_campaign_post(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.link_my_creator_campaign_post(uuid, uuid, text, uuid)
  to authenticated;

-- The account exporter was extended by later referral and payment-reversal
-- migrations after its original data-assembly function was installed. Wrap
-- that current public projection explicitly instead of text-rewriting an
-- obsolete body marker; retain its authorization and add only this owner's
-- provider-verified campaign-post references.
alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_post_tracking_base;
revoke all on function public.export_my_account_data_post_tracking_base(uuid)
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

  v_export := public.export_my_account_data_post_tracking_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);
  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-02.v4',
    'data', v_data || pg_catalog.jsonb_build_object(
      'creator_campaign_linked_tiktok_posts', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', deal.campaign_id,
          'campaign_version', deal.campaign_version,
          'deal_id', link.deal_id,
          'content_url', link.provider_content_url,
          'published_at', link.published_at,
          'linked_at', link.linked_at,
          'provider_verified', link.provider_verified
        ) order by link.linked_at desc)
        from cosign_private.creator_campaign_post_links link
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
  alter column export_version set default '2026-11-02.v4';

alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-02.v5';

comment on function public.list_my_creator_campaign_post_candidates(uuid) is
  'Lists only provider-verified TikTok videos from the exact account selected for an eligible accepted UGC deal, plus Creator-linked historical references.';
comment on function public.link_my_creator_campaign_post(uuid, uuid, text, uuid) is
  'Idempotently links an owner-scoped verified TikTok video from the exact selected account to an eligible accepted UGC deal; timestamps and URLs are read from provider snapshots.';
comment on function public.export_my_account_data(uuid) is
  'Returns the signed-in owner’s explicit data allowlist, including verified Creator-post references linked to accepted campaign deals and no provider credentials or account identifiers.';

commit;

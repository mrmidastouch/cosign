-- Use the named unique keys to avoid colliding with the link RPCs’ OUT columns.
-- Keep the selected-account checks, exact request replay, and notice behavior.

begin;

create or replace function public.link_my_creator_campaign_post(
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
  ) on conflict on constraint creator_campaign_post_links_deal_content_key do nothing;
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

create or replace function public.link_my_creator_instagram_campaign_post(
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
      and credentials.granted_scopes @> array['instagram_basic']::text[]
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
  on conflict on constraint creator_instagram_campaign_post_links_deal_content_key do nothing;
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

commit;

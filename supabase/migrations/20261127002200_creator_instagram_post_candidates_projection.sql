-- Repair the Instagram Calendar candidate projection. Keep the owner-scoped
-- feed/saved-only/placeholder behavior and explicitly name the columns used by
-- the outer projection after Unified Login switched the read scope to
-- instagram_basic.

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
revoke all on function public.list_my_creator_instagram_campaign_post_candidates(uuid)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_instagram_campaign_post_candidates(uuid)
  to authenticated;
comment on function public.list_my_creator_instagram_campaign_post_candidates(uuid) is
  'Returns the selected Instagram account’s verified read-only campaign media and the Creator’s exact saved historical links for an eligible deal; no media is exposed before current instagram_basic scope.';

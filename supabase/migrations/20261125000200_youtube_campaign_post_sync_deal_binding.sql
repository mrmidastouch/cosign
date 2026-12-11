-- Scope campaign-post refresh to the exact eligible deal/account selection.
-- Backfill: none; existing account snapshots and campaign links are preserved.
-- RLS: unchanged. This service-role RPC delegates credential access only after
-- confirming the owner selected this connection for the eligible deal.
-- Test: youtube_campaign_post_tracking.sql includes an unselected-channel denial.

create function public.begin_youtube_campaign_media_sync_for_deal(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_deal_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_media_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_deal_id is null then
    raise exception 'invalid_youtube_campaign_media_sync' using errcode = '22023';
  end if;

  if not exists (
    select 1
    from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id
      and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
      and selection.creator_user_id = deal.creator_user_id
      and selection.connection_id = p_connection_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'youtube'::public.cosign_social_platform
    where deal.id = p_deal_id
      and deal.creator_user_id = p_creator_user_id
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      )
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'youtube'
  ) then
    return pg_catalog.jsonb_build_object('status', 'connection_unavailable');
  end if;

  return public.begin_youtube_campaign_media_sync(p_creator_user_id, p_connection_id);
end;
$$;
revoke all on function public.begin_youtube_campaign_media_sync_for_deal(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.begin_youtube_campaign_media_sync_for_deal(uuid, uuid, uuid)
  to service_role;

comment on function public.begin_youtube_campaign_media_sync_for_deal(uuid, uuid, uuid) is
  'Begins YouTube public-upload refresh only for the Creator connection explicitly selected for the eligible campaign deal.';

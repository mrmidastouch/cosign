-- Use the existing read-only TikTok sync only after confirming the campaign selection.
create function public.begin_tiktok_performance_sync_for_deal(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_deal_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_deal_id is null then
    raise exception 'invalid_performance_sync' using errcode = '22023';
  end if;

  perform 1
  from public.deals deal
  join public.campaign_ugc_details ugc
    on ugc.campaign_id = deal.campaign_id and ugc.version = deal.campaign_version
  join public.application_account_selections selection
    on selection.application_id = deal.application_id
    and selection.creator_user_id = deal.creator_user_id
    and selection.connection_id = p_connection_id
  where deal.id = p_deal_id and deal.creator_user_id = p_creator_user_id
    and deal.stage in ('signed_pre_start', 'in_progress', 'creator_marked_complete', 'brand_dispute')
    and ugc.creator_account_setup = 'existing_account'
    and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) = 'creator posts to an existing account'
    and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'tiktok'
  for share of deal, selection;

  if not found then
    return pg_catalog.jsonb_build_object('status', 'campaign_post_tracking_unavailable');
  end if;

  return public.begin_tiktok_performance_sync(p_creator_user_id, p_connection_id);
end;
$$;

revoke all on function public.begin_tiktok_performance_sync_for_deal(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.begin_tiktok_performance_sync_for_deal(uuid, uuid, uuid) to service_role;

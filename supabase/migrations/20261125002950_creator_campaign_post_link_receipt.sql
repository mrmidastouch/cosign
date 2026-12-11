-- Confirmation is independent of the selected account's current provider access.
-- The original request and its exact persisted link must both still exist.
create function public.get_my_creator_campaign_post_link_receipt(
  p_deal_id uuid, p_connection_id uuid, p_provider_content_id text,
  p_request_id uuid, p_provider text
)
returns table (
  deal_id uuid, connection_id uuid, provider_content_id text,
  provider_content_url text, published_at timestamptz, linked_at timestamptz,
  is_late boolean, provider text
)
language sql stable security definer set search_path = ''
as $$
  with receipt as (
    select link.provider_content_url, link.published_at, link.linked_at
    from cosign_private.creator_campaign_post_link_requests request
    join cosign_private.creator_campaign_post_links link
      using (deal_id, connection_id, provider_content_id)
    where p_provider = 'tiktok' and request.actor_user_id = auth.uid()
      and link.creator_user_id = auth.uid() and request.request_id = p_request_id
      and request.deal_id = p_deal_id and request.connection_id = p_connection_id
      and request.provider_content_id = p_provider_content_id
    union all
    select link.provider_content_url, link.published_at, link.linked_at
    from cosign_private.creator_instagram_campaign_post_link_requests request
    join cosign_private.creator_instagram_campaign_post_links link
      using (deal_id, connection_id, provider_content_id)
    where p_provider = 'instagram' and request.actor_user_id = auth.uid()
      and link.creator_user_id = auth.uid() and request.request_id = p_request_id
      and request.deal_id = p_deal_id and request.connection_id = p_connection_id
      and request.provider_content_id = p_provider_content_id
    union all
    select link.video_url, link.published_at, link.linked_at
    from cosign_private.creator_youtube_campaign_post_link_requests request
    join cosign_private.creator_youtube_campaign_post_links link
      using (deal_id, connection_id, video_id)
    where p_provider = 'youtube' and request.actor_user_id = auth.uid()
      and link.creator_user_id = auth.uid() and request.request_id = p_request_id
      and request.deal_id = p_deal_id and request.connection_id = p_connection_id
      and request.video_id = p_provider_content_id
  )
  select deal.id, p_connection_id, p_provider_content_id,
    receipt.provider_content_url, receipt.published_at, receipt.linked_at,
    (version.due_at is not null and receipt.published_at > version.due_at), p_provider
  from receipt
  join public.deals deal on deal.id = p_deal_id and deal.creator_user_id = auth.uid()
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version;
$$;

revoke all on function public.get_my_creator_campaign_post_link_receipt(uuid,uuid,text,uuid,text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_campaign_post_link_receipt(uuid,uuid,text,uuid,text)
  to authenticated;

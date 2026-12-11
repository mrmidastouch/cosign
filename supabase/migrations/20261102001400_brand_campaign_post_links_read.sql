-- Give an authorized Brand campaign reviewer read access to Creator-linked
-- TikTok posts on that exact deal. This never grants access to provider feeds,
-- credentials, metrics, or another campaign's links.

begin;

create function public.list_brand_deal_creator_post_links(p_deal_id uuid)
returns table (
  deal_id uuid,
  tracking_eligible boolean,
  provider_content_id text,
  provider_content_url text,
  published_at timestamptz,
  linked_at timestamptz,
  is_late boolean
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

  select deal.brand_workspace_id, deal.campaign_id
    into v_workspace_id, v_campaign_id
  from public.deals deal
  where deal.id = p_deal_id;
  if v_workspace_id is null or v_campaign_id is null
      or not cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, v_actor, 'approve_deliverables', v_campaign_id
      ) then
    raise exception 'campaign_post_tracking_unavailable' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.deals deal
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = deal.campaign_id
      and ugc.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'tiktok'::public.cosign_social_platform
    where deal.id = p_deal_id
      and ugc.creator_account_setup = 'existing_account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) =
        'creator posts to an existing account'
      and pg_catalog.lower(pg_catalog.btrim(ugc.required_platform)) = 'tiktok'
  ) then
    return;
  end if;

  return query
    select deal.id, true, link.provider_content_id,
      link.provider_content_url, link.published_at, link.linked_at,
      coalesce(version.due_at is not null and link.published_at > version.due_at, false)
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    join public.application_account_selections selection
      on selection.application_id = deal.application_id
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
      and connection.creator_user_id = deal.creator_user_id
      and connection.platform = 'tiktok'::public.cosign_social_platform
    left join cosign_private.creator_campaign_post_links link
      on link.deal_id = deal.id
      and link.creator_user_id = deal.creator_user_id
      and link.connection_id = connection.id
      and link.provider_verified
    where deal.id = p_deal_id
    order by link.linked_at desc nulls last, link.provider_content_id;
end;
$$;

revoke all on function public.list_brand_deal_creator_post_links(uuid)
  from public, anon, authenticated;
grant execute on function public.list_brand_deal_creator_post_links(uuid)
  to authenticated;

comment on function public.list_brand_deal_creator_post_links(uuid) is
  'Lists only Creator-linked, provider-verified TikTok post references for the exact deal, and only to Brand members assigned permission to approve deliverables for that campaign.';

commit;

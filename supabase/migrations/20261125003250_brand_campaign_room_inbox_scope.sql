-- An Inbox room link requires the same campaign messaging grant as the room.
-- Return only the metadata needed to render and page those links.
create function public.list_brand_campaign_room_links(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 21
)
returns table (
  campaign_id uuid,
  campaign_type public.cosign_campaign_type,
  title text,
  updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if p_workspace_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_brand_campaign_room_page' using errcode = '22023';
  end if;
  if v_actor is null or not exists (
    select 1 from public.brand_memberships member
    where member.workspace_id = p_workspace_id and member.user_id = v_actor
      and member.revoked_at is null
  ) then
    raise exception 'brand_workspace_unavailable' using errcode = '42501';
  end if;

  return query
    select campaign.id, campaign.kind, listing.title, campaign.updated_at
    from public.campaigns campaign
    join public.campaign_rooms room on room.campaign_id = campaign.id
    join public.campaign_versions listing on listing.campaign_id = campaign.id
      and listing.version = coalesce(campaign.published_version, campaign.latest_version)
    where campaign.brand_workspace_id = p_workspace_id
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'message_creators', campaign.id
      )
      and (p_before_at is null or (campaign.updated_at, campaign.id) < (p_before_at, p_before_id))
    order by campaign.updated_at desc, campaign.id desc
    limit p_limit;
end;
$$;

revoke all on function public.list_brand_campaign_room_links(uuid, timestamptz, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.list_brand_campaign_room_links(uuid, timestamptz, uuid, integer)
  to authenticated;

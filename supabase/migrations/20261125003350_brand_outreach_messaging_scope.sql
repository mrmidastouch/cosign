begin;

-- Keep the existing transaction and exact receipts behind the campaign grant.
alter function public.send_campaign_outreach_offer(uuid, uuid, uuid, integer, uuid, uuid, uuid, text)
  set schema cosign_private;
revoke all on function cosign_private.send_campaign_outreach_offer(uuid, uuid, uuid, integer, uuid, uuid, uuid, text)
  from public, anon, authenticated, service_role;

create function public.send_campaign_outreach_offer(
  p_expected_actor_id uuid, p_workspace_id uuid, p_campaign_id uuid, p_expected_version integer,
  p_creator_profile_id uuid, p_request_id uuid, p_message_id uuid, p_message text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_expected_actor_id is distinct from v_actor then
    raise exception 'campaign_outreach_actor_mismatch' using errcode = '42501';
  end if;
  if p_workspace_id is null or p_campaign_id is null then
    raise exception 'invalid_campaign_outreach' using errcode = '22023';
  end if;
  -- Team permission, assignment, and membership writes lock this workspace.
  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for share;
  if not found or not cosign_private.brand_workspace_member_has_permission(
      p_workspace_id, v_actor, 'message_creators', p_campaign_id
    ) then
    raise exception 'campaign_outreach_unavailable' using errcode = '42501';
  end if;
  return cosign_private.send_campaign_outreach_offer(
    p_expected_actor_id, p_workspace_id, p_campaign_id, p_expected_version,
    p_creator_profile_id, p_request_id, p_message_id, p_message
  );
end;
$$;

create function public.list_brand_outreach_campaigns(
  p_workspace_id uuid, p_before_at timestamptz default null, p_before_id uuid default null,
  p_limit integer default 50
)
returns table (
  campaign_id uuid, campaign_type public.cosign_campaign_type,
  visibility public.cosign_campaign_visibility, published_version integer,
  title text, updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if p_workspace_id is null or p_limit is null or p_limit not between 1 and 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_brand_outreach_page' using errcode = '22023';
  end if;
  if v_actor is null or not exists (
    select 1 from public.brand_memberships member
    join public.brand_workspaces workspace on workspace.id = member.workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where member.workspace_id = p_workspace_id and member.user_id = v_actor
      and member.revoked_at is null and brand.published_at is not null
  ) then
    raise exception 'campaign_outreach_unavailable' using errcode = '42501';
  end if;

  return query
    select campaign.id, campaign.kind, campaign.visibility, campaign.published_version,
      listing.title, campaign.updated_at
    from public.campaigns campaign
    join public.campaign_versions listing on listing.campaign_id = campaign.id
      and listing.version = campaign.published_version
    where campaign.brand_workspace_id = p_workspace_id and campaign.state = 'published'
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'message_creators', campaign.id
      )
      and (p_before_at is null or (campaign.updated_at, campaign.id) < (p_before_at, p_before_id))
    order by campaign.updated_at desc, campaign.id desc
    limit p_limit;
end;
$$;

revoke all on function public.send_campaign_outreach_offer(uuid, uuid, uuid, integer, uuid, uuid, uuid, text),
  public.list_brand_outreach_campaigns(uuid, timestamptz, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.send_campaign_outreach_offer(uuid, uuid, uuid, integer, uuid, uuid, uuid, text),
  public.list_brand_outreach_campaigns(uuid, timestamptz, uuid, integer) to authenticated;

commit;

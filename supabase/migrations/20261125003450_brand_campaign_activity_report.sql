begin;

-- Read the current first-party workflow across all versions of one campaign.
-- Application and delivery aggregates inherit the permissions of their source
-- workflows. No participant, financial, or provider-account records leave the RPC.
create function public.get_brand_campaign_activity_report(p_workspace_id uuid, p_campaign_id uuid)
returns table (
  campaign_id uuid,
  campaign_type public.cosign_campaign_type,
  title text,
  as_of timestamptz,
  applicants_available boolean,
  applications jsonb,
  deliverables jsonb,
  verified_post_links jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_kind public.cosign_campaign_type;
  v_title text;
  v_public_listing boolean;
  v_applications jsonb;
  v_deliverables jsonb;
  v_links jsonb;
begin
  if v_actor is null or p_workspace_id is null or p_campaign_id is null
      or not cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'view_campaigns', p_campaign_id
      ) then
    raise exception 'brand_campaign_report_unavailable' using errcode = '42501';
  end if;

  select campaign.kind, version.title, campaign.visibility = 'public' and campaign.published_version is not null
    into v_kind, v_title, v_public_listing
    from public.campaigns campaign
    join public.campaign_versions version on version.campaign_id = campaign.id
      and version.version = coalesce(campaign.published_version, campaign.latest_version)
    join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
    join public.profiles profile on profile.id = workspace.profile_id and profile.published_at is not null
    where campaign.id = p_campaign_id and campaign.brand_workspace_id = p_workspace_id;
  if not found then
    raise exception 'brand_campaign_report_unavailable' using errcode = '42501';
  end if;

  if cosign_private.brand_workspace_member_has_permission(
    p_workspace_id, v_actor, 'review_applications', p_campaign_id
  ) then
    select pg_catalog.jsonb_build_object(
      'total', count(*),
      'submitted', count(*) filter (where application.state = 'submitted'),
      'under_review', count(*) filter (where application.state = 'under_review'),
      'accepted', count(*) filter (where application.state = 'accepted'),
      'passed', count(*) filter (where application.state = 'passed'),
      'withdrawn', count(*) filter (where application.state = 'withdrawn_by_creator'),
      'closed', count(*) filter (where application.state = 'campaign_closed')
    ) into v_applications
    from public.campaign_applications application where application.campaign_id = p_campaign_id;
  end if;

  if cosign_private.brand_workspace_member_has_permission(
    p_workspace_id, v_actor, 'approve_deliverables', p_campaign_id
  ) then
    select pg_catalog.jsonb_build_object(
      'total', count(*),
      'not_started', count(*) filter (where item.state = 'not_started'),
      'submitted', count(*) filter (where item.state in ('submitted', 'replaced_pre_review', 'resubmitted')),
      'in_review', count(*) filter (where item.state = 'in_review'),
      'revision_requested', count(*) filter (where item.state = 'revision_requested'),
      'approved', count(*) filter (where item.state = 'approved')
    ) into v_deliverables
    from public.deals deal
    join public.deal_deliverables item on item.deal_id = deal.id
    where deal.campaign_id = p_campaign_id and deal.brand_workspace_id = p_workspace_id;

    if v_kind = 'ugc' then
      -- Match the deal's pinned posting model and selected account, even when
      -- the published brief has advanced. Historic verified links still count.
      with eligible as (
        select deal.id, deal.creator_user_id, selection.connection_id,
          connection.platform, version.due_at
        from public.deals deal
        join public.campaign_versions version on version.campaign_id = deal.campaign_id
          and version.version = deal.campaign_version
        join public.campaign_ugc_details ugc on ugc.campaign_id = deal.campaign_id
          and ugc.version = deal.campaign_version
        join public.application_account_selections selection on selection.application_id = deal.application_id
          and selection.creator_user_id = deal.creator_user_id
        join public.creator_social_connections connection on connection.id = selection.connection_id
          and connection.creator_user_id = deal.creator_user_id
          and connection.platform::text = pg_catalog.lower(pg_catalog.btrim(ugc.required_platform))
        where deal.campaign_id = p_campaign_id and deal.brand_workspace_id = p_workspace_id
          and ugc.creator_account_setup = 'existing_account'
          and pg_catalog.lower(pg_catalog.btrim(ugc.posting_model)) = 'creator posts to an existing account'
      ), matched as (
        select 'tiktok' as platform, link.published_at, eligible.due_at
        from eligible join cosign_private.creator_campaign_post_links link on link.deal_id = eligible.id
          and link.creator_user_id = eligible.creator_user_id and link.connection_id = eligible.connection_id
        where eligible.platform = 'tiktok' and link.provider_verified
        union all
        select 'instagram', link.published_at, eligible.due_at
        from eligible join cosign_private.creator_instagram_campaign_post_links link on link.deal_id = eligible.id
          and link.creator_user_id = eligible.creator_user_id and link.connection_id = eligible.connection_id
        where eligible.platform = 'instagram' and link.provider_verified
        union all
        select 'youtube', link.published_at, eligible.due_at
        from eligible join cosign_private.creator_youtube_campaign_post_links link on link.deal_id = eligible.id
          and link.creator_user_id = eligible.creator_user_id and link.connection_id = eligible.connection_id
        where eligible.platform = 'youtube' and link.provider_verified
      )
      select pg_catalog.jsonb_build_object(
        'total', count(*),
        'tiktok', count(*) filter (where matched.platform = 'tiktok'),
        'instagram', count(*) filter (where matched.platform = 'instagram'),
        'youtube', count(*) filter (where matched.platform = 'youtube'),
        'published_after_deadline', count(*) filter (where matched.published_at > matched.due_at)
      ) into v_links from matched;
    end if;
  end if;

  return query select p_campaign_id, v_kind, v_title, pg_catalog.statement_timestamp(),
    v_public_listing and v_applications is not null, v_applications, v_deliverables, v_links;
end;
$$;

revoke all on function public.get_brand_campaign_activity_report(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_brand_campaign_activity_report(uuid, uuid) to authenticated;

commit;

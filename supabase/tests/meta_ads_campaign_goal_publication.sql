-- Run after publish_public_campaign.sql and the Meta Ads goal guard migration
-- in the disposable campaign migration suite. Earlier publication tests revoke
-- the verified fixture owner; temporarily restore only that disposable row.
update public.brand_memberships membership set revoked_at = null
from public.brand_workspaces workspace
join public.profiles brand on brand.id = workspace.profile_id
where membership.workspace_id = workspace.id
  and membership.user_id = '00000000-0000-0000-0000-000000000025'
  and brand.handle = 'verified_email_brand';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_workspace uuid;
  v_missing uuid;
  v_published_meta uuid;
  v_base_version integer;
  v_saved_version integer;
begin
  select workspace.id into v_workspace
    from public.brand_workspaces workspace
    join public.profiles brand on brand.id = workspace.profile_id
    where brand.handle = 'verified_email_brand';
  select campaign.id, campaign.latest_version
    into v_published_meta, v_base_version
    from public.campaigns campaign
    join public.brand_workspaces workspace
      on workspace.id = campaign.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where brand.handle = 'verified_email_brand'
      and campaign.kind = 'meta_ads' and campaign.state = 'published'
    order by campaign.created_at desc limit 1;
  if v_workspace is null or v_published_meta is null
      or v_base_version is null then
    raise exception 'verified Brand Meta Ads fixture missing';
  end if;

  -- A new Meta Ads draft must be rejected if a direct RPC caller skips the
  -- same required Campaign goal that the web and native editors enforce.
  v_missing := public.create_campaign_draft(v_workspace, 'meta_ads', 'public',
    '91000000-0000-0000-0000-000000000041');
  if public.save_meta_ads_campaign_draft(v_missing, 1,
      '92000000-0000-0000-0000-000000000041',
      p_title => 'Meta Ads without goal', p_brief => 'Campaign brief',
      p_deliverables_summary => 'Two ad concepts',
      p_flat_pay_minor => 10000, p_currency_code => 'USD',
      p_creative_scope => 'Two short-form ad concepts',
      p_usage_terms => '90-day paid usage'
    ) <> 2 then
    raise exception 'Meta Ads missing-goal fixture save failed';
  end if;

  begin
    perform public.publish_public_campaign(v_missing, 2,
      '93000000-0000-0000-0000-000000000041');
    raise exception 'Meta Ads without a campaign goal was published';
  exception when sqlstate '22023' then
    if sqlerrm <> 'meta_campaign_goal_missing' then raise; end if;
  end;
  if exists (
    select 1 from public.campaigns campaign
    where campaign.id = v_missing
      and (campaign.state <> 'draft' or campaign.published_version is not null)
  ) then
    raise exception 'rejected Meta Ads publication changed campaign state';
  end if;

  -- Reuse the existing published Meta listing so the one-active-listing rule
  -- remains intact while the guard allows a newer version with a saved goal.
  v_saved_version := public.save_meta_ads_campaign_draft(
    v_published_meta, v_base_version,
    '92000000-0000-0000-0000-000000000042',
    p_title => 'Meta Ads with goal', p_brief => 'Campaign brief',
    p_requirements => 'Increase qualified product interest',
    p_deliverables_summary => 'Two ad concepts',
    p_flat_pay_minor => 10000, p_currency_code => 'USD',
    p_creative_scope => 'Two short-form ad concepts',
    p_usage_terms => '90-day paid usage'
  );
  if v_saved_version <> v_base_version + 1 then
    raise exception 'Meta Ads complete fixture save failed';
  end if;
  if public.publish_public_campaign(v_published_meta, v_saved_version,
      '93000000-0000-0000-0000-000000000042') <> v_saved_version then
    raise exception 'Meta Ads with a saved goal failed publication';
  end if;
  if public.publish_public_campaign(v_published_meta, v_saved_version,
      '93000000-0000-0000-0000-000000000042') <> v_saved_version then
    raise exception 'Meta Ads publication retry changed its result';
  end if;
end;
$$;
reset role;

update public.brand_memberships membership set revoked_at = now()
from public.brand_workspaces workspace
join public.profiles brand on brand.id = workspace.profile_id
where membership.workspace_id = workspace.id
  and membership.user_id = '00000000-0000-0000-0000-000000000025'
  and brand.handle = 'verified_email_brand';

select 'meta_ads_campaign_goal_publication PASS' as result;

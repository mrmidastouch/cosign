begin;
set constraints all deferred;

insert into auth.users (id) values
  ('ba340000-0000-4000-8000-000000000001'), ('ba340000-0000-4000-8000-000000000002'),
  ('ba340000-0000-4000-8000-000000000003');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'ba340000-0000-4000-8000-000000000001', true);
select set_config('cosign.test.report_workspace', public.begin_brand_signup('report_fixture_brand', 'Report Fixture Brand')::text, true);
select set_config('request.jwt.claim.sub', 'ba340000-0000-4000-8000-000000000003', true);
select public.begin_creator_signup('report_fixture_creator', 'Report Fixture Creator');
reset role;
select set_config('request.jwt.claim.sub', 'ba340000-0000-4000-8000-000000000001', true);

do $$
declare
  v_workspace uuid := current_setting('cosign.test.report_workspace')::uuid;
  v_owner constant uuid := 'ba340000-0000-4000-8000-000000000001';
  v_member constant uuid := 'ba340000-0000-4000-8000-000000000002';
  v_creator constant uuid := 'ba340000-0000-4000-8000-000000000003';
  v_campaign constant uuid := 'ba340000-0000-4000-8000-000000000010';
  v_empty constant uuid := 'ba340000-0000-4000-8000-000000000011';
  v_profile uuid;
  v_app uuid;
  v_deal uuid;
  v_connection uuid;
  v_unselected uuid;
  v_platform public.cosign_social_platform;
begin
  update public.profiles set published_at = now() where owner_user_id = v_owner;
  select profile_id into strict v_profile from public.creator_accounts where user_id = v_creator;
  insert into public.brand_memberships(workspace_id, user_id, role) values (v_workspace, v_member, 'member');
  insert into public.brand_workspace_member_access(workspace_id,user_id,can_view_campaigns,updated_by_user_id)
    values (v_workspace, v_member, true, v_owner);
  insert into public.campaigns(id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'ugc', 'public', 4, v_owner, gen_random_uuid()),
           (v_empty, v_workspace, 'meta_ads', 'public', 1, v_owner, gen_random_uuid());
  insert into public.brand_workspace_campaign_assignments(workspace_id, user_id, campaign_id, assigned_by_user_id)
    values (v_workspace, v_member, v_campaign, v_owner);
  insert into public.campaign_versions(campaign_id, version, kind, title, due_at)
    values (v_campaign, 1, 'ugc', 'TikTok brief', now() - interval '8 days'),
      (v_campaign, 2, 'ugc', 'Instagram brief', now() - interval '5 days'),
      (v_campaign, 3, 'ugc', 'Published report brief', null),
      (v_campaign, 4, 'ugc', 'Unpublished report edit', null),
      (v_empty, 1, 'meta_ads', 'Empty Meta draft', null);
  insert into public.campaign_ugc_details(campaign_id, version, required_platform, creator_account_setup, account_age_minimum, posting_model)
    select v_campaign, item.version, item.platform, 'existing_account', 'none', 'Creator posts to an existing account'
    from (values (1, 'tiktok'), (2, 'instagram'), (3, 'youtube')) item(version, platform);
  update public.campaigns set state = 'published', published_version = 3, published_at = now() where id = v_campaign;

  for i in 1..3 loop
    v_platform := (array['tiktok', 'instagram', 'youtube']::public.cosign_social_platform[])[i];
    insert into public.creator_social_connections(creator_user_id, platform, provider_account_id, state, ownership_verified_at)
      values (v_creator, v_platform, 'disposable-report-account-' || i::text, 'healthy', now()) returning id into v_connection;
    insert into public.campaign_applications(campaign_id, campaign_version, creator_user_id, creator_profile_id, state, pitch)
      values (v_campaign, i, v_creator, v_profile, 'accepted', 'Private fixture pitch') returning id into v_app;
    insert into public.application_account_selections(application_id, creator_user_id, connection_id, position)
      values(v_app, v_creator, v_connection, 1);
    insert into public.deals(application_id, campaign_id, campaign_version, brand_workspace_id,
      creator_user_id, creator_profile_id, accepted_by_user_id)
      values(v_app, v_campaign, i, v_workspace, v_creator, v_profile, v_owner) returning id into v_deal;
    insert into public.contract_versions(deal_id, version, state, commercial_terms, created_by_user_id)
      values (v_deal, 1, 'draft_generated', '{}'::jsonb, v_owner);
    insert into public.deal_deliverables(deal_id, campaign_item_id, position, title, state, current_version, reviewed_version, review_started_at)
      values(v_deal, gen_random_uuid(), 1, 'Private fixture item', 'approved', 1, 1, now());
    case v_platform
      when 'tiktok' then
        insert into cosign_private.creator_campaign_post_links(deal_id,creator_user_id,connection_id,
          provider_content_id,provider_content_url,published_at)
          values(v_deal,v_creator,v_connection,'700101','https://www.tiktok.com/@fixture/video/700101',now() - interval '6 days');
        insert into public.creator_social_connections(creator_user_id,platform,provider_account_id,state,ownership_verified_at)
          values (v_creator,'tiktok','disposable-report-unselected','healthy',now()) returning id into v_unselected;
        insert into cosign_private.creator_campaign_post_links(deal_id,creator_user_id,connection_id,
          provider_content_id,provider_content_url,published_at)
          values(v_deal,v_creator,v_unselected,'700199','https://www.tiktok.com/@unselected/video/700199',now() - interval '6 days');
        update public.creator_social_connections set state = 'disconnected', disconnected_at = now() where id = v_connection;
      when 'instagram' then
        insert into cosign_private.creator_instagram_campaign_post_links(deal_id,creator_user_id,connection_id,
          provider_content_id,provider_content_url,published_at)
          values(v_deal,v_creator,v_connection,'700102','https://www.instagram.com/reel/fixture/',now() - interval '6 days');
      when 'youtube' then
        insert into cosign_private.creator_youtube_campaign_post_links(deal_id,creator_user_id,connection_id,
          video_id,video_url,published_at)
          values(v_deal,v_creator,v_connection,'abcDEF12345','https://www.youtube.com/watch?v=abcDEF12345',now() - interval '6 days');
        insert into public.deal_deliverables(deal_id,campaign_item_id,position,title)
          values(v_deal, gen_random_uuid(), 2, 'Unsubmitted fixture item');
      else raise exception 'Unexpected fixture provider';
    end case;
  end loop;
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'ba340000-0000-4000-8000-000000000001', true);
do $$
declare
  v_workspace uuid := current_setting('cosign.test.report_workspace')::uuid;
  v_campaign constant uuid := 'ba340000-0000-4000-8000-000000000010';
  v_row record;
begin
  select * into strict v_row from public.get_brand_campaign_activity_report(v_workspace, v_campaign);
  if v_row.title is distinct from 'Published report brief' or not v_row.applicants_available
      or v_row.applications <> '{"total":3,"submitted":0,"under_review":0,"accepted":3,"passed":0,"withdrawn":0,"closed":0}'::jsonb
      or v_row.deliverables <> '{"total":4,"not_started":1,"submitted":0,"in_review":0,"revision_requested":0,"approved":3}'::jsonb
      or v_row.verified_post_links <> '{"total":3,"tiktok":1,"instagram":1,"youtube":1,"published_after_deadline":1}'::jsonb
      or (select count(*) from jsonb_object_keys(to_jsonb(v_row))) <> 8 then
    raise exception 'report did not return scoped persisted totals and pinned deadline attribution: %', to_jsonb(v_row);
  end if;
  select * into strict v_row from public.get_brand_campaign_activity_report(v_workspace, 'ba340000-0000-4000-8000-000000000011');
  if v_row.applicants_available or v_row.applications->>'total' is distinct from '0'
      or v_row.deliverables->>'total' is distinct from '0' or v_row.verified_post_links is not null then
    raise exception 'empty Meta report did not distinguish zeros and unsupported links';
  end if;
  begin
    perform from public.get_brand_campaign_activity_report(gen_random_uuid(), v_campaign);
    raise exception 'unrelated workspace was allowed';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_report_unavailable' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', 'ba340000-0000-4000-8000-000000000002', true);
  select * into strict v_row from public.get_brand_campaign_activity_report(v_workspace, v_campaign);
  if v_row.applications is not null or v_row.deliverables is not null or v_row.verified_post_links is not null
      or v_row.applicants_available then
    raise exception 'view-only role received restricted totals';
  end if;
  begin
    perform from public.get_brand_campaign_activity_report(v_workspace, 'ba340000-0000-4000-8000-000000000011');
    raise exception 'unassigned campaign was allowed';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_report_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare v_row record;
  v_workspace uuid := current_setting('cosign.test.report_workspace')::uuid;
  v_campaign constant uuid := 'ba340000-0000-4000-8000-000000000010';
begin
  update public.brand_workspace_member_access set can_review_applications = true where workspace_id = v_workspace;
  select * into strict v_row from public.get_brand_campaign_activity_report(v_workspace, v_campaign);
  if v_row.applications->>'total' is distinct from '3' or not v_row.applicants_available
      or v_row.deliverables is not null or v_row.verified_post_links is not null then
    raise exception 'application grant opened a delivery metric or did not open applications';
  end if;
  update public.brand_workspace_member_access set can_review_applications = false, can_approve_deliverables = true
    where workspace_id = v_workspace;
  select * into strict v_row from public.get_brand_campaign_activity_report(v_workspace, v_campaign);
  if v_row.applications is not null or v_row.applicants_available or v_row.deliverables->>'total' is distinct from '4'
      or v_row.verified_post_links->>'total' is distinct from '3' then
    raise exception 'delivery grant opened application metrics or did not open delivery';
  end if;
  update public.brand_memberships set revoked_at = now()
    where workspace_id = v_workspace and role = 'member';
  begin
    perform from public.get_brand_campaign_activity_report(v_workspace, v_campaign);
    raise exception 'revoked membership retained reporting access';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_report_unavailable' then raise; end if;
  end;
  if has_function_privilege('anon', 'public.get_brand_campaign_activity_report(uuid,uuid)', 'execute')
      or has_function_privilege('service_role', 'public.get_brand_campaign_activity_report(uuid,uuid)', 'execute') then
    raise exception 'report RPC has an unsupported execute grant';
  end if;
end;
$$;

set constraints all immediate;
rollback;
select 'brand_campaign_activity_report PASS' as result;

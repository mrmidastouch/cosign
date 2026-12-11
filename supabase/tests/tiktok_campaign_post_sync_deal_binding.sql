-- Disposable-only acceptance. Credentials here are inert fixture strings.
begin;
set constraints deals_current_contract_version_fk deferred;

do $$
declare
  v_creator constant uuid := '7f980000-0000-4000-8000-000000000001';
  v_brand constant uuid := '7f980000-0000-4000-8000-000000000002';
  v_unrelated_creator constant uuid := '7f980000-0000-4000-8000-000000000003';
  v_creator_profile uuid := gen_random_uuid();
  v_brand_profile uuid := gen_random_uuid();
  v_unrelated_profile uuid := gen_random_uuid();
  v_workspace constant uuid := '7f980000-0000-4000-8000-000000000007';
  v_campaign constant uuid := '7f980000-0000-4000-8000-000000000008';
  v_application constant uuid := '7f980000-0000-4000-8000-000000000009';
  v_deal constant uuid := '7f980000-0000-4000-8000-000000000004';
  v_selected constant uuid := '7f980000-0000-4000-8000-000000000005';
  v_unselected constant uuid := '7f980000-0000-4000-8000-000000000006';
  v_result jsonb;
  v_snapshot_count integer;
begin
  if not has_function_privilege('service_role',
       'public.begin_tiktok_performance_sync_for_deal(uuid,uuid,uuid)', 'execute')
      or has_function_privilege('authenticated',
       'public.begin_tiktok_performance_sync_for_deal(uuid,uuid,uuid)', 'execute')
      or has_function_privilege('anon',
       'public.begin_tiktok_performance_sync_for_deal(uuid,uuid,uuid)', 'execute') then
    raise exception 'TikTok campaign sync must be callable only by its service';
  end if;

  insert into auth.users (id) values (v_creator), (v_brand), (v_unrelated_creator);
  insert into public.profiles (id, kind, handle, display_name, owner_user_id)
  values
    (v_creator_profile, 'creator', 'qa_tiktok_sync_creator', 'Disposable Creator', v_creator),
    (v_brand_profile, 'brand', 'qa_tiktok_sync_brand', 'Disposable Brand', v_brand),
    (v_unrelated_profile, 'creator', 'qa_tiktok_sync_unrelated', 'Unrelated Creator', v_unrelated_creator);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
  values (v_creator, v_creator_profile, 'complete'),
    (v_unrelated_creator, v_unrelated_profile, 'complete');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
  values (v_workspace, v_brand_profile, v_brand);
  insert into public.campaigns (
    id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id
  ) values (v_campaign, v_workspace, 'ugc', 'invite_only', 'draft', 'closed', v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title)
  values (v_campaign, 1, 'ugc', 'TikTok Sync QA'), (v_campaign, 2, 'ugc', 'Instagram Brief Revision');
  insert into public.campaign_ugc_details (
    campaign_id, version, posting_model, required_platform, creator_account_setup
  ) values
    (v_campaign, 1, 'Creator posts to an existing account', 'tiktok', 'existing_account'),
    (v_campaign, 2, 'Creator posts to an existing account', 'instagram', 'existing_account');
  insert into public.campaign_applications (
    id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
  ) values (v_application, v_campaign, 1, v_creator, v_creator_profile, 'accepted');
  insert into public.deals (
    id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
  ) values (v_deal, v_application, v_campaign, 1, v_workspace,
    v_creator, v_creator_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
  ) values (v_deal, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}',
    'tiktok-sync-binding-v1', v_brand, now(), now());

  insert into public.creator_social_connections (
    id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at
  ) values
    (v_selected, v_creator, 'tiktok', 'disposable-selected-open-id', 'selected_creator', 'connected', now()),
    (v_unselected, v_creator, 'tiktok', 'disposable-unselected-open-id', 'unselected_creator', 'connected', now());
  insert into public.application_account_selections (application_id, creator_user_id, connection_id, position)
  values (v_application, v_creator, v_selected, 1);
  insert into cosign_private.tiktok_connection_credentials (
    connection_id, creator_user_id, encrypted_tokens, nonce, access_expires_at, refresh_expires_at, granted_scopes
  ) values
    (v_selected, v_creator, repeat('S', 48), 'abcdefghijklmnop', now() + interval '1 day',
      now() + interval '3 days', array['user.info.basic']),
    (v_unselected, v_creator, repeat('U', 48), 'bcdefghijklmnopq', now() + interval '1 day',
      now() + interval '3 days', array['user.info.basic', 'video.list']);

  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  if public.begin_tiktok_performance_sync_for_deal(v_creator, v_unselected, v_deal)
      is distinct from '{"status":"campaign_post_tracking_unavailable"}'::jsonb
      or public.begin_tiktok_performance_sync_for_deal(v_brand, v_selected, v_deal)
      is distinct from '{"status":"campaign_post_tracking_unavailable"}'::jsonb
      or public.begin_tiktok_performance_sync_for_deal(v_creator, v_selected, gen_random_uuid())
      is distinct from '{"status":"campaign_post_tracking_unavailable"}'::jsonb then
    raise exception 'TikTok calendar accepted a different connection, actor, or deal';
  end if;
  v_result := public.begin_tiktok_performance_sync_for_deal(v_creator, v_selected, v_deal);
  if v_result is distinct from '{"status":"permission_required"}'::jsonb then
    raise exception 'selection bypassed the read-only video permission gate';
  end if;
  reset role;
  if exists (select 1 from cosign_private.creator_performance_sync_state
      where connection_id in (v_selected, v_unselected)) then
    raise exception 'an ineligible TikTok sync changed account sync state';
  end if;

  update cosign_private.tiktok_connection_credentials
    set granted_scopes = array['user.info.basic', 'video.list'] where connection_id = v_selected;
  set local role service_role;
  v_result := public.begin_tiktok_performance_sync_for_deal(v_creator, v_selected, v_deal);
  if v_result ->> 'status' is distinct from 'ready'
      or v_result ->> 'connection_id' is distinct from v_selected::text
      or v_result ->> 'provider_account_id' is distinct from 'disposable-selected-open-id' then
    raise exception 'the exact eligible TikTok account could not be refreshed from its pinned brief';
  end if;
  v_snapshot_count := public.record_tiktok_performance_snapshot_with_coverage(
    v_creator,
    v_selected,
    'disposable-selected-open-id',
    array['user.info.basic', 'video.list']::text[],
    pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'content_id', '12345678901',
        'content_url', 'https://www.tiktok.com/@selected/video/12345678901',
        'content_created_at', pg_catalog.clock_timestamp() - interval '2 days',
        'view_count', 12, 'like_count', 3, 'comment_count', 1, 'share_count', 0
      ),
      pg_catalog.jsonb_build_object(
        'content_id', '12345678902',
        'content_url', 'https://www.tiktok.com/@selected/video/12345678902',
        'content_created_at', pg_catalog.clock_timestamp() - interval '1 day',
        'view_count', 22, 'like_count', 4, 'comment_count', 2, 'share_count', 1
      )
    ),
    true
  );
  if v_snapshot_count <> 2 then
    raise exception 'synthetic selected TikTok feed did not save both verified videos';
  end if;
  if public.begin_tiktok_performance_sync_for_deal(v_creator, v_selected, v_deal)
      is distinct from '{"status":"rate_limited"}'::jsonb then
    raise exception 'the calendar bypassed the existing sync throttle';
  end if;
  v_result := public.begin_tiktok_performance_sync(v_creator, v_unselected);
  if v_result ->> 'status' is distinct from 'ready'
      or v_result ->> 'connection_id' is distinct from v_unselected::text then
    raise exception 'the general Performance route no longer works for owned accounts';
  end if;
  reset role;

end;
$$;

\if :{?creator_post_candidate_projection_checks}
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '7f980000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_candidate record;
  v_link record;
  v_retry record;
  v_actor uuid;
  v_total integer;
  v_linked_count integer;
begin
  select * into v_link from public.link_my_creator_campaign_post(
    '7f980000-0000-4000-8000-000000000004',
    '7f980000-0000-4000-8000-000000000005',
    '12345678901', '7f980000-0000-4000-8000-000000000010'
  );
  select * into v_retry from public.link_my_creator_campaign_post(
    '7f980000-0000-4000-8000-000000000004',
    '7f980000-0000-4000-8000-000000000005',
    '12345678901', '7f980000-0000-4000-8000-000000000010'
  );
  if v_link.provider_content_url <> 'https://www.tiktok.com/@selected/video/12345678901'
      or v_link.provider_content_id <> '12345678901'
      or v_retry.provider_content_id <> v_link.provider_content_id
      or v_retry.linked_at <> v_link.linked_at then
    raise exception 'TikTok exact link or retry did not return the saved verified match';
  end if;

  select pg_catalog.count(*)::integer into v_total
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  );
  select pg_catalog.count(*)::integer into v_linked_count
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  ) candidate where candidate.linked_at is not null;
  select * into v_candidate
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  ) candidate where candidate.provider_content_id = '12345678901';
  if v_total <> 2 or v_linked_count <> 1
      or v_candidate.connection_id <> '7f980000-0000-4000-8000-000000000005'
      or v_candidate.provider_content_url <> 'https://www.tiktok.com/@selected/video/12345678901'
      or v_candidate.connection_state <> 'connected'
      or not v_candidate.has_video_list_scope
      or v_candidate.sync_state <> 'ready'
      or v_candidate.last_success_at is null
      or not v_candidate.is_in_latest_sync then
    raise exception 'active selected TikTok feed projection was incomplete: %', v_candidate;
  end if;

  foreach v_actor in array array[
      '7f980000-0000-4000-8000-000000000002'::uuid,
      '7f980000-0000-4000-8000-000000000003'::uuid
    ] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_actor::text, true);
    begin
      perform * from public.list_my_creator_campaign_post_candidates(
        '7f980000-0000-4000-8000-000000000004'
      );
      raise exception 'Brand or unrelated Creator read TikTok campaign candidates';
    exception when insufficient_privilege then
      if sqlerrm <> 'campaign_post_tracking_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_result jsonb;
begin
  v_result := public.finish_tiktok_disconnect(
    '7f980000-0000-4000-8000-000000000001',
    '7f980000-0000-4000-8000-000000000005', true
  );
  if v_result ->> 'state' is distinct from 'revoked'
      or v_result ->> 'provider_revocation' is distinct from 'complete' then
    raise exception 'TikTok provider revocation did not complete: %', v_result;
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '7f980000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_saved record;
  v_total integer;
  v_saved_count integer;
  v_placeholder_count integer;
begin
  select pg_catalog.count(*)::integer into v_total
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  );
  select pg_catalog.count(*)::integer into v_saved_count
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  ) candidate where candidate.provider_content_id is not null;
  select pg_catalog.count(*)::integer into v_placeholder_count
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  ) candidate where candidate.provider_content_id is null;
  select * into v_saved
  from public.list_my_creator_campaign_post_candidates(
    '7f980000-0000-4000-8000-000000000004'
  ) candidate where candidate.provider_content_id = '12345678901';
  if v_total <> 2 or v_saved_count <> 1 or v_placeholder_count <> 1
      or v_saved.provider_content_url <> 'https://www.tiktok.com/@selected/video/12345678901'
      or v_saved.linked_at is null or v_saved.connection_state <> 'revoked'
      or v_saved.has_video_list_scope
      or v_saved.sync_state <> 'never_synced'
      or v_saved.last_success_at is not null
      or v_saved.is_in_latest_sync then
    raise exception 'revoked TikTok feed did not retain only the exact saved match: %', v_saved;
  end if;
end;
$$;
reset role;

update public.deals set stage = 'contract_pending'
where id = '7f980000-0000-4000-8000-000000000004';
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if public.begin_tiktok_performance_sync_for_deal(
      '7f980000-0000-4000-8000-000000000001',
      '7f980000-0000-4000-8000-000000000005',
      '7f980000-0000-4000-8000-000000000004'
    ) is distinct from '{"status":"campaign_post_tracking_unavailable"}'::jsonb then
    raise exception 'TikTok calendar allowed a refresh for a deal outside the eligible stages';
  end if;
end;
$$;
reset role;

\endif

rollback;
select 'tiktok_campaign_post_sync_deal_binding PASS' as result;

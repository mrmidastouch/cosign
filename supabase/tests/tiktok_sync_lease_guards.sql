-- Rollback-only exact TikTok synchronization and historical campaign links.
begin;
set constraints deals_current_contract_version_fk deferred;

create function pg_temp.expect_tiktok_sync_stale(
  p_owner uuid, p_connection uuid, p_lease uuid, p_provider text, p_scopes text[]
) returns void language plpgsql as $$
begin
  perform public.finish_tiktok_sync(p_owner, p_connection, p_lease, p_provider, p_scopes, '[]', true, true);
  raise exception 'Stale TikTok result could overwrite verified metrics or issue Daily evidence';
exception when sqlstate '55000' then
  if sqlerrm <> 'tiktok_sync_lease_stale' then raise; end if;
end;
$$;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_other uuid := gen_random_uuid();
  v_brand uuid := gen_random_uuid();
  v_profile uuid := gen_random_uuid();
  v_brand_profile uuid := gen_random_uuid();
  v_workspace uuid := gen_random_uuid();
  v_campaign uuid := gen_random_uuid();
  v_application uuid := gen_random_uuid();
  v_deal uuid := gen_random_uuid();
  v_selected uuid := gen_random_uuid();
  v_unselected uuid := gen_random_uuid();
  v_request uuid := gen_random_uuid();
  v_provider constant text := 'disposable-tiktok-lease-selected';
  v_scopes constant text[] := array['user.info.basic', 'video.list'];
  v_nonce constant text := 'abcdefghijklmnop';
  v_refresh_nonce constant text := '0123456789abcdef';
  v_oauth_nonce constant text := 'fedcba9876543210';
  v_saved constant text := '179040004201';
  v_unlinked constant text := '179040004202';
  v_saved_url constant text := 'https://www.tiktok.com/@fixture/video/179040004201';
  v_videos jsonb := jsonb_build_array(
    jsonb_build_object('content_id', v_saved, 'content_url', v_saved_url, 'content_created_at', now() - interval '2 days',
      'view_count', 42, 'like_count', 4, 'comment_count', 2, 'share_count', 1),
    jsonb_build_object('content_id', v_unlinked, 'content_url', 'https://www.tiktok.com/@fixture/video/179040004202',
      'content_created_at', now() - interval '1 day', 'view_count', 28, 'like_count', 3, 'comment_count', 0, 'share_count', 0)
  );
  v_rpc text;
  v_material jsonb;
  v_record record;
  v_lease uuid;
  v_old_lease uuid;
  v_state_hash constant text := repeat('e', 64);
  v_code text;
  v_success_at timestamptz;
  v_outbox_before bigint;
begin
  foreach v_rpc in array array[
    'public.begin_tiktok_sync_lease(uuid,uuid,uuid)',
    'public.refresh_tiktok_sync_credentials(uuid,uuid,uuid,text,text,timestamptz,timestamptz,text[])',
    'public.finish_tiktok_sync(uuid,uuid,uuid,text,text[],jsonb,boolean,boolean)',
    'public.fail_tiktok_sync(uuid,uuid,uuid,text)',
    'public.begin_tiktok_performance_sync(uuid,uuid)',
    'public.begin_tiktok_performance_sync_for_deal(uuid,uuid,uuid)',
    'public.refresh_tiktok_performance_credentials(uuid,uuid,text,text,timestamptz,timestamptz,text[])',
    'public.record_tiktok_performance_snapshot_with_coverage(uuid,uuid,text,text[],jsonb,boolean)',
    'public.fail_tiktok_performance_sync(uuid,uuid,text)'
  ] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'TikTok lease RPC % is not service-only', v_rpc;
    end if;
  end loop;
  if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = 'tiktok_sync_leases' and rowsecurity)
    or has_table_privilege('anon', 'cosign_private.tiktok_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.tiktok_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('service_role', 'cosign_private.tiktok_sync_leases', 'select,insert,update,delete') then
    raise exception 'TikTok lease has direct table access';
  end if;

  insert into auth.users (id) values (v_owner), (v_other), (v_brand);
  insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
    (v_profile, 'creator', 'tiktok_lease_owner', 'TikTok Lease Creator', v_owner),
    (gen_random_uuid(), 'creator', 'tiktok_lease_other', 'Other Lease Creator', v_other),
    (v_brand_profile, 'brand', 'tiktok_lease_brand', 'TikTok Lease Brand', v_brand);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    select owner_user_id, id, 'complete' from public.profiles where owner_user_id in (v_owner, v_other);
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_workspace, v_brand_profile, v_brand);
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_brand, 'owner');
  insert into public.campaigns (id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'ugc', 'invite_only', 'draft', 'closed', v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title) values (v_campaign, 1, 'ugc', 'TikTok Lease Verification');
  insert into public.campaign_ugc_details (campaign_id, version, posting_model, required_platform, creator_account_setup)
    values (v_campaign, 1, 'Creator posts to an existing account', 'tiktok', 'existing_account');
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_owner, v_profile, 'accepted');
  insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
      creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id)
    values (v_deal, v_application, v_campaign, 1, v_workspace, v_owner, v_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (deal_id, version, state, commercial_terms, legal_template_version,
      created_by_user_id, sent_at, signed_at)
    values (v_deal, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}',
      'tiktok-lease-fixture-v1', v_brand, now(), now());
  insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at)
    values (v_selected, v_owner, 'tiktok', v_provider, 'tiktok_lease_owner', 'connected', now() - interval '1 day'),
      (v_unselected, v_owner, 'tiktok', 'disposable-tiktok-lease-unselected', 'tiktok_lease_unselected', 'connected', now() - interval '1 day');
  insert into public.application_account_selections (application_id, creator_user_id, connection_id, position)
    values (v_application, v_owner, v_selected, 1);
  insert into cosign_private.tiktok_connection_credentials (connection_id, creator_user_id, encrypted_tokens, nonce,
      access_expires_at, refresh_expires_at, granted_scopes)
    values (v_selected, v_owner, repeat('S', 48), v_nonce, now() + interval '1 day', now() + interval '3 days', v_scopes),
      (v_unselected, v_owner, repeat('U', 48), v_nonce, now() + interval '1 day', now() + interval '3 days', v_scopes);

  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  for v_record in select * from (values
    (v_other, v_selected, null::uuid, 'connection_unavailable'),
    (v_other, v_selected, v_deal, 'campaign_post_tracking_unavailable'),
    (v_owner, v_unselected, v_deal, 'campaign_post_tracking_unavailable'),
    (v_owner, v_selected, gen_random_uuid(), 'campaign_post_tracking_unavailable')
  ) denied(actor, connection_id, deal_id, status) loop
    v_material := public.begin_tiktok_sync_lease(v_record.actor, v_record.connection_id, v_record.deal_id);
    if v_material->>'status' is distinct from v_record.status or v_material ?| array['sync_id','encrypted_tokens','nonce'] then
      raise exception 'Wrong owner, connection, or deal obtained leased TikTok credentials';
    end if;
  end loop;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, v_deal);
  v_lease := (v_material->>'sync_id')::uuid;
  if v_material->>'status' is distinct from 'ready' or v_lease is null or v_material->>'nonce' is distinct from v_nonce
    or v_material->>'provider_account_id' is distinct from v_provider or v_material->'granted_scopes' is distinct from to_jsonb(v_scopes) then
    raise exception 'Selected TikTok campaign did not issue the exact read-only lease';
  end if;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
  if v_material->>'status' is distinct from 'sync_in_progress' or v_material ?| array['sync_id','encrypted_tokens'] then
    raise exception 'Account Performance obtained a second lease or credentials during campaign sync';
  end if;
  if public.fail_tiktok_sync(v_other, v_selected, v_lease, 'permission_revoked') is distinct from false
    or public.refresh_tiktok_sync_credentials(v_other, v_selected, v_lease, repeat('X', 48), v_refresh_nonce,
      now() + interval '2 days', now() + interval '4 days', v_scopes) is distinct from false then
    raise exception 'A foreign owner could report TikTok scope loss or rotate credentials';
  end if;
  perform pg_temp.expect_tiktok_sync_stale(v_other, v_selected, v_lease, v_provider, v_scopes);
  reset role;
  if not exists (select from cosign_private.tiktok_sync_leases lease where lease.connection_id = v_selected
    and lease.creator_user_id = v_owner and lease.deal_id = v_deal and lease.sync_id = v_lease
    and lease.credential_nonce = v_nonce and lease.expires_at > clock_timestamp() + interval '2 minutes 50 seconds'
    and lease.expires_at <= clock_timestamp() + interval '3 minutes') then
    raise exception 'Campaign authority was not pinned to its deal, credential, and three-minute lease';
  end if;
  set local role service_role;
  if public.refresh_tiktok_sync_credentials(v_owner, v_selected, v_lease, repeat('R', 48), v_refresh_nonce,
    now() + interval '2 days', now() + interval '4 days', v_scopes) is distinct from true then
    raise exception 'Current campaign sync could not rotate approved TikTok credentials';
  end if;
  if public.finish_tiktok_sync(v_owner, v_selected, v_lease, v_provider, v_scopes, v_videos, true, true) is distinct from 2 then
    raise exception 'Credential rotation prevented the same exact lease from saving its verified feed';
  end if;
  perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_lease, v_provider, v_scopes);
  reset role;
  if exists (select from cosign_private.daily_quest_social_metric_refresh_evidence where connection_id = v_selected) then
    raise exception 'Campaign sync or its replay issued Daily metrics evidence';
  end if;
  select last_success_at into strict v_success_at from cosign_private.creator_performance_sync_state where connection_id = v_selected;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_record from public.link_my_creator_campaign_post(v_deal, v_selected, v_saved, v_request);
  if v_record.provider_content_url is distinct from v_saved_url or v_record.linked_at is null then
    raise exception 'The Creator could not link a verified campaign post';
  end if;
  reset role;
  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;

  update cosign_private.creator_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_selected;
  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, v_deal);
  v_old_lease := (v_material->>'sync_id')::uuid;
  if v_old_lease is null then raise exception 'Selected campaign did not begin a new lease'; end if;
  reset role;
  begin
    delete from public.application_account_selections where application_id = v_application and connection_id = v_selected;
    set local role service_role;
    perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_old_lease, v_provider, v_scopes);
    if public.fail_tiktok_sync(v_owner, v_selected, v_old_lease, 'permission_revoked') is distinct from false
      or public.refresh_tiktok_sync_credentials(v_owner, v_selected, v_old_lease, repeat('X', 48), v_nonce,
        now() + interval '2 days', now() + interval '4 days', v_scopes) is distinct from false then
      raise exception 'Withdrawn campaign selection could still modify TikTok refresh state';
    end if;
    raise exception 'Restore exact campaign selection' using errcode = 'P0441';
  exception when sqlstate 'P0441' then null;
  end;
  begin
    -- Model a concurrent credential rotation without changing the social row.
    update cosign_private.tiktok_connection_credentials set nonce = v_oauth_nonce where connection_id = v_selected;
    set local role service_role;
    perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_old_lease, v_provider, v_scopes);
    if public.fail_tiktok_sync(v_owner, v_selected, v_old_lease, 'permission_revoked') is distinct from false
      or public.refresh_tiktok_sync_credentials(v_owner, v_selected, v_old_lease, repeat('X', 48), v_nonce,
        now() + interval '2 days', now() + interval '4 days', v_scopes) is distinct from false then
      raise exception 'A rotated credential nonce still accepted old TikTok responses';
    end if;
    raise exception 'Restore original exact credential nonce' using errcode = 'P0443';
  exception when sqlstate 'P0443' then null;
  end;
  update cosign_private.tiktok_sync_leases set expires_at = clock_timestamp() - interval '1 second'
    where connection_id = v_selected;
  set local role service_role;
  perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_old_lease, v_provider, v_scopes);
  if public.fail_tiktok_sync(v_owner, v_selected, v_old_lease, 'token_expired') is distinct from false then
    raise exception 'A timed-out lease could still report scope loss';
  end if;
  reset role;
  update cosign_private.creator_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_selected;
  set local role service_role;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
  v_lease := (v_material->>'sync_id')::uuid;
  if v_lease is null or v_lease = v_old_lease or public.fail_tiktok_sync(v_owner, v_selected, v_lease, 'provider_error') is distinct from true then
    raise exception 'Performance could not replace the expired campaign lease and record a transient failure';
  end if;
  reset role;
  if (select count(*) from cosign_private.creator_performance_snapshots where connection_id = v_selected) <> 2
    or not exists (select from cosign_private.creator_performance_sync_state where connection_id = v_selected
      and last_success_at = v_success_at and failure_code = 'provider_error') then
    raise exception 'Temporary provider failure erased verified TikTok metrics';
  end if;

  foreach v_code in array array['permission_revoked','token_expired'] loop
    begin
      update cosign_private.creator_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
        where connection_id = v_selected;
      set local role service_role;
      v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
      v_lease := (v_material->>'sync_id')::uuid;
      if v_lease is null or public.fail_tiktok_sync(v_owner, v_selected, v_lease, v_code) is distinct from true then
        raise exception 'Current TikTok lease could not settle confirmed scope loss %', v_code;
      end if;
      if public.fail_tiktok_sync(v_owner, v_selected, v_lease, v_code) is distinct from false then
        raise exception 'An already consumed TikTok failure was accepted';
      end if;
      v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, v_deal);
      if v_material->>'status' is distinct from (case when v_code = 'token_expired' then 'reconnect_required' else 'permission_required' end)
        or v_material ?| array['sync_id','encrypted_tokens','nonce'] then
        raise exception 'Scope-limited TikTok granted current campaign access or credential material';
      end if;
      reset role;
      if exists (select from cosign_private.creator_performance_snapshots where connection_id = v_selected)
        or not exists (select from cosign_private.creator_performance_sync_state where connection_id = v_selected
          and failure_code = v_code and last_success_at is null and not feed_coverage_complete)
        or (select granted_scopes from cosign_private.tiktok_connection_credentials where connection_id = v_selected)
          is distinct from array['user.info.basic'] then
        raise exception 'Confirmed TikTok scope loss left stale snapshot or scope history';
      end if;
      perform set_config('request.jwt.claim.role', 'authenticated', true);
      set local role authenticated;
      if not exists (select from public.list_my_creator_campaign_post_candidates(v_deal)
          where provider_content_id = v_saved and linked_at is not null and not has_video_list_scope and not is_in_latest_sync)
        or exists (select from public.list_my_creator_campaign_post_candidates(v_deal) where provider_content_id = v_unlinked)
        or not exists (select from public.get_my_creator_performance()
          where connection_id = v_selected and not has_video_list_scope and content_id is null and failure_code = v_code)
        or not exists (select from public.get_my_creator_campaign_post_link_receipt(v_deal, v_selected, v_saved, v_request, 'tiktok')
          where provider_content_url = v_saved_url) then
        raise exception 'Revoked TikTok metrics or unlinked posts stayed visible, or the saved post receipt was lost';
      end if;
      raise exception 'Restore grant for reauthorization coverage' using errcode = 'P0442';
    exception when sqlstate 'P0442' then null;
    end;
  end loop;

  begin
    update cosign_private.creator_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
      where connection_id = v_selected;
    set local role service_role;
    v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
    v_lease := (v_material->>'sync_id')::uuid;
    if v_lease is null or public.refresh_tiktok_sync_credentials(v_owner, v_selected, v_lease,
      repeat('B', 48), v_oauth_nonce, now() + interval '2 days', now() + interval '4 days',
      array['user.info.basic']) is distinct from true then
      raise exception 'A narrowed provider renewal did not preserve the valid replacement token';
    end if;
    perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_lease, v_provider, v_scopes);
    v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
    if v_material->>'status' is distinct from 'permission_required' or v_material ?| array['sync_id','encrypted_tokens','nonce'] then
      raise exception 'A narrowed renewal still allowed Performance to start without video consent';
    end if;
    reset role;
    if not exists (select from cosign_private.tiktok_connection_credentials where connection_id = v_selected
        and nonce = v_oauth_nonce and encrypted_tokens = repeat('B', 48) and granted_scopes = array['user.info.basic'])
      or exists (select from cosign_private.creator_performance_snapshots where connection_id = v_selected)
      or exists (select from cosign_private.tiktok_sync_leases where connection_id = v_selected)
      or not exists (select from cosign_private.creator_campaign_post_links where deal_id = v_deal and provider_content_id = v_saved) then
      raise exception 'A narrowed renewal retained video authority or removed the saved campaign post';
    end if;
    raise exception 'Restore full grant for exact reauthorization' using errcode = 'P0444';
  exception when sqlstate 'P0444' then null;
  end;

  update cosign_private.creator_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_selected;
  set local role service_role;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
  v_old_lease := (v_material->>'sync_id')::uuid;
  perform public.create_tiktok_performance_oauth_attempt(v_state_hash, v_owner, 'ios', v_selected);
  perform * from public.claim_tiktok_oauth_attempt(v_state_hash, 'ios', v_owner);
  v_material := public.store_tiktok_oauth_connection(v_state_hash, v_provider, 'Reauthorized TikTok Fixture',
    repeat('N', 48), v_oauth_nonce, now() + interval '1 day', now() + interval '3 days', v_scopes);
  if v_old_lease is null or v_material->>'id' is distinct from v_selected::text then
    raise exception 'Reauthorization did not reuse the exact active TikTok connection';
  end if;
  perform pg_temp.expect_tiktok_sync_stale(v_owner, v_selected, v_old_lease, v_provider, v_scopes);
  if public.fail_tiktok_sync(v_owner, v_selected, v_old_lease, 'permission_revoked') is distinct from false
    or public.refresh_tiktok_sync_credentials(v_owner, v_selected, v_old_lease, repeat('X', 48), v_refresh_nonce,
      now() + interval '2 days', now() + interval '4 days', v_scopes) is distinct from false then
    raise exception 'Same-account OAuth replacement left its previous writers active';
  end if;
  reset role;
  if exists (select from cosign_private.creator_performance_snapshots where connection_id = v_selected)
    or (select nonce from cosign_private.tiktok_connection_credentials where connection_id = v_selected) is distinct from v_oauth_nonce then
    raise exception 'Same-account reauthorization retained previous metrics or lost new credentials';
  end if;
  set local role service_role;
  v_material := public.begin_tiktok_sync_lease(v_owner, v_selected, null);
  v_lease := (v_material->>'sync_id')::uuid;
  if v_lease is null or v_lease = v_old_lease or v_material->>'encrypted_tokens' is distinct from repeat('N', 48) then
    raise exception 'The new TikTok OAuth grant could not start its own lease';
  end if;
  if public.finish_tiktok_sync(v_owner, v_selected, v_lease, v_provider, v_scopes, v_videos, true, true) is distinct from 2 then
    raise exception 'Exact new Performance lease could not record the accepted snapshot';
  end if;
  reset role;
  if (select count(*) from cosign_private.daily_quest_social_metric_refresh_evidence
      where connection_id = v_selected and platform = 'tiktok') <> 1
    or (select count(*) from cosign_private.creator_campaign_post_links where deal_id = v_deal and connection_id = v_selected) <> 1
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before then
    raise exception 'Valid refresh did not isolate Daily evidence, saved link, or delivery';
  end if;
end;
$$;

rollback;
select 'tiktok_sync_lease_guards PASS' as result;

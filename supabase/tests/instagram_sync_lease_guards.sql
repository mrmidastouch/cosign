-- Rollback-only verified Instagram media, profile metrics, and link history.
begin;
set constraints deals_current_contract_version_fk deferred;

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
  v_connection uuid := gen_random_uuid();
  v_unselected uuid := gen_random_uuid();
  v_request uuid := gen_random_uuid();
  v_provider constant text := '179040001001';
  v_integration constant text := '178040001001';
  v_token constant text := 'synthetic-instagram-lease-token';
  v_reconnected_token constant text := 'synthetic-instagram-reconnected-token';
  v_nonce constant text := 'abcdefghijklmnop';
  v_reconnected_nonce constant text := 'bcdefghijklmnopq';
  v_scopes constant text[] := array['instagram_basic'];
  v_rows jsonb := jsonb_build_array(
    jsonb_build_object('content_id', '179040001201', 'content_url', 'https://www.instagram.com/p/LeaseSaved/',
      'media_type', 'IMAGE', 'content_created_at', now() - interval '2 days'),
    jsonb_build_object('content_id', '179040001202', 'content_url', 'https://www.instagram.com/reel/LeaseUnlinked/',
      'media_type', 'VIDEO', 'content_created_at', now() - interval '1 day')
  );
  v_rpc text;
  v_result jsonb;
  v_record record;
  v_old_lease uuid;
  v_lease uuid;
  v_success_at timestamptz;
  v_outbox bigint;
  v_notices bigint;
begin
  foreach v_rpc in array array[
    'public.begin_instagram_sync_lease(uuid,uuid,text,uuid)',
    'public.finish_instagram_campaign_sync_lease(uuid,uuid,uuid,jsonb,text,timestamptz)',
    'public.finish_instagram_performance_sync_lease(uuid,uuid,uuid,bigint,bigint,timestamptz,boolean)',
    'public.fail_instagram_sync_lease(uuid,uuid,text,uuid,text)'
  ] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Instagram leased sync RPC % is not service-only', v_rpc;
    end if;
  end loop;
  foreach v_rpc in array array[
    'public.begin_instagram_media_sync(uuid,uuid)',
    'public.begin_instagram_media_sync_for_deal(uuid,uuid,uuid)',
    'public.finish_instagram_media_sync(uuid,uuid,uuid,jsonb,text,timestamptz)',
    'public.fail_instagram_media_sync(uuid,uuid,uuid,text)',
    'public.begin_instagram_performance_sync(uuid,uuid)',
    'public.finish_instagram_performance_sync(uuid,uuid,bigint,bigint,timestamptz)',
    'public.finish_instagram_performance_sync_with_daily_evidence(uuid,uuid,bigint,bigint,timestamptz)',
    'public.fail_instagram_performance_sync(uuid,uuid,text)',
    'public.update_instagram_performance_token(uuid,uuid,text,text,timestamptz)'
  ] loop
    if has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Legacy Instagram sync RPC % bypasses the shared lease', v_rpc;
    end if;
  end loop;
  if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = 'instagram_sync_leases' and rowsecurity)
    or has_table_privilege('anon', 'cosign_private.instagram_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.instagram_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('service_role', 'cosign_private.instagram_sync_leases', 'select,insert,update,delete') then
    raise exception 'Instagram lease material has direct table access';
  end if;

  insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
    (v_owner, 'instagram-lease-owner@example.test', now(), now(), now()),
    (v_other, 'instagram-lease-other@example.test', now(), now(), now()),
    (v_brand, 'instagram-lease-brand@example.test', now(), now(), now());
  insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
    (v_profile, 'creator', 'instagram_lease_owner', 'Instagram Lease Creator', v_owner),
    (gen_random_uuid(), 'creator', 'instagram_lease_other', 'Other Lease Creator', v_other),
    (v_brand_profile, 'brand', 'instagram_lease_brand', 'Instagram Lease Brand', v_brand);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    select owner_user_id, id, 'complete' from public.profiles where owner_user_id in (v_owner, v_other);
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_workspace, v_brand_profile, v_brand);
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_brand, 'owner');
  insert into public.campaigns (id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'ugc', 'invite_only', 'draft', 'closed', v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title)
    values (v_campaign, 1, 'ugc', 'Instagram Lease Verification');
  insert into public.campaign_ugc_details (campaign_id, version, posting_model, required_platform, creator_account_setup)
    values (v_campaign, 1, 'Creator posts to an existing account', 'instagram', 'existing_account');
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_owner, v_profile, 'accepted');
  insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
      creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id)
    values (v_deal, v_application, v_campaign, 1, v_workspace, v_owner, v_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (deal_id, version, state, commercial_terms, legal_template_version,
      created_by_user_id, sent_at, signed_at)
    values (v_deal, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}',
      'instagram-lease-fixture-v1', v_brand, now(), now());
  insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id,
      display_handle, state, ownership_verified_at) values
    (v_connection, v_owner, 'instagram', v_provider, 'instagram_lease_owner', 'connected', now() - interval '1 day'),
    (v_unselected, v_owner, 'instagram', '179040001002', 'instagram_lease_unselected', 'connected', now() - interval '1 day');
  insert into public.application_account_selections (application_id, creator_user_id, connection_id, position)
    values (v_application, v_owner, v_connection, 1);
  insert into cosign_private.instagram_connection_credentials (connection_id, creator_user_id, app_scoped_user_id,
      encrypted_tokens, nonce, access_expires_at, granted_scopes, client_business_id, config_id) values
    (v_connection, v_owner, v_integration, v_token, v_nonce, now() + interval '30 days', v_scopes, '177040001001', '123040001001'),
    (v_unselected, v_owner, '178040001002', v_token, v_nonce, now() + interval '30 days', v_scopes, '177040001001', '123040001001');

  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  for v_record in select * from (values
    ('campaign', null::uuid), ('performance', v_deal)
  ) invalid_scope(kind, deal_id) loop
    begin
      perform public.begin_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_record.deal_id);
      raise exception 'Instagram lease accepted a deal in the wrong sync scope';
    exception when invalid_parameter_value then
      if sqlerrm <> 'invalid_instagram_sync_lease' then raise; end if;
    end;
  end loop;
  for v_record in select * from (values
    (v_other, v_connection, v_deal), (v_owner, v_unselected, v_deal), (v_owner, v_connection, gen_random_uuid())
  ) denied(actor, connection_id, deal_id) loop
    v_result := public.begin_instagram_sync_lease(v_record.actor, v_record.connection_id, 'campaign', v_record.deal_id);
    if v_result->>'status' is distinct from 'connection_unavailable'
      or v_result ?| array['lease_id', 'encrypted_tokens', 'nonce'] then
      raise exception 'Wrong owner, deal, or selected asset received Instagram credentials';
    end if;
  end loop;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  v_old_lease := (v_result->>'lease_id')::uuid;
  if v_result->>'status' is distinct from 'ready' or v_old_lease is null
    or v_result->>'provider_account_id' is distinct from v_provider
    or v_result->>'encrypted_tokens' is distinct from v_token
    or v_result->'granted_scopes' is distinct from to_jsonb(v_scopes) then
    raise exception 'Exact selected Instagram deal did not return its leased read-only material';
  end if;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'performance', null);
  if v_result->>'status' is distinct from 'sync_in_progress' or v_result ?| array['lease_id', 'encrypted_tokens', 'nonce']
    or public.finish_instagram_campaign_sync_lease(v_other, v_connection, v_old_lease, v_rows, 'ready', clock_timestamp())
      is distinct from false
    or public.finish_instagram_performance_sync_lease(v_owner, v_connection, v_old_lease, 99, 99, clock_timestamp(), true)
      is distinct from false
    or public.fail_instagram_sync_lease(v_owner, v_connection, 'performance', v_old_lease, 'permission_revoked')
      is distinct from false then
    raise exception 'Overlapping or substituted Instagram scope could touch current lease material';
  end if;
  reset role;
  if not exists (select from cosign_private.instagram_sync_leases lease
    where lease.connection_id = v_connection and lease.creator_user_id = v_owner and lease.deal_id = v_deal
      and lease.lease_id = v_old_lease and lease.credential_nonce = v_nonce
      and lease.expires_at > clock_timestamp() + interval '2 minutes 50 seconds'
      and lease.expires_at <= clock_timestamp() + interval '3 minutes') then
    raise exception 'Campaign lease did not store its exact deal, credential, or three-minute expiry';
  end if;

  for v_record in select * from (values ('selection'), ('stage')) options(lost_scope) loop
    begin
      if v_record.lost_scope = 'selection' then
        delete from public.application_account_selections
          where application_id = v_application and connection_id = v_connection;
      else
        update public.deals set stage = 'read_only_archive' where id = v_deal;
      end if;
      set local role service_role;
      if public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_old_lease, v_rows, 'ready', clock_timestamp())
          is distinct from false
        or public.fail_instagram_sync_lease(v_owner, v_connection, 'campaign', v_old_lease, 'permission_revoked') is distinct from false then
        raise exception 'Ineligible campaign % still allowed a prior Instagram lease to write', v_record.lost_scope;
      end if;
      raise exception 'Restore exact campaign eligibility' using errcode = 'P0411';
    exception when sqlstate 'P0411' then null;
    end;
  end loop;
  begin
    update cosign_private.instagram_connection_credentials set nonce = v_reconnected_nonce
      where connection_id = v_connection;
    set local role service_role;
    if public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_old_lease, v_rows, 'ready', clock_timestamp())
        is distinct from false
      or public.fail_instagram_sync_lease(v_owner, v_connection, 'campaign', v_old_lease, 'permission_revoked') is distinct from false then
      raise exception 'A superseded Instagram nonce could still write';
    end if;
    raise exception 'Restore original exact nonce' using errcode = 'P0412';
  exception when sqlstate 'P0412' then null;
  end;
  update cosign_private.instagram_sync_leases set expires_at = clock_timestamp() - interval '1 second'
    where connection_id = v_connection;
  set local role service_role;
  if public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_old_lease, v_rows, 'ready', clock_timestamp())
      is distinct from false
    or public.fail_instagram_sync_lease(v_owner, v_connection, 'campaign', v_old_lease, 'permission_revoked') is distinct from false then
    raise exception 'An expired Instagram lease could still finish or fail';
  end if;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'performance', null);
  v_lease := (v_result->>'lease_id')::uuid;
  if v_result->>'status' is distinct from 'ready' or v_lease is null or v_lease = v_old_lease then
    raise exception 'Performance did not take over after the shared campaign lease expired';
  end if;
  if public.finish_instagram_performance_sync_lease(v_owner, v_connection, v_lease, 123, 2, clock_timestamp(), false)
      is distinct from true then
    raise exception 'Current Performance lease could not save verified metrics';
  end if;
  if public.finish_instagram_performance_sync_lease(v_owner, v_connection, v_lease, 456, 3, clock_timestamp(), true)
      is distinct from false then
    raise exception 'Settled Performance lease was replayed and could emit Daily evidence';
  end if;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'performance', null);
  if v_result->>'status' is distinct from 'rate_limited' or v_result ?| array['lease_id', 'encrypted_tokens'] then
    raise exception 'Shared lease changed the existing Performance cooldown';
  end if;
  reset role;
  if exists (select from cosign_private.daily_quest_social_metric_refresh_evidence where connection_id = v_connection)
    or not exists (select from cosign_private.instagram_performance_snapshots where connection_id = v_connection
      and follower_count = 123 and media_count = 2 and verified) then
    raise exception 'Exact Performance finish did not isolate evidence and verified metrics';
  end if;

  update cosign_private.instagram_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_connection;
  set local role service_role;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  v_lease := (v_result->>'lease_id')::uuid;
  if public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_lease, v_rows, 'ready', clock_timestamp())
      is distinct from true then
    raise exception 'Exact current campaign lease did not save verified media';
  end if;
  if public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_lease, '[]', 'ready', clock_timestamp())
      is distinct from false then raise exception 'Settled campaign lease rewrote verified media'; end if;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  if v_result->>'status' is distinct from 'rate_limited' or v_result ?| array['lease_id','encrypted_tokens'] then
    raise exception 'Shared lease changed the existing campaign cooldown';
  end if;
  reset role;
  select last_success_at into strict v_success_at from cosign_private.instagram_campaign_media_sync_state
    where connection_id = v_connection;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_record from public.link_my_creator_instagram_campaign_post(v_deal, v_connection, '179040001201', v_request);
  if v_record.provider_content_url is distinct from 'https://www.instagram.com/p/LeaseSaved/'
    or v_record.linked_at is null then raise exception 'Fixture failed to save the exact eligible Instagram post'; end if;
  reset role;
  select count(*) into v_outbox from cosign_private.notification_delivery_outbox;
  select count(*) into v_notices from public.in_app_notifications where deal_id = v_deal;

  perform set_config('request.jwt.claim.role', 'service_role', true);
  for v_record in select * from (values ('campaign', v_deal), ('performance', null::uuid)) scopes(kind, deal_id) loop
    update cosign_private.instagram_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
      where connection_id = v_connection;
    update cosign_private.instagram_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
      where connection_id = v_connection;
    set local role service_role;
    v_result := public.begin_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_record.deal_id);
    v_lease := (v_result->>'lease_id')::uuid;
    if public.fail_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_lease, 'provider_error') is distinct from true then
      raise exception 'Exact transient % failure was not acknowledged', v_record.kind;
    end if;
    reset role;
  end loop;
  if (select count(*) from cosign_private.instagram_campaign_media_snapshots where connection_id = v_connection) <> 2
    or not exists (select from cosign_private.instagram_campaign_media_sync_state where connection_id = v_connection
      and last_success_at = v_success_at and failure_code = 'provider_error')
    or not exists (select from cosign_private.instagram_performance_snapshots where connection_id = v_connection and follower_count = 123) then
    raise exception 'A transient provider error removed verified cached media or metrics';
  end if;

  for v_record in select * from (values ('campaign', v_deal, 'permission_revoked'),
    ('performance', null::uuid, 'token_expired')) failures(kind, deal_id, code) loop
    begin
      update cosign_private.instagram_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
        where connection_id = v_connection;
      update cosign_private.instagram_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
        where connection_id = v_connection;
      set local role service_role;
      v_result := public.begin_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_record.deal_id);
      v_lease := (v_result->>'lease_id')::uuid;
      if public.fail_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_lease, v_record.code) is distinct from true then
        raise exception 'Exact Instagram % failure did not settle its active lease', v_record.code;
      end if;
      if public.fail_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_lease, v_record.code) is distinct from false then
        raise exception 'An already consumed Instagram failure lease was accepted';
      end if;
      v_result := public.begin_instagram_sync_lease(v_owner, v_connection, v_record.kind, v_record.deal_id);
      if v_result->>'status' is distinct from 'permission_unavailable'
        or v_result ?| array['lease_id','encrypted_tokens','nonce'] then
        raise exception 'Permission-limited Instagram exposed credentials to a new refresh';
      end if;
      reset role;
      if exists (select from cosign_private.instagram_campaign_media_snapshots where connection_id = v_connection)
        or exists (select from cosign_private.instagram_performance_snapshots where connection_id = v_connection)
        or (select state::text from public.creator_social_connections where id = v_connection) is distinct from 'permission_limited'
        or not exists (select from cosign_private.instagram_connection_credentials where connection_id = v_connection
          and app_scoped_user_id = v_integration and nonce = v_nonce) then
        raise exception 'Permission loss did not clear both verified caches and retain callback binding';
      end if;
      perform set_config('request.jwt.claim.role', 'authenticated', true);
      set local role authenticated;
      if not exists (select from public.list_my_creator_instagram_campaign_post_candidates(v_deal)
        where provider_content_id = '179040001201' and linked_at is not null and not has_video_list_scope and not is_in_latest_sync)
        or exists (select from public.list_my_creator_instagram_campaign_post_candidates(v_deal)
          where provider_content_id = '179040001202')
        or not exists (select from public.get_my_instagram_performance() performance
          where performance.connection_id = v_connection and performance.connection_state = 'permission_limited'
            and performance.sync_state = 'unavailable' and performance.failure_code = v_record.code
            and performance.follower_count is null and performance.media_count is null and performance.last_success_at is null) then
        raise exception 'Permission loss did not preserve the saved match and clear readable metrics';
      end if;
      perform set_config('request.jwt.claim.role', 'service_role', true);
      set local role service_role;
      if public.revoke_instagram_oauth_connections(repeat('e', 64), v_integration) is distinct from 1 then
        raise exception 'An exact provider deauthorization could not find the permission-limited asset';
      end if;
      reset role;
      if exists (select from cosign_private.instagram_connection_credentials where connection_id = v_connection)
        or not exists (select from cosign_private.instagram_connection_credentials where connection_id = v_unselected) then
        raise exception 'Provider revocation failed to remove the exact affected credential only';
      end if;
      raise exception 'Restore active Instagram fixture' using errcode = 'P0413';
    exception when sqlstate 'P0413' then null;
    end;
  end loop;

  update cosign_private.instagram_performance_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_connection;
  set local role service_role;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'performance', null);
  v_old_lease := (v_result->>'lease_id')::uuid;
  perform public.create_instagram_oauth_attempt(repeat('d', 64), v_owner);
  perform public.claim_instagram_oauth_attempt(repeat('d', 64));
  v_result := public.store_instagram_unified_oauth_connections(
    repeat('d', 64), '177040001001', v_integration, '123040001001',
    jsonb_build_array(jsonb_build_object('provider_account_id', v_provider, 'display_handle', 'reauthorized_instagram',
      'encrypted_tokens', v_reconnected_token, 'nonce', v_reconnected_nonce)),
    now() + interval '30 days', v_scopes);
  if v_old_lease is null or v_result->0->>'id' is distinct from v_connection::text
    or public.finish_instagram_performance_sync_lease(v_owner, v_connection, v_old_lease, 456, 3, clock_timestamp(), true)
      is distinct from false
    or public.fail_instagram_sync_lease(v_owner, v_connection, 'performance', v_old_lease, 'token_expired')
      is distinct from false then
    raise exception 'Same-asset Unified Login did not replace the active Instagram lease';
  end if;
  reset role;
  if exists (select from cosign_private.instagram_campaign_media_snapshots where connection_id = v_connection)
    or exists (select from cosign_private.instagram_performance_snapshots where connection_id = v_connection)
    or exists (select from cosign_private.instagram_sync_leases where connection_id = v_connection) then
    raise exception 'Same-asset Unified Login retained active sync or earlier coverage';
  end if;
  set local role service_role;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'performance', null);
  v_lease := (v_result->>'lease_id')::uuid;
  if v_result->>'encrypted_tokens' is distinct from v_reconnected_token or v_lease = v_old_lease
    or public.finish_instagram_performance_sync_lease(v_owner, v_connection, v_lease, 456, 3, clock_timestamp(), true)
      is distinct from true then
    raise exception 'Exact replacement grant could not save manual-refresh evidence';
  end if;
  v_result := public.begin_instagram_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  v_lease := (v_result->>'lease_id')::uuid;
  if v_lease is null then raise exception 'Campaign could not acquire its lease before disconnect'; end if;
  v_result := public.disconnect_instagram_oauth_connection(v_owner, v_connection);
  if v_result->>'state' is distinct from 'disconnected'
    or public.finish_instagram_campaign_sync_lease(v_owner, v_connection, v_lease, v_rows, 'ready', clock_timestamp())
      is distinct from false then
    raise exception 'A disconnected Instagram lease could still save active coverage';
  end if;
  reset role;
  if exists (select from cosign_private.instagram_sync_leases where connection_id = v_connection)
    or exists (select from cosign_private.instagram_performance_snapshots where connection_id = v_connection)
    or exists (select from cosign_private.instagram_connection_credentials where connection_id = v_connection)
    or (select count(*) from cosign_private.daily_quest_social_metric_refresh_evidence
      where connection_id = v_connection and platform = 'instagram') <> 1
    or (select count(*) from cosign_private.creator_instagram_campaign_post_links where deal_id = v_deal) <> 1
    or (select count(*) from public.in_app_notifications where deal_id = v_deal) <> v_notices
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox then
    raise exception 'Reauthorization or disconnect duplicated evidence/delivery or removed the historical link';
  end if;
end;
$$;

rollback;
select 'instagram_sync_lease_guards PASS' as result;

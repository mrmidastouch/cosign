-- Rollback-only verification of read-only YouTube sync leases and saved deal links.
begin;
set constraints deals_current_contract_version_fk deferred;

create function pg_temp.expect_youtube_sync_denied(
  p_statement text, p_state text default '55000', p_error text default 'youtube_sync_lease_stale'
)
returns void language plpgsql as $$
begin
  execute p_statement;
  raise exception 'A mismatched YouTube request passed validation';
exception when others then
  if sqlstate <> p_state or sqlerrm <> p_error then raise; end if;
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
  v_connection uuid := gen_random_uuid();
  v_unselected uuid := gen_random_uuid();
  v_link_request uuid := gen_random_uuid();
  v_channel constant text := 'UCLeaseFixtureChannel';
  v_seed_token constant text := 'synthetic-lease-seed-token';
  v_refresh_token constant text := 'synthetic-lease-refreshed-token';
  v_reconnected_token constant text := 'synthetic-lease-reconnected-token';
  v_nonce constant text := '0123456789abcdef';
  v_renewal_nonce constant text := 'fedcba9876543210';
  v_scope_nonce constant text := '1123456789abcdef';
  v_reconnected_nonce constant text := '2123456789abcdef';
  v_data_scope constant text := 'https://www.googleapis.com/auth/youtube.readonly';
  v_analytics_scope constant text := 'https://www.googleapis.com/auth/yt-analytics.readonly';
  v_scopes constant text[] := array[v_data_scope, v_analytics_scope];
  v_metric_rows constant jsonb := '[{"video_id":"QwErTy12345","view_count":42,"like_count":-1,"comment_count":4,"share_count":2,"estimated_minutes_watched":80}]';
  v_media_rows jsonb := jsonb_build_array(
    jsonb_build_object('video_id', 'QwErTy12345', 'title', 'Saved upload', 'published_at', now() - interval '2 days'),
    jsonb_build_object('video_id', 'AsDfGh67890', 'title', 'Unlinked upload', 'published_at', now() - interval '1 day')
  );
  v_period_end date := current_date - 1;
  v_period_start date := v_period_end - 27;
  v_rpc text;
  v_result jsonb;
  v_link record;
  v_case record;
  v_old_sync uuid;
  v_sync uuid;
  v_success_at timestamptz;
  v_outbox_count bigint;
  v_notice_count bigint;
begin
  foreach v_rpc in array array[
    'public.begin_youtube_sync_lease(uuid,uuid,text,uuid)',
    'public.refresh_youtube_sync_credentials(uuid,uuid,text,uuid,text,text,timestamptz,text[])',
    'public.finish_youtube_campaign_media_sync(uuid,uuid,uuid,text,jsonb,text)',
    'public.finish_youtube_performance_sync(uuid,uuid,uuid,text,date,date,jsonb,boolean)',
    'public.fail_youtube_sync(uuid,uuid,text,uuid,text)'
  ] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'YouTube sync RPC % is not service-only', v_rpc;
    end if;
  end loop;
  foreach v_rpc in array array[
    'public.begin_youtube_campaign_media_sync(uuid,uuid)',
    'public.begin_youtube_campaign_media_sync_for_deal(uuid,uuid,uuid)',
    'public.begin_youtube_performance_sync(uuid,uuid)',
    'public.refresh_youtube_performance_credentials(uuid,uuid,text,text,timestamptz)',
    'public.record_youtube_campaign_media_snapshot(uuid,uuid,text,jsonb,text)',
    'public.record_youtube_performance_snapshot(uuid,uuid,text,date,date,jsonb)',
    'public.record_youtube_performance_snapshot_with_daily_evidence(uuid,uuid,text,date,date,jsonb)',
    'public.fail_youtube_campaign_media_sync(uuid,uuid,text)',
    'public.fail_youtube_performance_sync(uuid,uuid,text)'
  ] loop
    if has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Legacy RPC % bypasses YouTube leases', v_rpc;
    end if;
  end loop;
  if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
     and tablename = 'youtube_sync_leases' and rowsecurity)
    or has_table_privilege('service_role', 'cosign_private.youtube_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.youtube_sync_leases', 'select,insert,update,delete')
    or has_table_privilege('anon', 'cosign_private.youtube_sync_leases', 'select,insert,update,delete') then
    raise exception 'YouTube sync leases have direct access';
  end if;

  insert into auth.users (id, email, created_at, updated_at, confirmed_at)
    values (v_owner, 'youtube-lease-owner@example.test', now(), now(), now()),
      (v_other, 'youtube-lease-other@example.test', now(), now(), now()),
      (v_brand, 'youtube-lease-brand@example.test', now(), now(), now());
  insert into public.profiles (id, kind, handle, display_name, owner_user_id)
    values (v_profile, 'creator', 'youtube_lease_fixture', 'YouTube Lease Creator', v_owner),
      (gen_random_uuid(), 'creator', 'youtube_lease_other', 'Other Lease Creator', v_other),
      (v_brand_profile, 'brand', 'youtube_lease_brand', 'YouTube Lease Brand', v_brand);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    select owner_user_id, id, 'complete' from public.profiles where owner_user_id in (v_owner, v_other);
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_workspace, v_brand_profile, v_brand);
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_brand, 'owner');
  insert into public.campaigns (id, brand_workspace_id, kind, visibility, state, application_intake,
    created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'ugc', 'invite_only', 'draft', 'closed', v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title, due_at)
    values (v_campaign, 1, 'ugc', 'YouTube lease verification', now() + interval '5 days');
  insert into public.campaign_ugc_details (campaign_id, version, posting_model, required_platform, creator_account_setup)
    values (v_campaign, 1, 'Creator posts to an existing account', 'youtube', 'existing_account');
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_owner, v_profile, 'accepted');
  insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id)
    values (v_deal, v_application, v_campaign, 1, v_workspace, v_owner, v_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (deal_id, version, state, commercial_terms, legal_template_version,
    created_by_user_id, sent_at, signed_at)
    values (v_deal, 1, 'signed', '{"flat_pay_minor":12500,"currency_code":"USD"}',
      'youtube-lease-fixture-v1', v_brand, now(), now());
  insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle,
    state, ownership_verified_at)
    values (v_connection, v_owner, 'youtube', v_channel, '@youtube_lease_fixture', 'connected', now() - interval '1 day'),
      (v_unselected, v_owner, 'youtube', 'UCLeaseFixtureUnselected', '@youtube_lease_other', 'connected', now() - interval '1 day');
  insert into public.application_account_selections (application_id, creator_user_id, connection_id, position)
    values (v_application, v_owner, v_connection, 1);
  insert into cosign_private.youtube_connection_credentials
    (connection_id, creator_user_id, channel_id, encrypted_tokens, nonce, access_expires_at, granted_scopes)
    values (v_connection, v_owner, v_channel, v_seed_token, v_nonce, now() + interval '1 hour', v_scopes),
      (v_unselected, v_owner, 'UCLeaseFixtureUnselected', v_seed_token, v_nonce, now() + interval '1 hour', v_scopes);
  insert into cosign_private.youtube_performance_sync_state (connection_id, creator_user_id)
    values (v_connection, v_owner);

  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  for v_case in select * from (values (v_other, v_connection, v_deal),
    (v_owner, v_unselected, v_deal), (v_owner, v_connection, gen_random_uuid())
  ) denied(actor_id, connection_id, deal_id) loop
    v_result := public.begin_youtube_sync_lease(v_case.actor_id, v_case.connection_id, 'campaign', v_case.deal_id);
    if v_result->>'status' is distinct from 'connection_unavailable' or v_result ?| array['sync_id','encrypted_tokens'] then
      raise exception 'Wrong owner, connection, or deal obtained YouTube sync material';
    end if;
  end loop;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  v_old_sync := (v_result->>'sync_id')::uuid;
  if v_result->>'status' is distinct from 'ready' or v_old_sync is null or v_result->>'channel_id' is distinct from v_channel
    or v_result->>'encrypted_tokens' is distinct from v_seed_token then
    raise exception 'The exact campaign and owner did not receive leased credential material';
  end if;
  for v_case in select * from (values ('campaign', v_deal), ('performance', null::uuid)) overlap(kind, deal_id) loop
    v_result := public.begin_youtube_sync_lease(v_owner, v_connection, v_case.kind, v_case.deal_id);
    if v_result->>'status' is distinct from 'sync_in_progress' or v_result ?| array['sync_id','encrypted_tokens'] then
      raise exception 'A competing YouTube sync received material while the shared lease was active';
    end if;
  end loop;
  if public.refresh_youtube_sync_credentials(v_other, v_connection, 'campaign', v_old_sync, v_refresh_token,
      v_renewal_nonce, now() + interval '2 hours', v_scopes) is distinct from false
    or public.refresh_youtube_sync_credentials(v_owner, v_connection, 'performance', v_old_sync, v_refresh_token,
      v_renewal_nonce, now() + interval '2 hours', v_scopes) is distinct from false
    or public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_old_sync, v_refresh_token,
      v_nonce, now() + interval '2 hours', v_scopes) is distinct from false
    or public.fail_youtube_sync(v_other, v_connection, 'campaign', v_old_sync, 'permission_revoked') is distinct from false then
    raise exception 'Credential refresh or failure did not obey exact owner/kind/lease binding';
  end if;
  if public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_old_sync, v_refresh_token,
    v_renewal_nonce, now() + interval '2 hours', v_scopes) is distinct from true then
    raise exception 'Exact active campaign lease could not renew credentials';
  end if;
  perform pg_temp.expect_youtube_sync_denied(format(
    'select public.finish_youtube_campaign_media_sync(%L,%L,%L,%L,%L,%L)',
    v_owner, v_connection, v_old_sync, 'UCWrongChannel', v_media_rows, 'ready'), '42501', 'youtube_connection_unavailable');
  begin
    reset role;
    delete from public.application_account_selections
      where application_id = v_application and connection_id = v_connection;
    set local role service_role;
    perform pg_temp.expect_youtube_sync_denied(format(
      'select public.finish_youtube_campaign_media_sync(%L,%L,%L,%L,%L,%L)',
      v_owner, v_connection, v_old_sync, v_channel, v_media_rows, 'ready'));
    if public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_old_sync, v_seed_token,
        v_nonce, now() + interval '3 hours', v_scopes) is distinct from false
      or public.fail_youtube_sync(v_owner, v_connection, 'campaign', v_old_sync, 'provider_error') is distinct from false then
      raise exception 'A removed campaign selection left its leased write paths open';
    end if;
    v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
    if v_result->>'status' is distinct from 'ready' or v_result->>'sync_id' is null
      or (v_result->>'sync_id')::uuid = v_old_sync then
      raise exception 'An invalidated campaign lease still blocked account Performance';
    end if;
    reset role;
    if exists (select from cosign_private.youtube_campaign_media_snapshots where connection_id = v_connection) then
      raise exception 'Revoked campaign selection wrote media';
    end if;
    raise exception 'Restore the exact selected campaign fixture' using errcode = 'P0143';
  exception when sqlstate 'P0143' then null;
  end;
  reset role;
  update cosign_private.youtube_sync_leases set expires_at = clock_timestamp() - interval '1 second'
    where connection_id = v_connection;
  set local role service_role;
  perform pg_temp.expect_youtube_sync_denied(format(
    'select public.finish_youtube_campaign_media_sync(%L,%L,%L,%L,%L,%L)',
    v_owner, v_connection, v_old_sync, v_channel, v_media_rows, 'ready'));
  if public.fail_youtube_sync(v_owner, v_connection, 'campaign', v_old_sync, 'token_expired') is distinct from false then
    raise exception 'Timed-out lease still accepted a credential failure';
  end if;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
  v_sync := (v_result->>'sync_id')::uuid;
  if v_result->>'status' is distinct from 'ready' or v_sync is null or v_sync = v_old_sync
    or v_result->>'encrypted_tokens' is distinct from v_refresh_token then
    raise exception 'Performance did not safely replace an expired campaign lease';
  end if;
  if public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_old_sync, v_seed_token,
      v_nonce, now() + interval '3 hours', v_scopes) is distinct from false then
    raise exception 'Displaced lease overwrote new credential material';
  end if;
  perform pg_temp.expect_youtube_sync_denied(format(
    'select public.finish_youtube_performance_sync(%L,%L,%L,%L,%L,%L,%L,false)',
    v_other, v_connection, v_sync, v_channel, v_period_start, v_period_end, v_metric_rows));
  if public.finish_youtube_performance_sync(v_owner, v_connection, v_sync,
    v_channel, v_period_start, v_period_end, v_metric_rows, false) is distinct from 1 then
    raise exception 'Current performance lease did not accept the exact provider report';
  end if;
  perform pg_temp.expect_youtube_sync_denied(format(
    'select public.finish_youtube_performance_sync(%L,%L,%L,%L,%L,%L,%L,true)',
    v_owner, v_connection, v_sync, v_channel, v_period_start, v_period_end, v_metric_rows));
  reset role;
  if exists (select from cosign_private.daily_quest_youtube_metric_refresh_evidence where connection_id = v_connection)
    or not exists (select from cosign_private.youtube_performance_snapshots where connection_id = v_connection and like_count = -1) then
    raise exception 'Performance finish bypassed Daily evidence selection or lost signed provider metrics';
  end if;

  update cosign_private.youtube_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_connection;
  set local role service_role;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'campaign', null);
  v_sync := (v_result->>'sync_id')::uuid;
  if v_result->>'status' is distinct from 'ready' or v_sync is null
    or public.finish_youtube_campaign_media_sync(v_owner, v_connection, v_sync, v_channel, v_media_rows, 'ready')
      is distinct from 2 then
    raise exception 'The pre-existing Daily public-upload refresh path did not settle its leased feed';
  end if;
  reset role;
  select last_success_at into strict v_success_at from cosign_private.youtube_campaign_media_sync_state
    where connection_id = v_connection;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_link from public.link_my_creator_youtube_campaign_post(
    v_deal, v_connection, 'QwErTy12345', v_link_request);
  if v_link.provider_content_id is distinct from 'QwErTy12345' then
    raise exception 'Fixture could not save an authorized campaign link';
  end if;
  reset role;
  select count(*) into v_outbox_count from cosign_private.notification_delivery_outbox;
  select count(*) into v_notice_count from public.in_app_notifications where deal_id = v_deal;

  update cosign_private.youtube_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
    where connection_id = v_connection;
  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'campaign', v_deal);
  v_sync := (v_result->>'sync_id')::uuid;
  if public.fail_youtube_sync(v_owner, v_connection, 'campaign', v_sync, 'provider_error') is distinct from true then
    raise exception 'Exact transient campaign failure was not acknowledged';
  end if;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
  v_sync := (v_result->>'sync_id')::uuid;
  if public.fail_youtube_sync(v_owner, v_connection, 'performance', v_sync, 'provider_unavailable') is distinct from true then
    raise exception 'Exact transient Performance failure was not acknowledged';
  end if;
  reset role;
  if (select count(*) from cosign_private.youtube_campaign_media_snapshots where connection_id = v_connection) <> 2
    or not exists (select from cosign_private.youtube_campaign_media_sync_state where connection_id = v_connection
      and failure_code = 'provider_error' and last_success_at = v_success_at)
    or not exists (select from cosign_private.youtube_performance_snapshots where connection_id = v_connection) then
    raise exception 'Transient YouTube failure removed previously verified cached data';
  end if;

  -- Run separate single-category failures against the same known good caches.
  for v_case in select * from (values ('performance', 'permission_revoked', false),
    ('performance', 'token_expired', true), ('campaign', 'permission_revoked', true)
  ) failures(kind, code, all_scopes) loop
    begin
      update cosign_private.youtube_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
        where connection_id = v_connection;
      set local role service_role;
      v_result := public.begin_youtube_sync_lease(v_owner, v_connection, v_case.kind,
        case when v_case.kind = 'campaign' then v_deal else null end);
      v_sync := (v_result->>'sync_id')::uuid;
      if public.fail_youtube_sync(v_owner, v_connection, v_case.kind, v_sync, v_case.code) is distinct from true then
        raise exception 'Exact %, % was not acknowledged', v_case.kind, v_case.code;
      end if;
      reset role;
      if exists (select from cosign_private.youtube_performance_snapshots where connection_id = v_connection)
        or (select state::text from public.creator_social_connections where id = v_connection)
          is distinct from (case when v_case.all_scopes then 'permission_limited' else 'connected' end)
        or (select count(*) from cosign_private.youtube_campaign_media_snapshots where connection_id = v_connection)
          <> (case when v_case.all_scopes then 0 else 2 end) then
        raise exception '%, % affected unrelated coverage or left revoked cached data', v_case.kind, v_case.code;
      end if;
      if v_case.all_scopes then
        perform set_config('request.jwt.claim.role', 'authenticated', true);
        set local role authenticated;
        if not exists (select from public.list_my_creator_youtube_campaign_post_candidates(v_deal)
          where provider_content_id = 'QwErTy12345' and linked_at is not null and not is_in_latest_sync and not has_video_list_scope)
          or exists (select from public.list_my_creator_youtube_campaign_post_candidates(v_deal)
            where provider_content_id = 'AsDfGh67890') then
          raise exception 'Revoked candidates did not preserve only the saved link';
        end if;
      end if;
      raise exception 'Restore verified caches for the next scoped case' using errcode = 'P0141';
    exception when sqlstate 'P0141' then null;
    end;
  end loop;

  -- Google may return narrower scopes with a refreshed read-only grant.
  begin
    update cosign_private.youtube_campaign_media_sync_state set last_attempt_at = now() - interval '4 minutes'
      where connection_id = v_connection;
    set local role service_role;
    v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'campaign', v_deal);
    v_sync := (v_result->>'sync_id')::uuid;
    if public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_sync, v_refresh_token,
      v_scope_nonce, now() + interval '2 hours', array[v_data_scope]) is distinct from true then
      raise exception 'An exact renewal could not narrow existing Google scopes';
    end if;
    if public.refresh_youtube_sync_credentials(v_owner, v_connection, 'campaign', v_sync, v_refresh_token,
      v_nonce, now() + interval '3 hours', v_scopes) is distinct from false then
      raise exception 'A renewal could restore Analytics scope without an OAuth grant';
    end if;
    if public.finish_youtube_campaign_media_sync(v_owner, v_connection, v_sync, v_channel, v_media_rows, 'ready')
      is distinct from 2 then
      raise exception 'A narrowed Data-only token could not finish its active campaign lease';
    end if;
    v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
    if v_result->>'status' is distinct from 'permission_required' or v_result ?| array['sync_id','encrypted_tokens'] then
      raise exception 'Performance obtained a lease after Google removed the Analytics scope';
    end if;
    reset role;
    if (select granted_scopes from cosign_private.youtube_connection_credentials where connection_id = v_connection)
        is distinct from array[v_data_scope]
      or exists (select from cosign_private.youtube_performance_snapshots where connection_id = v_connection)
      or (select count(*) from cosign_private.youtube_campaign_media_snapshots where connection_id = v_connection) <> 2 then
      raise exception 'A scope-narrowed token retained Analytics data or lost its public-upload cache';
    end if;
    raise exception 'Restore dual-scope fixture' using errcode = 'P0142';
  exception when sqlstate 'P0142' then null;
  end;

  set local role service_role;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
  v_old_sync := (v_result->>'sync_id')::uuid;
  if v_old_sync is null or public.finish_youtube_disconnect(v_owner, v_connection) is distinct from true then
    raise exception 'Could not disconnect the exact connection while its lease was active';
  end if;
  perform public.create_youtube_oauth_attempt(repeat('b', 64), v_owner, repeat('V', 43),
    'https://project.supabase.co/functions/v1/youtube-connection/callback');
  perform public.claim_youtube_oauth_attempt(repeat('b', 64));
  v_result := public.store_youtube_oauth_connection(repeat('b', 64), v_channel, 'Reconnected channel',
    v_reconnected_token, v_reconnected_nonce, now() + interval '1 hour', v_scopes);
  if v_result->>'id' is distinct from v_connection::text then
    raise exception 'Reconnect fixture did not reuse the same connection and exact channel';
  end if;
  v_result := public.begin_youtube_sync_lease(v_owner, v_connection, 'performance', null);
  v_sync := (v_result->>'sync_id')::uuid;
  if v_sync is null or v_sync = v_old_sync or v_result->>'encrypted_tokens' is distinct from v_reconnected_token
    or public.refresh_youtube_sync_credentials(v_owner, v_connection, 'performance', v_old_sync,
      v_seed_token, v_nonce, now() + interval '2 hours', v_scopes) is distinct from false
    or public.fail_youtube_sync(v_owner, v_connection, 'performance', v_old_sync, 'token_expired') is distinct from false then
    raise exception 'A disconnected generation could alter the reconnected exact channel';
  end if;
  perform pg_temp.expect_youtube_sync_denied(format(
    'select public.finish_youtube_performance_sync(%L,%L,%L,%L,%L,%L,%L,true)',
    v_owner, v_connection, v_old_sync, v_channel, v_period_start, v_period_end, v_metric_rows));
  if public.finish_youtube_performance_sync(v_owner, v_connection, v_sync,
      v_channel, v_period_start, v_period_end, v_metric_rows, true) is distinct from 1 then
    raise exception 'Newly authorized lease could not finish exact analytics';
  end if;
  reset role;
  if (select count(*) from cosign_private.daily_quest_youtube_metric_refresh_evidence where connection_id = v_connection) <> 1
    or (select count(*) from cosign_private.creator_youtube_campaign_post_links where deal_id = v_deal) <> 1
    or (select count(*) from public.in_app_notifications where deal_id = v_deal) <> v_notice_count
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_count
    or (select encrypted_tokens from cosign_private.youtube_connection_credentials where connection_id = v_connection)
      is distinct from v_reconnected_token then
    raise exception 'Exact leased sync duplicated evidence or delivery, changed a saved link, or overwrote the reconnect';
  end if;
end;
$$;

rollback;
select 'youtube_sync_lease_guards PASS' as result;

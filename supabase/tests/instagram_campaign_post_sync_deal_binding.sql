-- Disposable-only regression for deal-bound Instagram read-only refresh.
begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('75000000-0000-4000-8000-000000000001',
    'instagram-sync-binding@example.test', now(), now(), now()),
  ('75000000-0000-4000-8000-000000000002',
    'instagram-sync-binding-brand@example.test', now(), now(), now()),
  ('75000000-0000-4000-8000-000000000003',
    'instagram-sync-binding-outsider@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('75100000-0000-4000-8000-000000000001', 'creator', 'instagram_sync_binding_creator',
    'Instagram Sync Binding Creator', '75000000-0000-4000-8000-000000000001'),
  ('75100000-0000-4000-8000-000000000002', 'brand', 'instagram_sync_binding_brand',
    'Instagram Sync Binding Brand', '75000000-0000-4000-8000-000000000002'),
  ('75100000-0000-4000-8000-000000000003', 'creator', 'instagram_sync_binding_outsider',
    'Instagram Sync Binding Outsider', '75000000-0000-4000-8000-000000000003');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('75000000-0000-4000-8000-000000000001',
  '75100000-0000-4000-8000-000000000001', 'complete'),
  ('75000000-0000-4000-8000-000000000003',
   '75100000-0000-4000-8000-000000000003', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('75200000-0000-4000-8000-000000000001',
  '75100000-0000-4000-8000-000000000002', '75000000-0000-4000-8000-000000000002');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  created_by_user_id, create_request_id
) values (
  '75300000-0000-4000-8000-000000000001',
  '75200000-0000-4000-8000-000000000001',
  'ugc', 'invite_only', 'draft', 'closed', '75000000-0000-4000-8000-000000000002',
  '75400000-0000-4000-8000-000000000001'
);
insert into public.campaign_versions (campaign_id, version, kind, title)
values ('75300000-0000-4000-8000-000000000001', 1, 'ugc', 'Instagram sync binding QA');
insert into public.campaign_ugc_details (
  campaign_id, version, posting_model, required_platform, creator_account_setup
) values (
  '75300000-0000-4000-8000-000000000001', 1,
  'Creator posts to an existing account', 'instagram', 'existing_account'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
) values (
  '75500000-0000-4000-8000-000000000001',
  '75300000-0000-4000-8000-000000000001', 1,
  '75000000-0000-4000-8000-000000000001',
  '75100000-0000-4000-8000-000000000001', 'accepted'
);
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
) values (
  '75600000-0000-4000-8000-000000000001',
  '75500000-0000-4000-8000-000000000001',
  '75300000-0000-4000-8000-000000000001', 1,
  '75200000-0000-4000-8000-000000000001',
  '75000000-0000-4000-8000-000000000001',
  '75100000-0000-4000-8000-000000000001', 'in_progress', 1,
  '75000000-0000-4000-8000-000000000002'
);
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  '75600000-0000-4000-8000-000000000001', 1, 'signed',
  '{"flat_pay_minor":10000,"currency_code":"USD"}', 'instagram-sync-binding-v1',
  '75000000-0000-4000-8000-000000000002', now(), now()
);

insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('75700000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
    'instagram', '123456789001', 'selected_creator_account', 'connected', now()),
  ('75700000-0000-4000-8000-000000000002', '75000000-0000-4000-8000-000000000001',
    'instagram', '123456789002', 'unselected_creator_account', 'connected', now());
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '75500000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
  '75700000-0000-4000-8000-000000000001', 1
);
insert into cosign_private.instagram_connection_credentials (
  connection_id, creator_user_id, app_scoped_user_id, encrypted_tokens, nonce,
  access_expires_at, granted_scopes, client_business_id, config_id
) values
  ('75700000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
    '987654321001', 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB', 'abcdefghijklmnop',
    now() + interval '30 days', array['instagram_basic']::text[], '123456789003', '123456789004'),
  ('75700000-0000-4000-8000-000000000002', '75000000-0000-4000-8000-000000000001',
    '987654321002', 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC', 'bcdefghijklmnopq',
    now() + interval '30 days', array['instagram_basic']::text[], '123456789003', '123456789004');

select set_config('request.jwt.claim.role', 'service_role', false);
do $$
declare
  v_unselected jsonb;
  v_selected jsonb;
begin
  if not has_function_privilege(
      'service_role', 'public.begin_instagram_media_sync_for_deal(uuid,uuid,uuid)', 'execute')
      or has_function_privilege(
        'authenticated', 'public.begin_instagram_media_sync_for_deal(uuid,uuid,uuid)', 'execute') then
    raise exception 'deal-bound Instagram sync RPC grants are not service-role-only';
  end if;

  v_unselected := public.begin_instagram_media_sync_for_deal(
    '75000000-0000-4000-8000-000000000001',
    '75700000-0000-4000-8000-000000000002',
    '75600000-0000-4000-8000-000000000001'
  );
  if v_unselected ->> 'status' <> 'connection_unavailable'
      or exists (select 1 from cosign_private.instagram_campaign_media_sync_state
        where connection_id = '75700000-0000-4000-8000-000000000002') then
    raise exception 'Campaign refresh accepted or mutated an unselected Instagram account: %', v_unselected;
  end if;

  v_selected := public.begin_instagram_media_sync_for_deal(
    '75000000-0000-4000-8000-000000000001',
    '75700000-0000-4000-8000-000000000001',
    '75600000-0000-4000-8000-000000000001'
  );
  if v_selected ->> 'status' <> 'ready'
      or v_selected ->> 'provider_account_id' <> '123456789001'
      or v_selected ->> 'granted_scopes' <> '["instagram_basic"]' then
    raise exception 'Campaign refresh rejected or mis-scoped the selected Instagram account: %', v_selected;
  end if;
end;
$$;

\if :{?creator_post_candidate_projection_checks}
insert into cosign_private.instagram_campaign_media_sync_state (
  connection_id, creator_user_id, last_attempt_at, last_success_at, state
) values (
  '75700000-0000-4000-8000-000000000001',
  '75000000-0000-4000-8000-000000000001',
  now() - interval '1 hour', now() - interval '1 hour', 'ready'
) on conflict (connection_id) do update set
  last_attempt_at = excluded.last_attempt_at,
  last_success_at = excluded.last_success_at,
  state = 'ready', failure_code = null, lease_id = null;
insert into cosign_private.instagram_campaign_media_snapshots (
  connection_id, creator_user_id, content_id, content_url, media_type,
  content_created_at, retrieved_at
) values
  ('75700000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
    '123456789101', 'https://www.instagram.com/p/InstagramPost01/', 'VIDEO',
    now() - interval '2 days', now() - interval '1 hour'),
  ('75700000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
    '123456789102', 'https://www.instagram.com/p/InstagramPost02/', 'IMAGE',
    now() - interval '1 day', now() - interval '1 hour');
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '75000000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_candidate record;
  v_link record;
  v_retry record;
  v_actor uuid;
  v_count integer;
  v_non_null_count integer;
begin
  select * into v_link from public.link_my_creator_instagram_campaign_post(
    '75600000-0000-4000-8000-000000000001',
    '75700000-0000-4000-8000-000000000001',
    '123456789101', '75800000-0000-4000-8000-000000000001'
  );
  select * into v_retry from public.link_my_creator_instagram_campaign_post(
    '75600000-0000-4000-8000-000000000001',
    '75700000-0000-4000-8000-000000000001',
    '123456789101', '75800000-0000-4000-8000-000000000001'
  );
  if v_link.provider_content_url <> 'https://www.instagram.com/p/InstagramPost01/'
      or v_link.provider_content_id <> '123456789101'
      or v_retry.provider_content_id <> v_link.provider_content_id
      or v_retry.linked_at <> v_link.linked_at then
    raise exception 'Instagram exact link or retry did not return the saved verified media';
  end if;

  select pg_catalog.count(*)::integer into v_count
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  );
  select pg_catalog.count(*)::integer into v_non_null_count
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id is not null;
  select * into v_candidate
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id = '123456789101';
  if v_count <> 2 or v_non_null_count <> 2
      or v_candidate.connection_id <> '75700000-0000-4000-8000-000000000001'
      or v_candidate.connection_state <> 'connected'
      or not v_candidate.has_video_list_scope
      or v_candidate.sync_state <> 'ready'
      or v_candidate.last_success_at is null
      or not v_candidate.is_in_latest_sync
      or v_candidate.provider <> 'instagram'
      or v_candidate.linked_at is null then
    raise exception 'active selected Instagram feed projection was incomplete: %', v_candidate;
  end if;

  foreach v_actor in array array[
      '75000000-0000-4000-8000-000000000002'::uuid,
      '75000000-0000-4000-8000-000000000003'::uuid
    ] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_actor::text, true);
    if exists (select 1 from public.list_my_creator_instagram_campaign_post_candidates(
        '75600000-0000-4000-8000-000000000001'
      )) then
      raise exception 'Brand or unrelated Creator read Instagram candidate rows';
    end if;
  end loop;
  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '75000000-0000-4000-8000-000000000001', true
  );
end;
$$;
reset role;

-- A valid Creator deal without an account selection preserves the historical
-- empty-array response rather than exposing another connection's feed.
delete from public.application_account_selections
where application_id = '75500000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
begin
  if exists (select 1 from public.list_my_creator_instagram_campaign_post_candidates(
      '75600000-0000-4000-8000-000000000001'
    )) then
    raise exception 'Instagram candidate RPC changed empty-array behavior without a selected connection';
  end if;
end;
$$;
reset role;
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '75500000-0000-4000-8000-000000000001', '75000000-0000-4000-8000-000000000001',
  '75700000-0000-4000-8000-000000000001', 1
);

-- Revocation purges provider snapshots; only the exact saved match remains.
update public.creator_social_connections connection
  set state = 'revoked'
  where connection.id = '75700000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare
  v_saved record;
  v_total integer;
  v_saved_count integer;
  v_placeholder_count integer;
begin
  select pg_catalog.count(*)::integer into v_total
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  );
  select pg_catalog.count(*)::integer into v_saved_count
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id is not null;
  select pg_catalog.count(*)::integer into v_placeholder_count
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id is null;
  select * into v_saved
  from public.list_my_creator_instagram_campaign_post_candidates(
    '75600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id = '123456789101';
  if v_total <> 2 or v_saved_count <> 1 or v_placeholder_count <> 1
      or v_saved.provider_content_url <> 'https://www.instagram.com/p/InstagramPost01/'
      or v_saved.linked_at is null or v_saved.connection_state <> 'revoked'
      or v_saved.has_video_list_scope
      or v_saved.sync_state <> 'never_synced'
      or v_saved.last_success_at is not null
      or v_saved.is_in_latest_sync then
    raise exception 'revoked Instagram account did not retain only its exact saved match: %', v_saved;
  end if;
end;
$$;
reset role;
\endif

rollback;
select 'instagram_campaign_post_sync_deal_binding PASS' as result;

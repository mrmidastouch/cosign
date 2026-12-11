-- Disposable-only Creator/Brand regression for verified YouTube post matching.
-- Exercises account and deal fencing, provider-snapshot linking, in-app-only
-- review notices, export redaction, and disconnect cleanup. Everything rolls back.
begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('82000000-0000-4000-8000-000000000001', 'youtube-track-creator@example.test', now(), now(), now()),
  ('82000000-0000-4000-8000-000000000002', 'youtube-track-brand@example.test', now(), now(), now()),
  ('82000000-0000-4000-8000-000000000003', 'youtube-track-outsider@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('82100000-0000-4000-8000-000000000001', 'creator', 'youtube_track_creator', 'YouTube Track Creator',
    '82000000-0000-4000-8000-000000000001'),
  ('82100000-0000-4000-8000-000000000002', 'brand', 'youtube_track_brand', 'YouTube Track Brand',
    '82000000-0000-4000-8000-000000000002'),
  ('82100000-0000-4000-8000-000000000003', 'brand', 'youtube_track_outsider', 'YouTube Track Outsider',
    '82000000-0000-4000-8000-000000000003');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('82000000-0000-4000-8000-000000000001',
  '82100000-0000-4000-8000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values
  ('82200000-0000-4000-8000-000000000001', '82100000-0000-4000-8000-000000000002',
    '82000000-0000-4000-8000-000000000002'),
  ('82200000-0000-4000-8000-000000000002', '82100000-0000-4000-8000-000000000003',
    '82000000-0000-4000-8000-000000000003');
insert into public.brand_memberships (workspace_id, user_id, role)
values
  ('82200000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000002', 'owner'),
  ('82200000-0000-4000-8000-000000000002', '82000000-0000-4000-8000-000000000003', 'owner');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  created_by_user_id, create_request_id
) values (
  '82300000-0000-4000-8000-000000000001', '82200000-0000-4000-8000-000000000001',
  'ugc', 'invite_only', 'draft', 'closed', '82000000-0000-4000-8000-000000000002',
  '82400000-0000-4000-8000-000000000001'
);
insert into public.campaign_versions (campaign_id, version, kind, title, due_at)
values ('82300000-0000-4000-8000-000000000001', 1, 'ugc', 'YouTube post tracking QA', now() + interval '5 days');
insert into public.campaign_ugc_details (
  campaign_id, version, posting_model, required_platform, creator_account_setup
) values (
  '82300000-0000-4000-8000-000000000001', 1,
  'Creator posts to an existing account', 'youtube', 'existing_account'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
) values (
  '82500000-0000-4000-8000-000000000001', '82300000-0000-4000-8000-000000000001', 1,
  '82000000-0000-4000-8000-000000000001', '82100000-0000-4000-8000-000000000001', 'accepted'
);
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
) values (
  '82600000-0000-4000-8000-000000000001', '82500000-0000-4000-8000-000000000001',
  '82300000-0000-4000-8000-000000000001', 1, '82200000-0000-4000-8000-000000000001',
  '82000000-0000-4000-8000-000000000001', '82100000-0000-4000-8000-000000000001',
  'in_progress', 1, '82000000-0000-4000-8000-000000000002'
);
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  '82600000-0000-4000-8000-000000000001', 1, 'signed',
  '{"flat_pay_minor":12500,"currency_code":"USD"}', 'youtube-tracking-fixture-v1',
  '82000000-0000-4000-8000-000000000002', now(), now()
);

insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values (
  '82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  'youtube', 'UCyoutubeQAChannel12345', '@youtube_track_creator', 'connected', now()
), (
  '82700000-0000-4000-8000-000000000002', '82000000-0000-4000-8000-000000000001',
  'youtube', 'UCyoutubeOtherChannel1234', '@youtube_unselected_channel', 'connected', now()
);
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '82500000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  '82700000-0000-4000-8000-000000000001', 1
);
insert into cosign_private.youtube_connection_credentials (
  connection_id, creator_user_id, channel_id, encrypted_tokens, nonce,
  access_expires_at, granted_scopes
) values (
  '82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  'UCyoutubeQAChannel12345', 'synthetic-encrypted-token-material', '0123456789abcdef',
  now() + interval '1 hour', array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ]::text[]
);
insert into cosign_private.youtube_connection_credentials (
  connection_id, creator_user_id, channel_id, encrypted_tokens, nonce,
  access_expires_at, granted_scopes
) values (
  '82700000-0000-4000-8000-000000000002', '82000000-0000-4000-8000-000000000001',
  'UCyoutubeOtherChannel1234', 'synthetic-encrypted-token-material-unselected', '0123456789abcdef',
  now() + interval '1 hour', array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ]::text[]
);
insert into cosign_private.youtube_campaign_media_sync_state (
  connection_id, creator_user_id, state, last_attempt_at, last_success_at
) values (
  '82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  'ready', now(), now()
);
insert into cosign_private.youtube_campaign_media_snapshots (
  connection_id, creator_user_id, video_id, video_url, title, published_at
) values
  ('82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
    'QwErTy12345', 'https://www.youtube.com/watch?v=QwErTy12345',
    'Verified campaign video', now() - interval '2 days'),
  ('82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
    'AsDfGh67890', 'https://www.youtube.com/watch?v=AsDfGh67890',
    'Unlinked verified video', now() - interval '1 day');

select pg_catalog.set_config('request.jwt.claim.sub',
  '82000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_candidate record;
  v_link record;
  v_retry record;
  v_deadline record;
  v_wrong_actor uuid;
  v_candidate_count integer;
  v_linked_count integer;
begin
  select * into v_candidate from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id = 'QwErTy12345';
  if v_candidate.provider_content_id <> 'QwErTy12345'
      or v_candidate.provider_content_url <> 'https://www.youtube.com/watch?v=QwErTy12345'
      or v_candidate.provider_content_title <> 'Verified campaign video'
      or not v_candidate.has_video_list_scope
      or v_candidate.connection_state <> 'connected'
      or v_candidate.sync_state <> 'ready'
      or v_candidate.last_success_at is null
      or not v_candidate.is_in_latest_sync then
    raise exception 'Creator candidate was missing or not bound to the verified provider feed: %', v_candidate;
  end if;

  foreach v_wrong_actor in array array[
      '82000000-0000-4000-8000-000000000002'::uuid,
      '82000000-0000-4000-8000-000000000003'::uuid
    ] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_wrong_actor::text, true);
    begin
      perform * from public.list_my_creator_youtube_campaign_post_candidates(
        '82600000-0000-4000-8000-000000000001'
      );
      raise exception 'Brand or unrelated actor read YouTube post candidates';
    exception when insufficient_privilege then
      if sqlerrm <> 'campaign_post_tracking_unavailable' then raise; end if;
    end;
  end loop;
  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '82000000-0000-4000-8000-000000000001', true
  );

  select * into v_link from public.link_my_creator_youtube_campaign_post(
    '82600000-0000-4000-8000-000000000001',
    '82700000-0000-4000-8000-000000000001', 'QwErTy12345',
    '82800000-0000-4000-8000-000000000001'
  );
  select * into v_retry from public.link_my_creator_youtube_campaign_post(
    '82600000-0000-4000-8000-000000000001',
    '82700000-0000-4000-8000-000000000001', 'QwErTy12345',
    '82800000-0000-4000-8000-000000000001'
  );
  if v_link.provider_content_url <> 'https://www.youtube.com/watch?v=QwErTy12345'
      or v_link.provider <> 'youtube'
      or v_retry.provider_content_id <> v_link.provider_content_id then
    raise exception 'Creator post link or exact retry did not remain idempotent';
  end if;

  select pg_catalog.count(*)::integer into v_candidate_count
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  );
  select pg_catalog.count(*)::integer into v_linked_count
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  ) candidate where candidate.linked_at is not null;
  if v_candidate_count <> 2 or v_linked_count <> 1
      or not exists (select 1 from public.list_my_creator_youtube_campaign_post_candidates(
        '82600000-0000-4000-8000-000000000001'
      ) candidate where candidate.provider_content_id = 'AsDfGh67890'
        and candidate.linked_at is null and candidate.is_in_latest_sync) then
    raise exception 'active YouTube feed did not separate its saved match from the unlinked candidate';
  end if;

  select * into v_deadline from public.list_my_creator_campaign_deadlines(null, null, 30)
    where deal_id = '82600000-0000-4000-8000-000000000001';
  if not v_deadline.post_tracking_eligible or v_deadline.linked_post_count <> 1
      or v_deadline.post_tracking_platform <> 'youtube' then
    raise exception 'Creator calendar omitted YouTube tracking state: %', v_deadline;
  end if;

  begin
    perform * from public.link_my_creator_youtube_campaign_post(
      '82600000-0000-4000-8000-000000000001',
      '82700000-0000-4000-8000-000000000001', 'ZxCvBn67890',
      '82800000-0000-4000-8000-000000000002'
    );
    raise exception 'Creator linked a video that was not in the verified provider feed';
  exception when raise_exception then
    if sqlerrm <> 'campaign_post_not_in_verified_provider_feed' then raise; end if;
  end;

end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.creator_youtube_campaign_post_links
      where deal_id = '82600000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'Exact retry created a duplicate YouTube campaign post link';
  end if;
  if (select count(*) from public.in_app_notifications
      where event_type = 'campaign_post_linked'
        and source_message_id = '82800000-0000-4000-8000-000000000001'
        and recipient_user_id = '82000000-0000-4000-8000-000000000002'
        and push_state = 'not_configured' and email_state = 'not_configured') <> 1 then
    raise exception 'Creator match did not create exactly one in-app-only Brand notice';
  end if;
end;
$$;

\if :{?web_notice_checks}
select id as post_notice_id from public.in_app_notifications
  where event_type = 'campaign_post_linked' and source_message_id = '82800000-0000-4000-8000-000000000001'
    and recipient_user_id = '82000000-0000-4000-8000-000000000002' \gset
select set_config('cosign.test.web_post_notice', :'post_notice_id', true);
savepoint brand_post_exact_targets_fixture;
-- A video ID is case-sensitive, so both posts must remain separate destinations.
insert into cosign_private.youtube_campaign_media_snapshots (
  connection_id, creator_user_id, video_id, video_url, title, published_at
) values (
  '82700000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  'qWeRtY12345', 'https://www.youtube.com/watch?v=qWeRtY12345',
  'Second verified campaign video', now() - interval '1 day'
);
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000001',true);
set local role authenticated;
select provider_content_id from public.link_my_creator_youtube_campaign_post(
  '82600000-0000-4000-8000-000000000001', '82700000-0000-4000-8000-000000000001',
  'qWeRtY12345', '82800000-0000-4000-8000-000000000003'
);
reset role;
select id as second_post_notice_id from public.in_app_notifications
  where event_type = 'campaign_post_linked' and source_message_id = '82800000-0000-4000-8000-000000000003'
    and recipient_user_id = '82000000-0000-4000-8000-000000000002' \gset
select set_config('cosign.test.web_second_post_notice', :'second_post_notice_id', true);
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000002',true);
set local role authenticated;
do $$
declare
  v_notice uuid := current_setting('cosign.test.web_post_notice')::uuid;
  v_second_notice uuid := current_setting('cosign.test.web_second_post_notice')::uuid;
  v_deal uuid := '82600000-0000-4000-8000-000000000001';
  v_workspace uuid := (select brand_workspace_id from public.deals where id = v_deal);
  v_scoped_reader regprocedure := to_regprocedure('public.get_my_scoped_brand_campaign_post_notice_target(uuid,uuid,uuid)');
  v_notice_id uuid;
  v_video_id text;
  v_target record;
  v_link record;
begin
  if has_function_privilege('anon','public.get_my_brand_campaign_post_notice_target(uuid,uuid)','execute') then
    raise exception 'anonymous callers can invoke the Brand post notice lookup';
  end if;
  if v_scoped_reader is not null then
    if v_workspace is null or has_function_privilege('anon', v_scoped_reader, 'execute') then
      raise exception 'the workspace fixture or scoped reader privilege is invalid';
    end if;
    if exists (
      select 1 from public.get_my_scoped_brand_campaign_post_notice_target(v_notice, v_deal, gen_random_uuid())
    ) or exists (
      select 1 from public.get_my_scoped_brand_campaign_post_notice_target(v_notice, v_deal, null)
    ) then
      raise exception 'a wrong or missing workspace received the exact Brand post';
    end if;
  end if;
  if (select count(*) from public.list_brand_deal_creator_youtube_post_links(v_deal)
      where tracking_eligible and provider_content_id is not null) <> 2 then
    raise exception 'the Brand linked-post projection did not expose both posts';
  end if;
  for v_notice_id, v_video_id in
    values (v_notice,'QwErTy12345'), (v_second_notice,'qWeRtY12345')
  loop
    select * into strict v_target from public.get_my_brand_campaign_post_notice_target(v_notice_id,v_deal);
    if v_target.platform is distinct from 'youtube' or v_target.provider_content_id is distinct from v_video_id then
      raise exception 'Brand notice did not resolve its exact case-sensitive provider content';
    end if;
    if v_scoped_reader is not null then
      if not exists (
        select 1
        from public.get_my_scoped_brand_campaign_post_notice_target(v_notice_id, v_deal, v_workspace) scoped
        where scoped.platform = v_target.platform and scoped.provider_content_id = v_target.provider_content_id
      ) then
        raise exception 'the scoped Brand notice did not resolve the exact provider and case-sensitive post';
      end if;
    end if;
    select * into strict v_link from public.list_brand_deal_creator_youtube_post_links(v_deal) link
      where link.provider = v_target.platform and link.provider_content_id = v_target.provider_content_id;
    if v_link.deal_id is distinct from v_deal or v_link.tracking_eligible is distinct from true
      or v_link.provider_content_url is distinct from ('https://www.youtube.com/watch?v=' || v_video_id) then
      raise exception 'the matched Brand projection did not represent the notified video';
    end if;
  end loop;
  if exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_notice,
    '82600000-0000-4000-8000-000000000002')) then
    raise exception 'Brand post notice allowed a substituted deal';
  end if;
  perform set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000001',true);
  if exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_notice,v_deal))
    or exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_second_notice,v_deal)) then
    raise exception 'the deal Creator could open the Brand recipient notice';
  end if;
  perform set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000003',true);
  if exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_notice,v_deal))
    or exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_second_notice,v_deal)) then
    raise exception 'unrelated Brand read the notified post';
  end if;
  if v_scoped_reader is not null then
    if exists (
      select 1 from public.get_my_scoped_brand_campaign_post_notice_target(v_notice, v_deal, v_workspace)
    ) then
      raise exception 'a known workspace exposed the original recipient’s notice to an unrelated Brand';
    end if;
  end if;
end;
$$;
reset role;

-- Model an unavailable projection row while preserving the historical link request.
delete from cosign_private.creator_youtube_campaign_post_links
  where deal_id = '82600000-0000-4000-8000-000000000001' and video_id = 'QwErTy12345';
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000002',true);
set local role authenticated;
do $$
declare
  v_deal constant uuid := '82600000-0000-4000-8000-000000000001';
  v_notice uuid := current_setting('cosign.test.web_post_notice')::uuid;
  v_second_notice uuid := current_setting('cosign.test.web_second_post_notice')::uuid;
begin
  if not exists (select 1 from public.get_my_brand_campaign_post_notice_target(v_notice,v_deal)
      where platform = 'youtube' and provider_content_id = 'QwErTy12345')
    or exists (
      select 1 from public.get_my_brand_campaign_post_notice_target(v_notice,v_deal) target
      join public.list_brand_deal_creator_youtube_post_links(v_deal) link
        on link.provider = target.platform and link.provider_content_id = target.provider_content_id
    )
    or not exists (
      select 1 from public.get_my_brand_campaign_post_notice_target(v_second_notice,v_deal) target
      join public.list_brand_deal_creator_youtube_post_links(v_deal) link
        on link.provider = target.platform and link.provider_content_id = target.provider_content_id
      where link.provider_content_id = 'qWeRtY12345'
    ) then
    raise exception 'a historical notice redirected to the remaining row or broke its exact destination';
  end if;
end;
$$;
reset role;
rollback to savepoint brand_post_exact_targets_fixture;
release savepoint brand_post_exact_targets_fixture;
select 'web_brand_campaign_post_notice_destination PASS' as result;
select 'brand_post_notice_workspace_scope PASS' as result
where to_regprocedure('public.get_my_scoped_brand_campaign_post_notice_target(uuid,uuid,uuid)') is not null;

savepoint brand_post_scope_fixture;
insert into public.brand_memberships (workspace_id, user_id, role)
  values ('82200000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000003', 'member');
insert into public.brand_workspace_member_access (workspace_id, user_id, can_approve_deliverables, updated_by_user_id)
  values ('82200000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000003',
    true, '82000000-0000-4000-8000-000000000002');
insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values ('82200000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000003',
    '82300000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000002');
insert into public.in_app_notifications (recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id, target_path, created_at)
  select '82000000-0000-4000-8000-000000000003', recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id, target_path, created_at
  from public.in_app_notifications where id = current_setting('cosign.test.web_post_notice')::uuid
  returning id as assigned_notice_id \gset
select set_config('cosign.test.assigned_post_notice', :'assigned_notice_id', true);
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000003',true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.get_my_brand_campaign_post_notice_target(
     current_setting('cosign.test.assigned_post_notice')::uuid, '82600000-0000-4000-8000-000000000001')) then
    raise exception 'authorized assigned reviewer could not open the notified post';
  end if;
end;
$$;
reset role;
update public.brand_workspace_member_access set can_approve_deliverables = false
where workspace_id = '82200000-0000-4000-8000-000000000001' and user_id = '82000000-0000-4000-8000-000000000003';
set local role authenticated;
do $$
declare v_notice uuid := current_setting('cosign.test.assigned_post_notice')::uuid;
begin
  if exists (select 1 from public.get_my_brand_campaign_post_notice_target(
     v_notice, '82600000-0000-4000-8000-000000000001'))
    or exists (select 1 from public.list_my_in_app_notifications_for_role('brand') notice
      where notice.notification_id = v_notice)
    or public.count_my_unread_in_app_notifications_for_role('brand') <> 0 then
    raise exception 'revoked reviewer retained the post notice or unread count';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(v_notice);
    raise exception 'revoked reviewer marked the hidden notice as read';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
rollback to savepoint brand_post_scope_fixture;
release savepoint brand_post_scope_fixture;
select 'web_brand_post_notice_revocation PASS' as result;
\endif

select pg_catalog.set_config('request.jwt.claim.sub',
  '82000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare v_link record;
begin
  select * into v_link from public.list_brand_deal_creator_youtube_post_links(
    '82600000-0000-4000-8000-000000000001'
  );
  if v_link.provider_content_id <> 'QwErTy12345' or v_link.provider <> 'youtube'
      or not v_link.tracking_eligible then
    raise exception 'Authorized Brand review could not read the exact linked YouTube post';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  '82000000-0000-4000-8000-000000000003', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_deal_creator_youtube_post_links(
      '82600000-0000-4000-8000-000000000001'
    );
    raise exception 'Unrelated Brand read the Creator YouTube post';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_post_tracking_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  '82000000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare v_export jsonb;
begin
  v_export := public.export_my_account_data('82900000-0000-4000-8000-000000000001');
  if v_export ->> 'export_version' <> '2026-11-13.v1'
      or pg_catalog.jsonb_array_length(v_export #> '{data,creator_campaign_linked_youtube_posts}') <> 1
      or v_export #>> '{data,creator_campaign_linked_youtube_posts,0,video_url}'
        <> 'https://www.youtube.com/watch?v=QwErTy12345'
      or v_export::text like '%UCyoutubeQAChannel12345%'
      or v_export::text like '%synthetic-encrypted-token-material%'
      or v_export::text like '%access_token%' then
    raise exception 'YouTube post data was omitted or provider identity/secrets leaked in export';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_sync jsonb;
  v_selected_sync jsonb;
begin
  if not has_function_privilege(
      'service_role',
      'public.begin_youtube_campaign_media_sync_for_deal(uuid,uuid,uuid)',
      'execute')
      or has_function_privilege(
        'authenticated',
        'public.begin_youtube_campaign_media_sync_for_deal(uuid,uuid,uuid)',
        'execute') then
    raise exception 'YouTube deal-bound sync RPC grants are not service-role-only';
  end if;

  v_sync := public.begin_youtube_campaign_media_sync_for_deal(
    '82000000-0000-4000-8000-000000000001',
    '82700000-0000-4000-8000-000000000002',
    '82600000-0000-4000-8000-000000000001'
  );
  if v_sync ->> 'status' <> 'connection_unavailable' then
    raise exception 'Campaign refresh accepted or mutated an unselected YouTube channel: %', v_sync;
  end if;
end;
$$;
reset role;

-- Assert private-state non-mutation as the fixture owner. The service role is
-- intentionally not granted direct reads from this private table.
do $$
begin
  if exists (select 1 from cosign_private.youtube_campaign_media_sync_state
      where connection_id = '82700000-0000-4000-8000-000000000002') then
    raise exception 'Campaign refresh mutated an unselected YouTube channel';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_selected_sync jsonb;
begin

  v_selected_sync := public.begin_youtube_campaign_media_sync_for_deal(
    '82000000-0000-4000-8000-000000000001',
    '82700000-0000-4000-8000-000000000001',
    '82600000-0000-4000-8000-000000000001'
  );
  if v_selected_sync ->> 'status' not in ('ready', 'rate_limited')
      or (v_selected_sync ->> 'status' = 'ready'
        and v_selected_sync ->> 'channel_id' is distinct from 'UCyoutubeQAChannel12345') then
    raise exception 'Campaign refresh rejected the selected YouTube channel: %', v_selected_sync;
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
begin
  if not public.finish_youtube_disconnect(
      '82000000-0000-4000-8000-000000000001',
      '82700000-0000-4000-8000-000000000001') then
    raise exception 'YouTube disconnect did not complete';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_expires_at timestamptz;
  v_attempt jsonb;
begin
  v_expires_at := public.create_youtube_campaign_post_oauth_attempt(
    pg_catalog.repeat('a', 64),
    '82000000-0000-4000-8000-000000000001', pg_catalog.repeat('V', 43),
    'https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/youtube-connection/callback',
    '82600000-0000-4000-8000-000000000001'
  );
  if v_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'Campaign YouTube OAuth attempt did not receive a future expiry';
  end if;
  v_attempt := public.claim_youtube_oauth_attempt(pg_catalog.repeat('a', 64));
  if v_attempt ->> 'expected_channel_id' <> 'UCyoutubeQAChannel12345' then
    raise exception 'Campaign YouTube OAuth attempt was not pinned to the selected channel: %', v_attempt;
  end if;
  begin
    perform public.store_youtube_oauth_connection(
      pg_catalog.repeat('a', 64), 'UCwrongChannel', 'Wrong channel',
      'synthetic-encrypted-token', '0123456789abcdef',
      pg_catalog.clock_timestamp() + interval '1 hour', array[
        'https://www.googleapis.com/auth/youtube.readonly',
        'https://www.googleapis.com/auth/yt-analytics.readonly'
      ]::text[]
    );
    raise exception 'Campaign OAuth stored a channel that was not selected for the deal';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_campaign_channel_mismatch' then raise; end if;
  end;
  begin
    perform public.create_youtube_campaign_post_oauth_attempt(
      pg_catalog.repeat('b', 64),
      '82000000-0000-4000-8000-000000000003', pg_catalog.repeat('W', 43),
      'https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/youtube-connection/callback',
      '82600000-0000-4000-8000-000000000001'
    );
    raise exception 'An unrelated user created OAuth for another Creator deal';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_campaign_channel_required' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if exists (select 1 from cosign_private.youtube_campaign_media_snapshots
      where connection_id = '82700000-0000-4000-8000-000000000001')
      or exists (select 1 from cosign_private.youtube_campaign_media_sync_state
        where connection_id = '82700000-0000-4000-8000-000000000001')
      or exists (select 1 from cosign_private.youtube_connection_credentials
        where connection_id = '82700000-0000-4000-8000-000000000001')
      or exists (select 1 from public.creator_social_connections
        where id = '82700000-0000-4000-8000-000000000001' and state <> 'disconnected')
      or not exists (select 1 from cosign_private.creator_youtube_campaign_post_links
        where deal_id = '82600000-0000-4000-8000-000000000001'
          and video_id = 'QwErTy12345') then
    raise exception 'YouTube disconnect failed to clear private cache/credentials or removed historical link';
  end if;
end;
$$;

-- Once the selected channel is disconnected, the unlinked provider feed is
-- hidden while its exact saved campaign match remains available as history.
select pg_catalog.set_config('request.jwt.claim.sub',
  '82000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_saved record;
  v_total integer;
  v_saved_count integer;
  v_placeholder_count integer;
begin
  select pg_catalog.count(*)::integer into v_total
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  );
  select pg_catalog.count(*)::integer into v_saved_count
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id is not null;
  select pg_catalog.count(*)::integer into v_placeholder_count
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  ) candidate where candidate.provider_content_id is null;
  select * into v_saved
  from public.list_my_creator_youtube_campaign_post_candidates(
    '82600000-0000-4000-8000-000000000001'
  ) candidate
  where candidate.provider_content_id = 'QwErTy12345';
  if v_total <> 2 or v_saved_count <> 1 or v_placeholder_count <> 1
      or v_saved.provider_content_url <> 'https://www.youtube.com/watch?v=QwErTy12345'
      or v_saved.linked_at is null or v_saved.connection_state <> 'disconnected'
      or v_saved.has_video_list_scope
      or v_saved.sync_state <> 'never_synced'
      or v_saved.last_success_at is not null
      or v_saved.is_in_latest_sync then
    raise exception 'disconnected YouTube feed did not retain only the exact saved match: %', v_saved;
  end if;
end;
$$;
reset role;

\if :{?check_exact_post_link_receipt}
\ir creator_campaign_post_link_receipt.sql
\endif
rollback;
select 'youtube_campaign_post_tracking PASS' as result;

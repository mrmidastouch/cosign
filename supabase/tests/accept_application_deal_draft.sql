-- Run after the application Pass test in an empty disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.accept_campaign_application(uuid,public.cosign_application_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.accept_campaign_application(uuid,public.cosign_application_state,uuid)',
        'execute')
      or has_table_privilege('authenticated', 'public.deals', 'insert')
      or has_table_privilege('authenticated', 'public.contract_versions', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.deal_accept_notification_outbox', 'select')
      or (select count(*) from pg_catalog.pg_tables
        where schemaname = 'public' and tablename in ('deals', 'contract_versions')
          and rowsecurity) <> 2
      or (select count(*) from public.deals) <> 0 then
    raise exception 'deal grants, RLS, or initial state are wrong';
  end if;
end;
$$;

-- A second valid application to the same Shop campaign exercises capacity.
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000007');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000007', 'creator',
  'creator_seven', 'Creator Seven',
  '00000000-0000-0000-0000-000000000007', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000007',
  '10000000-0000-0000-0000-000000000007'
);
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id,
  display_handle, state, ownership_verified_at
) values (
  '30000000-0000-0000-0000-000000000007',
  '00000000-0000-0000-0000-000000000007',
  'tiktok_shop', 'shop-seven', '@shop_seven', 'healthy', now()
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
) values (
  '96000000-0000-0000-0000-000000000007',
  current_setting('cosign.test.shop_id')::uuid, 1,
  '00000000-0000-0000-0000-000000000007',
  '10000000-0000-0000-0000-000000000007',
  'submitted', 'Third eligible Shop applicant'
);
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '96000000-0000-0000-0000-000000000007',
  '00000000-0000-0000-0000-000000000007',
  '30000000-0000-0000-0000-000000000007', 1
);
update public.campaigns set capacity = 1
  where id = current_setting('cosign.test.shop_id')::uuid;

-- Intake is paused; reviewing an already submitted application still works.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := current_setting('cosign.test.shop_application_id')::uuid;
  v_request uuid := '99000000-0000-0000-0000-000000000001';
  v_deal uuid;
begin
  if (select application_intake from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid) <> 'paused' then
    raise exception 'fixture must have paused intake';
  end if;
  v_deal := public.accept_campaign_application(
    v_application, 'submitted', v_request);
  if v_deal is null then raise exception 'Accept returned no deal'; end if;
  if public.accept_campaign_application(
      v_application, 'submitted', v_request) <> v_deal
      or (select state from public.campaign_applications
        where id = v_application) <> 'accepted'
      or (select count(*) from public.deals
        where application_id = v_application) <> 1
      or (select commercial_terms->>'campaign_version'
        from public.contract_versions where deal_id = v_deal) <> '1'
      or (select commercial_terms->>'kind'
        from public.contract_versions where deal_id = v_deal) <> 'tiktok_shop'
      or (select jsonb_array_length(commercial_terms->'selected_accounts')
        from public.contract_versions where deal_id = v_deal) <> 1
      or (select legal_template_version from public.contract_versions
        where deal_id = v_deal) is not null
      or (select sent_at from public.contract_versions
        where deal_id = v_deal) is not null then
    raise exception 'Accept did not create one pinned unsent contract draft';
  end if;
  begin
    perform public.accept_campaign_application(
      v_application, 'under_review', v_request);
    raise exception 'changed expected state reused Accept request key';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted', v_request);
    raise exception 'Accept request key reused for another application';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000002');
    raise exception 'second Creator accepted over configured cap';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_acceptance_capacity_reached' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '99000000-0000-0000-0000-000000000003');
    raise exception 'passed application accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;
end;
$$;
reset role;

-- Capacity is brand-controlled. Increasing it permits a second acceptance
-- without editing the first deal's pinned contract version.
update public.campaigns set capacity = 2
  where id = current_setting('cosign.test.shop_id')::uuid;
set role authenticated;
do $$
begin
  if public.accept_campaign_application(
    '96000000-0000-0000-0000-000000000007', 'submitted',
    '99000000-0000-0000-0000-000000000004'
  ) is null then
    raise exception 'capacity increase did not permit acceptance';
  end if;
end;
$$;
reset role;

-- Closing a listing is distinct from pausing intake for existing reviews.
update public.campaigns set state = 'filled_or_closed',
  application_intake = 'closed'
  where id = current_setting('cosign.test.ugc_id')::uuid;
set role authenticated;
do $$
declare v_ugc_application uuid;
begin
  select id into v_ugc_application from public.campaign_applications
    where campaign_id = current_setting('cosign.test.ugc_id')::uuid
      and state = 'submitted';
  if v_ugc_application is null then
    raise exception 'missing UGC application fixture';
  end if;
  begin
    perform public.accept_campaign_application(
      v_ugc_application, 'submitted',
      '99000000-0000-0000-0000-000000000009');
    raise exception 'closed listing accepted a new deal';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_not_available_for_acceptance' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.deals
      where campaign_id = current_setting('cosign.test.shop_id')::uuid) <> 2
      or (select count(*) from public.contract_versions) <> 2
      or (select count(*) from public.audit_events
        where action = 'campaign_application_accepted') <> 2
      or (select count(*) from cosign_private.deal_accept_notification_outbox) <> 2
      or (select count(*) from cosign_private.application_decision_requests
        where operation = 'accept') <> 2 then
    raise exception 'Accept history or outbox was duplicated';
  end if;
end;
$$;

-- Accepted work enters Creator Deals, but the unsent Brand draft stays private.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.deals) <> 1
      or (select stage from public.deals limit 1) <> 'contract_pending'
      or exists (select 1 from public.contract_versions)
      or exists (select 1 from public.campaign_applications) then
    raise exception 'Creator accepted-work or private draft visibility is wrong';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'unrelated Creator saw accepted work';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'revoked Brand member saw deal or draft';
  end if;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000005');
    raise exception 'revoked member accepted application';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'outsider saw deal or draft';
  end if;
end;
$$;
reset role;

set role anon;
do $$
begin
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000006');
    raise exception 'anonymous accepted application';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'accept_application_deal_draft PASS' as result;

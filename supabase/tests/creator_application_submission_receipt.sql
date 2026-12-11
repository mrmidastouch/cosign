-- Rollback-only recovery coverage for an exact saved Creator application submission.
begin;

do $$
declare
  v_function oid := 'public.get_my_creator_application_submission_receipt(uuid,integer,uuid[],text,uuid)'::regprocedure;
begin
  if has_function_privilege('anon', v_function, 'execute')
      or has_function_privilege('service_role', v_function, 'execute')
      or not has_function_privilege('authenticated', v_function, 'execute') then
    raise exception 'application submission receipt grants are incorrect';
  end if;
  if not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = v_function and p.provolatile = 's' and p.prosecdef
      and 'search_path=""' = any(coalesce(p.proconfig, array[]::text[]))
  ) then
    raise exception 'application receipt is not stable, SECURITY DEFINER, and search-path closed';
  end if;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('7b700000-0000-0000-0000-000000000001', 'receipt-creator@example.test', now()),
  ('7b700000-0000-0000-0000-000000000002', 'receipt-other-actor@example.test', now());
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '7b700000-0000-0000-0000-000000000101', 'creator',
  'receipt_creator_submission', 'Receipt Creator',
  '7b700000-0000-0000-0000-000000000001', now()
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values (
  '7b700000-0000-0000-0000-000000000001',
  '7b700000-0000-0000-0000-000000000101', 'complete'
);
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('7b700000-0000-0000-0000-000000000201',
    '7b700000-0000-0000-0000-000000000001', 'instagram',
    'qa-receipt-account-one', '@receipt_one', 'healthy', now()),
  ('7b700000-0000-0000-0000-000000000202',
    '7b700000-0000-0000-0000-000000000001', 'facebook',
    'qa-receipt-account-two', '@receipt_two', 'connected', now());

select pg_catalog.set_config(
  'cosign.test.application_receipt_campaign',
  (select id::text from public.campaigns
    where create_request_id = 'a0000000-0000-0000-0000-000000000003'), true);
select pg_catalog.set_config(
  'cosign.test.application_receipt_other_campaign',
  (select id::text from public.campaigns
    where create_request_id = 'a0000000-0000-0000-0000-000000000001'), true);

-- The earlier campaign fixture closes Meta intake by date; reset only that
-- disposable gate before submitting in this rollback transaction.
update public.campaigns set applications_close_at = null
where id = current_setting('cosign.test.application_receipt_campaign')::uuid;

do $$
begin
  if not exists (
    select 1 from public.campaigns campaign
    join public.campaign_meta_ads_details detail
      on detail.campaign_id = campaign.id
      and detail.version = campaign.published_version
    where campaign.id = current_setting('cosign.test.application_receipt_campaign')::uuid
      and campaign.kind = 'meta_ads' and campaign.state = 'published'
      and campaign.application_intake = 'open'
      and campaign.published_version = 1
  ) then
    raise exception 'published Meta receipt campaign fixture is unavailable';
  end if;
end;
$$;

-- Submit through the ordinary RPC and discard the return to simulate a lost reply.
select pg_catalog.set_config(
  'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare v_application_id uuid;
begin
  v_application_id := public.submit_campaign_application(
    current_setting('cosign.test.application_receipt_campaign')::uuid,
    1,
    array[
      '7b700000-0000-0000-0000-000000000201'::uuid,
      '7b700000-0000-0000-0000-000000000202'::uuid
    ],
    '  Exact receipt pitch  ',
    '7b700000-0000-0000-0000-000000000301'
  );
  if v_application_id is null then
    raise exception 'normal synthetic submit did not create an application';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config(
  'cosign.test.application_receipt_application',
  (select application_id::text
    from cosign_private.application_submit_requests
    where actor_user_id = '7b700000-0000-0000-0000-000000000001'
      and request_id = '7b700000-0000-0000-0000-000000000301'), true);
select pg_catalog.set_config(
  'cosign.test.application_receipt_counts_before',
  pg_catalog.jsonb_build_array(
    (select pg_catalog.count(*) from public.campaign_applications),
    (select pg_catalog.count(*) from cosign_private.application_submit_requests),
    (select pg_catalog.count(*) from public.audit_events),
    (select pg_catalog.count(*) from cosign_private.application_notification_outbox),
    (select pg_catalog.count(*) from public.in_app_notifications)
  )::text, true);

-- Exact canonical input recovers the initial state. All mismatches return no row.
select pg_catalog.set_config(
  'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_application_id uuid;
  v_application_state text;
  v_failed boolean := false;
  v_expected uuid := current_setting('cosign.test.application_receipt_application')::uuid;
  v_campaign uuid := current_setting('cosign.test.application_receipt_campaign')::uuid;
  v_other_campaign uuid := current_setting('cosign.test.application_receipt_other_campaign')::uuid;
begin
  select receipt.application_id, receipt.application_state
    into v_application_id, v_application_state
    from public.get_my_creator_application_submission_receipt(
      v_campaign, 1,
      array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ],
      'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301'
    ) receipt;
  if not found or v_application_id <> v_expected
      or v_application_state <> 'submitted' then
    raise exception 'exact lost-response receipt did not return the saved submitted application';
  end if;

  if exists (select 1 from public.get_my_creator_application_submission_receipt(
        v_other_campaign, 1, array[
          '7b700000-0000-0000-0000-000000000201'::uuid,
          '7b700000-0000-0000-0000-000000000202'::uuid
        ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301'))
    or exists (select 1 from public.get_my_creator_application_submission_receipt(
        v_campaign, 2, array[
          '7b700000-0000-0000-0000-000000000201'::uuid,
          '7b700000-0000-0000-0000-000000000202'::uuid
        ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301'))
    or exists (select 1 from public.get_my_creator_application_submission_receipt(
        v_campaign, 1, array[
          '7b700000-0000-0000-0000-000000000202'::uuid,
          '7b700000-0000-0000-0000-000000000201'::uuid
        ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301'))
    or exists (select 1 from public.get_my_creator_application_submission_receipt(
        v_campaign, 1, array[
          '7b700000-0000-0000-0000-000000000201'::uuid,
          '7b700000-0000-0000-0000-000000000202'::uuid
        ], 'Different pitch', '7b700000-0000-0000-0000-000000000301'))
    or exists (select 1 from public.get_my_creator_application_submission_receipt(
        v_campaign, 1, array[
          '7b700000-0000-0000-0000-000000000201'::uuid,
          '7b700000-0000-0000-0000-000000000202'::uuid
        ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000399')) then
    raise exception 'mismatched campaign/version/account order/pitch/request returned a receipt';
  end if;

  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000002', true);
  if exists (select 1 from public.get_my_creator_application_submission_receipt(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301')) then
    raise exception 'different actor discovered the Creator submission';
  end if;

  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000001', true);
  if public.submit_campaign_application(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], '  Exact receipt pitch  ',
      '7b700000-0000-0000-0000-000000000301') <> v_expected then
    raise exception 'legacy exact submit replay did not return its original application';
  end if;

  begin
    perform public.submit_campaign_application(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], 'Changed request pitch', '7b700000-0000-0000-0000-000000000301');
    raise exception 'submit request ID accepted changed canonical input';
  exception when unique_violation then
    if sqlerrm <> 'application_request_conflict' then raise; end if;
  end;

  begin
    perform public.get_my_creator_application_submission_receipt(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000201'::uuid
      ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301');
    raise exception 'invalid duplicate selection was accepted';
  exception when invalid_parameter_value then
    v_failed := sqlerrm = 'invalid_application_request';
  end;
  if not v_failed then raise exception 'receipt did not reuse submit input validation'; end if;
end;
$$;
reset role;
do $$
begin
  if current_setting('cosign.test.application_receipt_counts_before')::jsonb
      <> pg_catalog.jsonb_build_array(
        (select pg_catalog.count(*) from public.campaign_applications),
        (select pg_catalog.count(*) from cosign_private.application_submit_requests),
        (select pg_catalog.count(*) from public.audit_events),
        (select pg_catalog.count(*) from cosign_private.application_notification_outbox),
        (select pg_catalog.count(*) from public.in_app_notifications)
      ) then
    raise exception 'submission receipt reads wrote application, request, audit, or notification rows';
  end if;
end;
$$;

-- Withdraw through the regular endpoint, then advance the campaign's published
-- pointer. The historical receipt must still return the saved withdrawal state.
select pg_catalog.set_config(
  'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
begin
  if public.withdraw_campaign_application(
      current_setting('cosign.test.application_receipt_application')::uuid,
      1, 'submitted', '7b700000-0000-0000-0000-000000000302')
      <> 'withdrawn_by_creator' then
    raise exception 'normal synthetic application withdrawal failed';
  end if;
end;
$$;
reset role;

insert into public.campaign_versions (
  campaign_id, version, kind, title, requirements
)
select current_setting('cosign.test.application_receipt_campaign')::uuid,
  2, 'meta_ads', 'Receipt campaign revision', 'Synthetic paid creative goal'
where not exists (
  select 1 from public.campaign_versions version
  where version.campaign_id = current_setting('cosign.test.application_receipt_campaign')::uuid
    and version.version = 2
);
update public.campaign_versions set requirements = 'Synthetic paid creative goal'
where campaign_id = current_setting('cosign.test.application_receipt_campaign')::uuid
  and version = 2;
insert into public.campaign_meta_ads_details (campaign_id, version)
select current_setting('cosign.test.application_receipt_campaign')::uuid, 2
where not exists (
  select 1 from public.campaign_meta_ads_details detail
  where detail.campaign_id = current_setting('cosign.test.application_receipt_campaign')::uuid
    and detail.version = 2
);
update public.campaigns set latest_version = greatest(latest_version, 2),
    published_version = 2, published_at = now()
where id = current_setting('cosign.test.application_receipt_campaign')::uuid;

select pg_catalog.set_config(
  'cosign.test.application_receipt_counts_before',
  pg_catalog.jsonb_build_array(
    (select pg_catalog.count(*) from public.campaign_applications),
    (select pg_catalog.count(*) from cosign_private.application_submit_requests),
    (select pg_catalog.count(*) from public.audit_events),
    (select pg_catalog.count(*) from cosign_private.application_notification_outbox),
    (select pg_catalog.count(*) from public.in_app_notifications)
  )::text, true);
select pg_catalog.set_config(
  'request.jwt.claim.sub', '7b700000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_application_id uuid;
  v_application_state text;
  v_expected uuid := current_setting('cosign.test.application_receipt_application')::uuid;
  v_campaign uuid := current_setting('cosign.test.application_receipt_campaign')::uuid;
begin
  select receipt.application_id, receipt.application_state
    into v_application_id, v_application_state
    from public.get_my_creator_application_submission_receipt(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301'
    ) receipt;
  if not found or v_application_id <> v_expected
      or v_application_state <> 'withdrawn_by_creator' then
    raise exception 'exact receipt did not recover state after withdrawal/version change';
  end if;

  if public.submit_campaign_application(
      v_campaign, 1, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], '  Exact receipt pitch  ',
      '7b700000-0000-0000-0000-000000000301') <> v_expected then
    raise exception 'legacy submit replay stopped working after withdrawal/version change';
  end if;

  if exists (select 1 from public.get_my_creator_application_submission_receipt(
      v_campaign, 2, array[
        '7b700000-0000-0000-0000-000000000201'::uuid,
        '7b700000-0000-0000-0000-000000000202'::uuid
      ], 'Exact receipt pitch', '7b700000-0000-0000-0000-000000000301')) then
    raise exception 'current campaign version was confused with the saved application version';
  end if;
end;
$$;
reset role;
do $$
begin
  if current_setting('cosign.test.application_receipt_counts_before')::jsonb
      <> pg_catalog.jsonb_build_array(
        (select pg_catalog.count(*) from public.campaign_applications),
        (select pg_catalog.count(*) from cosign_private.application_submit_requests),
        (select pg_catalog.count(*) from public.audit_events),
        (select pg_catalog.count(*) from cosign_private.application_notification_outbox),
        (select pg_catalog.count(*) from public.in_app_notifications)
      ) then
    raise exception 'historical receipt/replay reads wrote application, request, audit, or notification rows';
  end if;
end;
$$;

rollback;
select 'creator_application_submission_receipt PASS' as result;

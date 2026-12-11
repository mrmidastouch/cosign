-- Run after creator application status and notification-delivery migrations
-- in the disposable campaign migration database.
do $$
begin
  if has_function_privilege('anon',
      'public.withdraw_campaign_application(uuid,integer,public.cosign_application_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.withdraw_campaign_application(uuid,integer,public.cosign_application_state,uuid)',
        'execute')
      or has_table_privilege('authenticated',
        'public.campaign_applications', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.application_decision_requests', 'select') then
    raise exception 'application withdrawal grants are wrong';
  end if;
end;
$$;

-- A Creator may withdraw only their own submitted or under-review application.
select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare
  v_application uuid := 'ba200000-0000-4000-8000-000000000001';
  v_request uuid := 'ba300000-0000-4000-8000-000000000011';
  v_result public.cosign_application_state;
  v_retry public.cosign_application_state;
begin
  begin
    perform public.withdraw_campaign_application(
      'ba200000-0000-4000-8000-000000000008', 1, 'submitted',
      'ba300000-0000-4000-8000-000000000012');
    raise exception 'another Creator application was accepted' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;

  begin
    perform public.withdraw_campaign_application(
      v_application, 1, 'accepted', 'ba300000-0000-4000-8000-000000000013');
    raise exception 'terminal application state was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_application_withdrawal' then raise; end if;
  end;

  v_result := public.withdraw_campaign_application(
    v_application, 1, 'under_review', v_request);
  v_retry := public.withdraw_campaign_application(
    v_application, 1, 'under_review', v_request);
  if v_result <> 'withdrawn_by_creator' or v_retry <> v_result then
    raise exception 'withdrawal or exact retry returned the wrong state';
  end if;

  begin
    perform public.withdraw_campaign_application(
      v_application, 1, 'submitted', v_request);
    raise exception 'request key was reused with different input' using errcode = 'PT000';
  exception when unique_violation then
    if sqlerrm <> 'application_withdrawal_request_conflict' then raise; end if;
  end;

  begin
    perform public.withdraw_campaign_application(
      v_application, 1, 'under_review',
      'ba300000-0000-4000-8000-000000000014');
    raise exception 'withdrawal accepted from a terminal state' using errcode = 'PT000';
  exception when raise_exception then
    if sqlerrm <> 'application_withdrawal_state_conflict' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare
  v_application uuid := 'ba200000-0000-4000-8000-000000000001';
  v_workspace uuid;
  v_campaign uuid;
  v_request uuid := 'ba300000-0000-4000-8000-000000000011';
begin
  select application.campaign_id, campaign.brand_workspace_id
    into v_campaign, v_workspace
    from public.campaign_applications as application
    join public.campaigns as campaign on campaign.id = application.campaign_id
    where application.id = v_application;

  if v_campaign is null or v_workspace is null then
    raise exception 'withdrawal fixture application or campaign is missing';
  end if;

  if (select state from public.campaign_applications where id = v_application)
      <> 'withdrawn_by_creator'
      or (select count(*) from public.audit_events
        where action = 'campaign_application_withdrawn'
          and subject_id = v_application and request_id = v_request) <> 1
      or (select count(*) from public.in_app_notifications
        where recipient_role = 'brand'
          and event_type = 'application_withdrawn'
          and source_kind = 'application_withdrawal'
          and source_message_id = v_application
          and campaign_id = v_campaign and deal_id is null
          and brand_workspace_id = v_workspace) < 1 then
    raise exception 'withdrawal state, audit record, or Brand notification was not recorded';
  end if;

  if exists (select 1 from public.in_app_notifications
      where event_type = 'application_withdrawn'
        and source_message_id = v_application
        and target_path not like (
          '%/applicants/' || v_application::text || '?workspace=%'
        )) then
    raise exception 'withdrawal notification target is not the exact applicant record';
  end if;
end;
$$;

-- Active Brand members can read and open the exact updated applicant record.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_notifications record;
  v_campaign uuid;
begin
  select campaign_id into v_campaign
    from public.campaign_applications
    where id = 'ba200000-0000-4000-8000-000000000001';

  select * into v_notifications
    from public.list_my_in_app_notifications_for_role('brand', null, null, 50)
    where event_type = 'application_withdrawn'
      and source_message_id = 'ba200000-0000-4000-8000-000000000001';
  if v_notifications.notification_id is null
      or v_notifications.campaign_id <> v_campaign
      or v_notifications.deal_id is not null
      or v_notifications.target_path not like '%/applicants/ba200000-0000-4000-8000-000000000001?workspace=%' then
    raise exception 'Brand notification was not visible through the owner feed';
  end if;
end;
$$;
reset role;

select 'creator_campaign_application_withdrawal PASS' as result;

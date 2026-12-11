-- Run after creator_campaign_application_withdrawal.sql and its fixture.
-- The existing second application remains submitted and is used to verify
-- that a Brand Pass generates a private, Creator-owned in-app notification.

do $$
declare
  v_campaign uuid;
  v_workspace uuid;
begin
  select application.campaign_id, campaign.brand_workspace_id
    into v_campaign, v_workspace
    from public.campaign_applications application
    join public.campaigns campaign on campaign.id = application.campaign_id
    where application.id = 'ba200000-0000-4000-8000-000000000008'
      and application.state = 'submitted';
  if v_campaign is null or v_workspace is null then
    raise exception 'Pass notification fixture application is missing';
  end if;

  if has_function_privilege('anon',
      'cosign_private.record_application_passed_notification()', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.record_application_passed_notification()', 'execute')
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'select,insert,update,delete') then
    raise exception 'Pass notification is exposed to direct client access';
  end if;
end;
$$;

-- The active Brand member makes the decision; an exact retry remains
-- idempotent and does not create another decision or notification.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := 'ba200000-0000-4000-8000-000000000008';
  v_request uuid := 'ba300000-0000-4000-8000-000000000021';
  v_result public.cosign_application_state;
  v_retry public.cosign_application_state;
begin
  v_result := public.pass_campaign_application(
    v_application, 'submitted', v_request);
  v_retry := public.pass_campaign_application(
    v_application, 'submitted', v_request);
  if v_result <> 'passed' or v_retry <> 'passed' then
    raise exception 'Pass or exact Pass retry returned the wrong state';
  end if;

  begin
    perform public.pass_campaign_application(
      v_application, 'under_review', v_request);
    raise exception 'Changed expected state reused a Pass request key'
      using errcode = 'PT000';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;

-- Notification metadata points only to the exact brief; no application pitch
-- or private review context is copied into the notification row.
do $$
declare
  v_application uuid := 'ba200000-0000-4000-8000-000000000008';
  v_request uuid := 'ba300000-0000-4000-8000-000000000021';
  v_campaign uuid;
  v_workspace uuid;
  v_version integer;
begin
  select application.campaign_id, campaign.brand_workspace_id,
    application.campaign_version
    into v_campaign, v_workspace, v_version
    from public.campaign_applications application
    join public.campaigns campaign on campaign.id = application.campaign_id
    where application.id = v_application;

  if (select state from public.campaign_applications where id = v_application)
       <> 'passed'
      or (select count(*) from cosign_private.application_decision_requests
        where application_id = v_application and operation = 'pass'
          and actor_user_id = '00000000-0000-0000-0000-000000000006'
          and request_id = v_request) <> 1
      or (select count(*) from public.audit_events
        where action = 'campaign_application_passed'
          and subject_id = v_application and request_id = v_request) <> 1
      or (select count(*) from public.in_app_notifications
        where recipient_user_id = 'ba000000-0000-4000-8000-000000000008'
          and recipient_role = 'creator'
          and event_type = 'application_passed'
          and source_kind = 'application_passed'
          and source_message_id = v_application
          and campaign_id = v_campaign and deal_id is null
          and brand_workspace_id = v_workspace
          and target_path = '/board/campaigns/' || v_campaign::text
            || '?version=' || v_version::text) <> 1 then
    raise exception 'Pass decision or exact Creator notification was not recorded once';
  end if;
end;
$$;

-- The notification is actionable only from its Creator owner’s role-scoped
-- feed. The Brand decision maker and another Creator do not see this event.
select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000008', false);
set role authenticated;
do $$
declare
  v_notice record;
begin
  select * into v_notice
    from public.list_my_in_app_notifications_for_role('creator', null, null, 50)
    where event_type = 'application_passed'
      and source_message_id = 'ba200000-0000-4000-8000-000000000008';
  if v_notice.notification_id is null
      or v_notice.target_path not like '/board/campaigns/%?version=1'
      or v_notice.deal_id is not null
      or not exists (select 1
        from public.list_my_in_app_notifications_for_role('creator', null, null, 50)
        where event_type = 'application_passed'
          and source_message_id = 'ba200000-0000-4000-8000-000000000008'
          and read_at is null)
      or public.mark_my_in_app_notification_read(v_notice.notification_id) is null then
    raise exception 'Creator pass notification was not actionable from the owner feed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
begin
  if exists (
      select 1 from public.list_my_in_app_notifications_for_role(
        'creator', null, null, 50)
      where event_type = 'application_passed'
        and source_message_id = 'ba200000-0000-4000-8000-000000000008'
  ) then
    raise exception 'A different Creator received another Creator’s Pass notification';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if exists (
      select 1 from public.list_my_in_app_notifications_for_role(
        'brand', null, null, 50)
      where event_type = 'application_passed'
        and source_message_id = 'ba200000-0000-4000-8000-000000000008'
  ) then
    raise exception 'Brand received a Creator-only Pass notification';
  end if;
end;
$$;
reset role;

select 'creator_application_passed_notification PASS' as result;

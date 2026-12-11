-- Run after the complete campaign migration chain in a disposable database.
-- The fixture uses the existing published Shop brief and a new Creator profile.
select set_config('cosign.test.shop_id', campaign.id::text, false)
  from public.campaigns campaign
  where campaign.create_request_id =
    'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.workspace_id', campaign.brand_workspace_id::text, false)
  from public.campaigns campaign
  where campaign.create_request_id =
    'a0000000-0000-0000-0000-000000000001';

insert into auth.users (id) values
  ('ba000000-0000-4000-8000-000000000001'),
  ('ba000000-0000-4000-8000-000000000008');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'ba100000-0000-4000-8000-000000000001', 'creator',
  'review_notification_creator', 'Review Notification Creator',
  'ba000000-0000-4000-8000-000000000001', now()
), (
  'ba100000-0000-4000-8000-000000000008', 'creator',
  'review_conflict_creator', 'Review Conflict Creator',
  'ba000000-0000-4000-8000-000000000008', now()
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
(
  'ba000000-0000-4000-8000-000000000001',
  'ba100000-0000-4000-8000-000000000001', 'complete'
), (
  'ba000000-0000-4000-8000-000000000008',
  'ba100000-0000-4000-8000-000000000008', 'complete'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id,
  state, pitch
) values (
  'ba200000-0000-4000-8000-000000000001',
  current_setting('cosign.test.shop_id')::uuid, 1,
  'ba000000-0000-4000-8000-000000000001',
  'ba100000-0000-4000-8000-000000000001',
  'submitted', 'Private pitch text must not appear in the notification'
), (
  'ba200000-0000-4000-8000-000000000008',
  current_setting('cosign.test.shop_id')::uuid, 1,
  'ba000000-0000-4000-8000-000000000008',
  'ba100000-0000-4000-8000-000000000008', 'submitted', null
);

do $$
begin
  if has_function_privilege('anon',
      'public.mark_campaign_application_under_review(uuid,uuid,integer,public.cosign_application_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.mark_campaign_application_under_review(uuid,uuid,integer,public.cosign_application_state,uuid)',
        'execute')
      or has_table_privilege('authenticated',
        'public.campaign_applications', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.application_decision_requests', 'select')
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'select')
      or has_function_privilege('authenticated',
        'cosign_private.record_application_under_review_notification(uuid,timestamptz)',
        'execute') then
    raise exception 'application review grants are wrong';
  end if;
end;
$$;

-- An active Brand member can transition one exact submitted brief version.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := 'ba200000-0000-4000-8000-000000000001';
  v_workspace uuid := current_setting('cosign.test.workspace_id')::uuid;
  v_request uuid := 'ba300000-0000-4000-8000-000000000001';
  v_first_result public.cosign_application_state;
  v_retry_result public.cosign_application_state;
  v_application_state public.cosign_application_state;
begin
  -- Keep the mutation and retry calls in explicit order. Embedding volatile
  -- RPC calls beside a scalar subquery lets PostgreSQL evaluate the state
  -- snapshot before the transition, producing a flaky assertion.
  v_first_result := public.mark_campaign_application_under_review(
    v_application, v_workspace, 1, 'submitted', v_request);
  v_retry_result := public.mark_campaign_application_under_review(
    v_application, v_workspace, 1, 'submitted', v_request);
  select state into v_application_state from public.campaign_applications
    where id = v_application;
  if v_first_result <> 'under_review'
      or v_retry_result <> 'under_review'
      or v_application_state <> 'under_review' then
    raise exception 'Mark under review, exact retry, or resulting state failed';
  end if;

  begin
    perform public.mark_campaign_application_under_review(
      v_application, v_workspace, 2, 'submitted',
      'ba300000-0000-4000-8000-000000000002');
    raise exception 'stale brief version was accepted' using errcode = 'PT000';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_version_conflict' then raise; end if;
  end;

  begin
    perform public.mark_campaign_application_under_review(
      v_application, 'be100000-0000-4000-8000-000000000001', 1,
      'submitted', 'ba300000-0000-4000-8000-000000000003');
    raise exception 'wrong workspace was accepted' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;

  begin
    perform public.mark_campaign_application_under_review(
      v_application, v_workspace, 1, 'submitted',
      'ba300000-0000-4000-8000-000000000004');
    raise exception 'stale submitted state was accepted' using errcode = 'PT000';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;

  begin
    perform public.mark_campaign_application_under_review(
      'ba200000-0000-4000-8000-000000000008', v_workspace, 1,
      'submitted', v_request);
    raise exception 'request key was reused for another application' using errcode = 'PT000';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;

  begin
    perform public.pass_campaign_application(v_application, 'submitted',
      'ba300000-0000-4000-8000-000000000005');
    raise exception 'Pass used a stale state after review' using errcode = 'PT000';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;

  begin
    perform public.accept_campaign_application(v_application, 'submitted',
      'ba300000-0000-4000-8000-000000000006');
    raise exception 'Accept used a stale state after review' using errcode = 'PT000';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;
end;
$$;
reset role;

-- The decision ledger, audit trail, and notification table are deliberately
-- private to clients. Assert their contents as the migration-test owner after
-- the authenticated RPC call, rather than granting test-only read access.
do $$
begin
  if (select count(*) from cosign_private.application_decision_requests
      where application_id = 'ba200000-0000-4000-8000-000000000001'
        and operation = 'mark_under_review') <> 1
      or (select count(*) from public.audit_events
        where action = 'campaign_application_marked_under_review'
          and subject_id = 'ba200000-0000-4000-8000-000000000001'
          and request_id = 'ba300000-0000-4000-8000-000000000001') <> 1
      or (select count(*) from public.in_app_notifications
        where source_kind = 'application_review'
          and source_message_id = 'ba200000-0000-4000-8000-000000000001'
          and recipient_user_id = 'ba000000-0000-4000-8000-000000000001'
          and recipient_role = 'creator'
          and event_type = 'application_under_review'
          and campaign_id = current_setting('cosign.test.shop_id')::uuid
          and deal_id is null
          and brand_workspace_id = current_setting('cosign.test.workspace_id')::uuid
          and target_path = '/board/campaigns/'
            || current_setting('cosign.test.shop_id') || '?version=1'
          and push_state = 'not_configured'
          and email_state = 'not_configured') <> 1 then
    raise exception 'Decision ledger, audit event, or notification was not recorded exactly once';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
begin
  begin
    perform public.mark_campaign_application_under_review(
      'ba200000-0000-4000-8000-000000000001',
      current_setting('cosign.test.workspace_id')::uuid, 1, 'submitted',
      'ba300000-0000-4000-8000-000000000007');
    raise exception 'Creator was allowed to make a Brand decision' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- A Creator receives only the generic in-app event and the exact brief route.
select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_notice record;
begin
  select * into v_notice from public.list_my_in_app_notifications_for_role('creator')
    where event_type = 'application_under_review'
      and source_message_id = 'ba200000-0000-4000-8000-000000000001';
  if v_notice.notification_id is null
      or v_notice.campaign_id <> current_setting('cosign.test.shop_id')::uuid
      or v_notice.deal_id is not null
      or v_notice.target_path <> '/board/campaigns/'
        || current_setting('cosign.test.shop_id') || '?version=1'
      or (select count(*) from public.list_my_in_app_notifications_for_role('brand')
        where event_type = 'application_under_review') <> 0 then
    raise exception 'Creator notice target or role scoping is wrong';
  end if;
  if public.count_my_unread_in_app_notifications_for_role('creator') < 1
      or public.mark_my_in_app_notification_read(v_notice.notification_id) is null then
    raise exception 'application review notification is not actionable';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'application_under_review') <> 0
      or (select count(*) from public.list_my_in_app_notifications_for_role('brand')
        where event_type = 'application_under_review') <> 0 then
    raise exception 'Brand member read a Creator-only review event';
  end if;
end;
$$;
reset role;

-- Neither a different Creator nor a Brand recipient can read a forged row.
begin;
update public.in_app_notifications
  set recipient_user_id = '00000000-0000-0000-0000-000000000001'
  where source_kind = 'application_review'
    and source_message_id = 'ba200000-0000-4000-8000-000000000001';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'application_under_review') <> 0 then
    raise exception 'another Creator read this applicant notification';
  end if;
end;
$$;
rollback;

begin;
update public.in_app_notifications
  set target_path = '/board/campaigns/'
    || current_setting('cosign.test.shop_id') || '?version=2'
  where source_kind = 'application_review'
    and source_message_id = 'ba200000-0000-4000-8000-000000000001';
select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'application_under_review') <> 0 then
    raise exception 'mismatched campaign version target remained readable';
  end if;
end;
$$;
rollback;

select 'mark_campaign_application_under_review PASS' as result;

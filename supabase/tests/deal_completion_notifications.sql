-- Run after the full campaign/payment migration chain and
-- 20261021000100_deal_completion_notifications.sql in a disposable database.
-- The transaction rolls back its synthetic Creator, deal, and notification.

begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id) values
  ('bc000000-0000-4000-8000-000000000001');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'bc100000-0000-4000-8000-000000000001', 'creator',
  'completion_notice_creator', 'Completion Notice Creator',
  'bc000000-0000-4000-8000-000000000001', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  'bc000000-0000-4000-8000-000000000001',
  'bc100000-0000-4000-8000-000000000001'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state
)
select 'bc200000-0000-4000-8000-000000000001', campaign.id, 1,
  'bc000000-0000-4000-8000-000000000001',
  'bc100000-0000-4000-8000-000000000001', 'accepted'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select 'bc300000-0000-4000-8000-000000000001', application.id,
  application.campaign_id, application.campaign_version,
  campaign.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'in_progress', 1,
  '00000000-0000-0000-0000-000000000006'
from public.campaign_applications application
join public.campaigns campaign on campaign.id = application.campaign_id
where application.id = 'bc200000-0000-4000-8000-000000000001';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  'bc300000-0000-4000-8000-000000000001', 1, 'signed',
  pg_catalog.jsonb_build_object(
    'flat_pay_minor', 12500, 'currency_code', 'USD',
    'commission_terms', null,
    'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'on_completion')
  ), 'local-completion-notification-fixture-v1',
  '00000000-0000-0000-0000-000000000006', now(), now()
);

do $$
begin
  if has_table_privilege('authenticated',
        'public.in_app_notifications', 'select,insert,update,delete')
      or has_function_privilege('authenticated',
        'cosign_private.record_deal_completion_notification()', 'execute')
      or has_function_privilege('anon',
        'cosign_private.record_deal_completion_notification()', 'execute') then
    raise exception 'completion notification storage or trigger function is exposed';
  end if;
end;
$$;

-- A Creator's exact retry writes one durable event for current Brand members.
select set_config('request.jwt.claim.sub',
  'bc000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
  v_deal uuid := 'bc300000-0000-4000-8000-000000000001';
  v_request uuid := 'bc400000-0000-4000-8000-000000000001';
begin
  select * into v_first from public.mark_deal_completion(
    v_deal, 'in_progress', v_request
  );
  select * into v_retry from public.mark_deal_completion(
    v_deal, 'in_progress', v_request
  );
  if v_first.resulting_stage <> 'creator_marked_complete'
      or v_retry.resulting_stage <> v_first.resulting_stage then
    raise exception 'completion transition or exact retry failed';
  end if;

  if (select count(*) from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'completion_submitted') <> 0
      or (select count(*) from public.list_my_in_app_notifications_for_role('creator')
        where event_type = 'completion_submitted') <> 0 then
    raise exception 'Creator could read a Brand completion notification';
  end if;
end;
$$;
reset role;
do $$
declare
  v_expected_recipients integer;
  v_actual_recipients integer;
begin
  select count(*) into v_expected_recipients
    from public.brand_memberships membership
    join public.deals deal
      on deal.brand_workspace_id = membership.workspace_id
    where deal.id = 'bc300000-0000-4000-8000-000000000001'
      and membership.revoked_at is null;
  select count(*) into v_actual_recipients
    from public.in_app_notifications
      where source_kind = 'completion'
        and source_message_id = 'bc400000-0000-4000-8000-000000000001';
  if v_actual_recipients <> v_expected_recipients
      or (select count(*) from public.in_app_notifications
        where source_kind = 'completion'
          and source_message_id = 'bc400000-0000-4000-8000-000000000001'
          and recipient_role <> 'brand') <> 0
      or (select count(distinct recipient_user_id) from public.in_app_notifications
        where source_kind = 'completion'
          and source_message_id = 'bc400000-0000-4000-8000-000000000001')
        <> v_expected_recipients then
    raise exception 'completion event recipients differed from active Brand membership (expected %, actual %)',
      v_expected_recipients, v_actual_recipients;
  end if;
end;
$$;

-- Active Brand members can read and acknowledge the notice. Revoked members
-- lose both capabilities immediately, even though the notification is durable.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_notice record;
begin
  select * into v_notice from public.list_my_in_app_notifications_for_role('brand')
    where event_type = 'completion_submitted'
      and source_message_id = 'bc400000-0000-4000-8000-000000000001';
  if v_notice.notification_id is null
      or v_notice.campaign_id is null
      or v_notice.deal_id <> 'bc300000-0000-4000-8000-000000000001'
      or v_notice.target_path <> '/brand/inbox/bc300000-0000-4000-8000-000000000001?workspace='
        || (select brand_workspace_id::text from public.deals
          where id = 'bc300000-0000-4000-8000-000000000001')
      or public.mark_my_in_app_notification_read(v_notice.notification_id) is null then
    raise exception 'Brand completion notification target or acknowledgement is wrong';
  end if;
end;
$$;
reset role;
do $$
begin
  if exists (
    select 1 from public.in_app_notifications notification
    where notification.source_kind = 'completion'
      and notification.source_message_id = 'bc400000-0000-4000-8000-000000000001'
      and (notification.push_state <> 'not_configured'
        or notification.email_state <> 'not_configured')
  ) then
    raise exception 'unconfigured push or email delivery was reported as sent';
  end if;
end;
$$;
update public.brand_memberships membership set revoked_at = now()
where membership.user_id = '00000000-0000-0000-0000-000000000006'
  and membership.workspace_id = (
    select deal.brand_workspace_id from public.deals deal
    where deal.id = 'bc300000-0000-4000-8000-000000000001'
  );
select set_config('cosign.test.completion_notice_id', (
  select notification.id::text from public.in_app_notifications notification
  where notification.source_kind = 'completion'
    and notification.source_message_id = 'bc400000-0000-4000-8000-000000000001'
    and notification.recipient_user_id = '00000000-0000-0000-0000-000000000006'
), false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'completion_submitted') <> 0 then
    raise exception 'Revoked Brand member still saw completion notice';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(
      current_setting('cosign.test.completion_notice_id')::uuid
    );
    raise exception 'Revoked Brand member marked completion notice read';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
rollback;

select 'deal_completion_notifications PASS' as result;

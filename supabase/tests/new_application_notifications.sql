do $$
declare v_expected integer;
begin
  select count(*) into v_expected
    from cosign_private.application_notification_outbox intent
    join public.campaign_applications application
      on application.id = intent.application_id
    join public.brand_memberships membership
      on membership.workspace_id = intent.brand_workspace_id
      and membership.revoked_at is null
      and membership.user_id <> application.creator_user_id;
  if v_expected < 1
      or (select count(*) from public.in_app_notifications
        where event_type = 'new_application') <> v_expected
      or exists (
        select 1
        from cosign_private.application_notification_outbox intent
        join public.campaign_applications application
          on application.id = intent.application_id
        join public.brand_memberships membership
          on membership.workspace_id = intent.brand_workspace_id
          and membership.revoked_at is null
          and membership.user_id <> application.creator_user_id
        left join public.in_app_notifications notification
          on notification.source_kind = 'application'
          and notification.source_message_id = application.id
          and notification.recipient_user_id = membership.user_id
        where notification.id is null
          or notification.recipient_role <> 'brand'
          or notification.campaign_id <> application.campaign_id
          or notification.deal_id is not null
          or notification.brand_workspace_id <> intent.brand_workspace_id
          or notification.target_path <>
            '/brand/campaigns/' || application.campaign_id::text
            || '/applicants/' || application.id::text
            || '?workspace=' || intent.brand_workspace_id::text
          or notification.created_at <> intent.created_at
          or notification.push_state <> 'not_configured'
          or notification.email_state <> 'not_configured'
      )
      or exists (
        select 1 from cosign_private.application_notification_outbox
        where delivered_at is not null
      )
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'select')
      or has_function_privilege('authenticated',
        'cosign_private.record_new_application_in_app_notifications(uuid)',
        'execute') then
    raise exception 'new-application backfill, privacy, or grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'new_application') < 1
      or (select count(*) from public.list_my_in_app_notifications_for_role(
        'creator') where event_type = 'new_application') <> 0 then
    raise exception 'new applicant event was not Brand scoped';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role(
      'creator') where event_type = 'new_application') <> 0 then
    raise exception 'Creator received a Brand applicant notification';
  end if;
end;
$$;
reset role;

-- Replaying the private recorder does not duplicate any member's event.
begin;
select cosign_private.record_new_application_in_app_notifications(
  current_setting('cosign.test.shop_application_id')::uuid);
do $$
begin
  if (select count(*) from public.in_app_notifications
      where source_kind = 'application'
        and source_message_id =
          current_setting('cosign.test.shop_application_id')::uuid)
      <> (select count(*) from public.brand_memberships membership
        join public.campaign_applications application
          on application.id =
            current_setting('cosign.test.shop_application_id')::uuid
        join public.campaigns campaign
          on campaign.id = application.campaign_id
        where membership.workspace_id = campaign.brand_workspace_id
          and membership.revoked_at is null
          and membership.user_id <> application.creator_user_id) then
    raise exception 'new applicant notification was duplicated';
  end if;
end;
$$;
rollback;

-- A future outbox insert fans out within the same transaction.
begin;
insert into cosign_private.application_notification_outbox (
  application_id, brand_workspace_id
)
  select application.id, campaign.brand_workspace_id
    from public.campaign_applications application
    join public.campaigns campaign
      on campaign.id = application.campaign_id
    where application.id = '96000000-0000-0000-0000-000000000005';
do $$
begin
  if (select count(*) from public.in_app_notifications
      where source_kind = 'application'
        and source_message_id =
          '96000000-0000-0000-0000-000000000005') < 1 then
    raise exception 'new outbox row did not create Brand notifications';
  end if;
end;
$$;
rollback;

-- Revoked members lose old application notifications and unread counts.
begin;
update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000006';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role(
      'brand') where event_type = 'new_application') <> 0
      or public.count_my_unread_in_app_notifications_for_role('brand') <> 0 then
    raise exception 'revoked Brand member kept applicant notifications';
  end if;
end;
$$;
rollback;

select 'new_application_notifications PASS' as result;

do $$
declare v_expected integer;
begin
  select count(*) into v_expected
    from cosign_private.deal_accept_notification_outbox;
  if v_expected <> 2
      or (select count(*) from public.in_app_notifications
        where event_type = 'application_accepted') <> v_expected
      or exists (
        select 1
        from cosign_private.deal_accept_notification_outbox intent
        join public.deals deal on deal.id = intent.deal_id
        left join public.in_app_notifications notification
          on notification.source_kind = 'accept'
          and notification.source_message_id = deal.id
          and notification.recipient_user_id = deal.creator_user_id
        where notification.id is null
          or notification.recipient_role <> 'creator'
          or notification.campaign_id <> deal.campaign_id
          or notification.deal_id <> deal.id
          or notification.brand_workspace_id <> deal.brand_workspace_id
          or notification.target_path <>
            '/deals/' || deal.id::text || '/room'
          or notification.created_at <> intent.created_at
          or notification.push_state <> 'not_configured'
          or notification.email_state <> 'not_configured'
      )
      or exists (
        select 1 from cosign_private.deal_accept_notification_outbox
        where delivered_at is not null
      )
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'select')
      or has_function_privilege('authenticated',
        'cosign_private.record_accept_in_app_notification(uuid)', 'execute')
      or has_function_privilege('anon',
        'cosign_private.record_accept_in_app_notification(uuid)', 'execute') then
    raise exception 'acceptance notification backfill, path, or grants are wrong';
  end if;
end;
$$;

begin;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_one_id')::uuid;
  v_id uuid;
  v_before integer;
  v_read_at timestamptz;
begin
  select notification_id into v_id
    from public.list_my_in_app_notifications_for_role('creator')
    where event_type = 'application_accepted'
      and deal_id = v_deal;
  if v_id is null or exists (
      select 1 from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'application_accepted'
    ) then
    raise exception 'acceptance appeared in the wrong role feed';
  end if;
  v_before := public.count_my_unread_in_app_notifications_for_role('creator');
  v_read_at := public.mark_my_in_app_notification_read(v_id);
  if v_read_at is null
      or public.mark_my_in_app_notification_read(v_id) <> v_read_at
      or public.count_my_unread_in_app_notifications_for_role('creator')
        <> v_before - 1 then
    raise exception 'acceptance notification read state is not idempotent';
  end if;
end;
$$;
rollback;

-- Calling the private recorder again cannot make a duplicate.
begin;
select cosign_private.record_accept_in_app_notification(
  current_setting('cosign.test.deal_one_id')::uuid);
do $$
begin
  if (select count(*) from public.in_app_notifications
      where source_kind = 'accept'
        and source_message_id =
          current_setting('cosign.test.deal_one_id')::uuid) <> 1 then
    raise exception 'acceptance notification was duplicated';
  end if;
end;
$$;
rollback;

select 'application_accept_notifications PASS' as result;

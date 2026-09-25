do $$
begin
  if (select count(*) from public.in_app_notifications) <> 8
      or (select count(*) from pg_catalog.pg_tables
        where schemaname = 'public'
          and tablename = 'in_app_notifications'
          and rowsecurity) <> 1
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'select')
      or has_table_privilege('authenticated',
        'public.in_app_notifications', 'update')
      or has_function_privilege('anon',
        'public.list_my_in_app_notifications(timestamptz,uuid,integer)',
        'execute')
      or has_function_privilege('anon',
        'public.mark_my_in_app_notification_read(uuid)', 'execute')
      or not exists (
        select 1 from public.in_app_notifications notification
        where notification.source_kind = 'private'
          and notification.source_message_id =
            '9a000000-0000-0000-0000-000000000001'
          and notification.recipient_user_id =
            '00000000-0000-0000-0000-000000000006'
          and notification.recipient_role = 'brand'
          and notification.target_path =
            '/brand/inbox/' || current_setting('cosign.test.deal_one_id')
            || '?workspace=' || (
              select brand_workspace_id::text from public.deals
              where id = current_setting('cosign.test.deal_one_id')::uuid
            )
      )
      or not exists (
        select 1 from public.in_app_notifications notification
        where notification.source_kind = 'room'
          and notification.source_message_id =
            'a1000000-0000-0000-0000-000000000001'
          and notification.recipient_user_id =
            '00000000-0000-0000-0000-000000000001'
          and notification.event_type = 'campaign_announcement'
          and notification.target_path =
            '/deals/' || current_setting('cosign.test.deal_one_id') || '/room'
      )
      or exists (
        select 1 from public.in_app_notifications notification
        where notification.target_path like '%Hello Brand%'
          or notification.target_path like '%Launch update%'
      ) then
    raise exception 'message notification backfill, privacy, or grants are wrong';
  end if;
end;
$$;
select set_config('cosign.test.notification_id', (
  select id::text from public.in_app_notifications limit 1
), false);
select set_config('cosign.test.brand_notification_id', (
  select id::text from public.in_app_notifications
  where recipient_user_id =
    '00000000-0000-0000-0000-000000000006' limit 1
), false);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_id uuid;
  v_before integer;
  v_read_at timestamptz;
begin
  select notification_id into v_id from
    public.list_my_in_app_notifications()
    where source_message_id =
      '9a000000-0000-0000-0000-000000000002';
  if v_id is null or (select count(*) from
      public.list_my_in_app_notifications()) < 2 then
    raise exception 'Creator notifications are missing';
  end if;
  v_before := public.count_my_unread_in_app_notifications();
  v_read_at := public.mark_my_in_app_notification_read(v_id);
  if v_read_at is null
      or public.mark_my_in_app_notification_read(v_id) <> v_read_at
      or public.count_my_unread_in_app_notifications() <> v_before - 1 then
    raise exception 'notification read state is not idempotent';
  end if;
  begin
    perform * from public.list_my_in_app_notifications(
      p_limit => 51);
    raise exception 'unbounded notification page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_notification_page' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications()) <> 0 then
    raise exception 'outsider saw message notifications';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(
      current_setting('cosign.test.notification_id')::uuid);
    raise exception 'outsider marked someone else''s notification read';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- A revoked Brand member cannot read an old notification or badge count.
begin;
update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000006';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications()) <> 0
      or public.count_my_unread_in_app_notifications() <> 0 then
    raise exception 'revoked Brand member kept notifications';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(
      current_setting('cosign.test.brand_notification_id')::uuid);
    raise exception 'revoked Brand member marked a notification read';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_unavailable' then raise; end if;
  end;
end;
$$;
rollback;

-- New private sends create one in-app record; exact retry never duplicates.
begin;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_one_id')::uuid;
  v_message uuid := '9a000000-0000-0000-0000-000000000099';
begin
  perform public.send_deal_private_message(v_deal, v_message, 'Another reply');
  perform public.send_deal_private_message(v_deal, v_message, 'Another reply');
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.in_app_notifications
      where source_message_id =
        '9a000000-0000-0000-0000-000000000099') <> 1 then
    raise exception 'new private message notification was not deduplicated';
  end if;
end;
$$;
rollback;

-- New room sends create one recipient record per private outbox row.
begin;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
begin
  perform public.send_campaign_room_message(
    current_setting('cosign.test.shop_id')::uuid,
    'a1000000-0000-0000-0000-000000000099',
    'announcement', 'Another update');
  perform public.send_campaign_room_message(
    current_setting('cosign.test.shop_id')::uuid,
    'a1000000-0000-0000-0000-000000000099',
    'announcement', 'Another update');
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.in_app_notifications
      where source_message_id =
        'a1000000-0000-0000-0000-000000000099')
      <> (select count(*)
        from cosign_private.campaign_room_notification_outbox
        where message_id = 'a1000000-0000-0000-0000-000000000099')
      or exists (
        select 1 from public.in_app_notifications
        where source_message_id =
          'a1000000-0000-0000-0000-000000000099'
          and (event_type <> 'campaign_announcement'
            or recipient_role <> 'creator')
      ) then
    raise exception 'new room announcement notification was not deduplicated';
  end if;
end;
$$;
rollback;

select 'in_app_message_notifications PASS' as result;

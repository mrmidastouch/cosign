do $$
begin
  if (select count(*) from pg_catalog.pg_policies
      where schemaname = 'realtime'
        and tablename = 'messages'
        and policyname in (
          'cosign_notification_broadcast_owner',
          'cosign_notification_broadcast_owner_guard'
        )) <> 2
      or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_notification_broadcast_owner_guard'
          and permissive = 'RESTRICTIVE'
      )
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'realtime.messages'::regclass)
      or not has_table_privilege('authenticated',
        'realtime.messages', 'select')
      or has_table_privilege('anon', 'realtime.messages', 'select')
      or has_table_privilege('authenticated',
        'realtime.messages', 'insert')
      or has_function_privilege('authenticated',
        'cosign_private.broadcast_in_app_notification_change()', 'execute')
  then
    raise exception 'notification Broadcast RLS or grants are too broad or missing';
  end if;
end;
$$;

-- Use two existing durable notification rows as valid templates. These test
-- writes are transactional and never touch a hosted Supabase project.
begin;
-- Simulate an unrelated feature adding a broad permissive policy. The
-- restrictive notification guard must still deny cross-user topics.
create policy test_notification_topic_broad_read
  on realtime.messages as permissive for select to authenticated using (true);
do $$
declare
  v_creator_id uuid;
  v_brand_id uuid;
begin
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at, read_at
  )
  select notification.recipient_user_id, notification.recipient_role,
    notification.event_type, notification.source_kind,
    'f2000000-0000-0000-0000-000000000001', notification.campaign_id,
    notification.deal_id, notification.brand_workspace_id,
    notification.target_path, now(), null
  from public.in_app_notifications notification
  where notification.recipient_user_id =
    '00000000-0000-0000-0000-000000000001'
  order by notification.created_at desc, notification.id desc
  limit 1
  returning id into v_creator_id;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at, read_at
  )
  select notification.recipient_user_id, notification.recipient_role,
    notification.event_type, notification.source_kind,
    'f2000000-0000-0000-0000-000000000002', notification.campaign_id,
    notification.deal_id, notification.brand_workspace_id,
    notification.target_path, now(), null
  from public.in_app_notifications notification
  where notification.recipient_user_id =
    '00000000-0000-0000-0000-000000000006'
  order by notification.created_at desc, notification.id desc
  limit 1
  returning id into v_brand_id;

  if v_creator_id is null or v_brand_id is null then
    raise exception 'notification Broadcast test fixtures are missing';
  end if;
  perform set_config('cosign.test.realtime_creator_notification',
    v_creator_id::text, true);
  perform set_config('cosign.test.realtime_brand_notification',
    v_brand_id::text, true);
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select set_config('realtime.topic',
  'user:00000000-0000-0000-0000-000000000001:notifications', true);
do $$
declare
  v_count integer;
  v_event jsonb;
begin
  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_count <> 1
      or v_event ->> 'event' <> 'notifications_changed'
      or v_event -> 'payload' <> '{}'::jsonb
      or (select count(*) from jsonb_object_keys(v_event)) <> 2 then
    raise exception 'notification insert did not broadcast only an empty invalidation';
  end if;

  perform set_config('realtime.topic',
    'user:00000000-0000-0000-0000-000000000006:notifications', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Creator could subscribe to a Brand notification topic';
  end if;
end;
$$;
reset role;

-- Read-state changes notify the same owner; setting the same value is quiet.
do $$
declare v_read_at timestamptz;
begin
  update public.in_app_notifications
    set read_at = now()
    where id = current_setting(
      'cosign.test.realtime_creator_notification')::uuid
    returning read_at into v_read_at;
  update public.in_app_notifications
    set read_at = v_read_at
    where id = current_setting(
      'cosign.test.realtime_creator_notification')::uuid;
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select set_config('realtime.topic',
  'user:00000000-0000-0000-0000-000000000001:notifications', true);
do $$
declare v_count integer;
begin
  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  if v_count <> 2 then
    raise exception 'read-state change was not broadcast exactly once';
  end if;

  perform set_config('request.jwt.claim.sub',
    '00000000-0000-0000-0000-000000000006', true);
  perform set_config('realtime.topic',
    'user:00000000-0000-0000-0000-000000000006:notifications', true);
  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  if v_count <> 1 then
    raise exception 'Brand could not subscribe to their own notification topic';
  end if;

  perform set_config('realtime.topic',
    'user:00000000-0000-0000-0000-000000000001:notifications', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Brand could subscribe to another user notification topic';
  end if;

  begin
    insert into realtime.messages (topic, extension, payload)
    values (realtime.topic(), 'broadcast', '{}'::jsonb);
    raise exception 'Authenticated user inserted a Realtime message directly';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

set local role anon;
do $$
begin
  begin
    perform * from realtime.messages;
    raise exception 'Anonymous user read private notification broadcasts';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
rollback;

select 'in_app_notification_realtime_broadcast PASS' as result;


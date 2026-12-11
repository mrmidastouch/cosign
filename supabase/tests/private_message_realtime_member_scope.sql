-- Run after brand_member_scoped_access.sql and
-- brand_scoped_private_message_realtime.sql in a disposable migration chain.
-- Verifies message invalidations and in-app alerts honor campaign-specific
-- Brand grants, including stale notification rows.
begin;

do $$
declare
  v_deal_id uuid;
  v_workspace_id uuid;
  v_campaign_id uuid;
  v_room_id uuid;
begin
  select deal.id, deal.brand_workspace_id, deal.campaign_id
    into v_deal_id, v_workspace_id, v_campaign_id
  from public.deals deal
  where deal.creator_user_id = '00000000-0000-0000-0000-000000000001'
    and exists (
      select 1 from public.brand_workspaces workspace
      where workspace.id = deal.brand_workspace_id
        and workspace.created_by_user_id =
          '00000000-0000-0000-0000-000000000006'
    )
  order by deal.created_at, deal.id
  limit 1;
  select room.id into v_room_id
  from public.campaign_rooms room
  where room.campaign_id = v_campaign_id;

  if v_deal_id is null or v_workspace_id is null
      or v_campaign_id is null or v_room_id is null then
    raise exception 'private message member-scope fixtures are missing';
  end if;

  -- User 4 is an active Brand member for this transaction, but receives no
  -- permissions or campaign assignments. Never widen access just because the
  -- account appears in the workspace membership table.
  insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
  values (
    v_workspace_id,
    '00000000-0000-0000-0000-000000000004',
    'editor',
    null
  )
  on conflict (workspace_id, user_id) do update
    set role = excluded.role, revoked_at = null;

  insert into public.brand_workspace_member_access (
    workspace_id, user_id,
    can_view_campaigns, can_edit_campaigns, can_review_applications,
    can_approve_deliverables, can_message_creators, can_view_budget,
    can_manage_spend, can_invite_members, access_version, updated_by_user_id
  ) values (
    v_workspace_id,
    '00000000-0000-0000-0000-000000000004',
    false, false, false, false, false, false, false, false, 1,
    '00000000-0000-0000-0000-000000000006'
  )
  on conflict (workspace_id, user_id) do update set
    can_view_campaigns = false,
    can_edit_campaigns = false,
    can_review_applications = false,
    can_approve_deliverables = false,
    can_message_creators = false,
    can_view_budget = false,
    can_manage_spend = false,
    can_invite_members = false;

  delete from public.brand_workspace_campaign_assignments
  where workspace_id = v_workspace_id
    and user_id = '00000000-0000-0000-0000-000000000004'
    and campaign_id = v_campaign_id;

  insert into public.deal_private_messages (
    id, deal_id, thread_id, sender_user_id, body
  ) values (
    'f9100000-0000-4000-8000-000000000001',
    v_deal_id,
    (select thread.id from public.deal_private_threads thread
     where thread.deal_id = v_deal_id),
    '00000000-0000-0000-0000-000000000001',
    'scoped Realtime test only'
  );
  insert into public.campaign_room_messages (
    id, campaign_id, room_id, channel, sender_user_id, sender_role, body
  ) values
    (
      'f9100000-0000-4000-8000-000000000002',
      v_campaign_id, v_room_id, 'main',
      '00000000-0000-0000-0000-000000000001', 'creator',
      'scoped Realtime test only'
    ),
    (
      'f9100000-0000-4000-8000-000000000003',
      v_campaign_id, v_room_id, 'announcement',
      '00000000-0000-0000-0000-000000000006', 'brand',
      'scoped Realtime test only'
    );

  -- Unauthorized recipient rows are dropped before notification triggers run.
  insert into cosign_private.deal_message_notification_outbox (
    message_id, recipient_user_id
  ) values (
    'f9100000-0000-4000-8000-000000000001',
    '00000000-0000-0000-0000-000000000004'
  ) on conflict do nothing;
  insert into cosign_private.campaign_room_notification_outbox (
    message_id, recipient_user_id
  ) values (
    'f9100000-0000-4000-8000-000000000002',
    '00000000-0000-0000-0000-000000000004'
  ) on conflict do nothing;
  if exists (
      select 1 from cosign_private.deal_message_notification_outbox outbox
      where outbox.message_id = 'f9100000-0000-4000-8000-000000000001'
        and outbox.recipient_user_id = '00000000-0000-0000-0000-000000000004'
    ) or exists (
      select 1 from cosign_private.campaign_room_notification_outbox outbox
      where outbox.message_id = 'f9100000-0000-4000-8000-000000000002'
        and outbox.recipient_user_id = '00000000-0000-0000-0000-000000000004'
    ) then
    raise exception 'message outbox retained an unassigned Brand recipient';
  end if;

  -- Simulate stale rows created before this permission guard existed.
  insert into public.in_app_notifications (
    id, recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values
    (
      'f9100000-0000-4000-8000-000000000011',
      '00000000-0000-0000-0000-000000000004', 'brand', 'private_message',
      'private', 'f9100000-0000-4000-8000-000000000001', v_campaign_id,
      v_deal_id, v_workspace_id,
      '/brand/inbox/' || v_deal_id::text || '?workspace=' || v_workspace_id::text,
      (select message.sent_at from public.deal_private_messages message
       where message.id = 'f9100000-0000-4000-8000-000000000001')
    ),
    (
      'f9100000-0000-4000-8000-000000000012',
      '00000000-0000-0000-0000-000000000004', 'brand', 'campaign_room_message',
      'room', 'f9100000-0000-4000-8000-000000000002', v_campaign_id,
      null, v_workspace_id,
      '/brand/inbox/room/' || v_campaign_id::text || '?workspace=' || v_workspace_id::text,
      (select message.sent_at from public.campaign_room_messages message
       where message.id = 'f9100000-0000-4000-8000-000000000002')
    );

  perform set_config('cosign.test.private_message_workspace_id', v_workspace_id::text, true);
  perform set_config('cosign.test.private_message_campaign_id', v_campaign_id::text, true);
  perform set_config('cosign.test.private_message_deal_id', v_deal_id::text, true);
  perform set_config('cosign.test.private_message_room_id', v_room_id::text, true);
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', true);

do $$
declare
  v_workspace_id uuid := current_setting(
    'cosign.test.private_message_workspace_id')::uuid;
  v_campaign_id uuid := current_setting(
    'cosign.test.private_message_campaign_id')::uuid;
begin
  if cosign_private.brand_workspace_member_has_permission(
      v_workspace_id,
      auth.uid(),
      'message_creators',
      v_campaign_id
    ) then
    raise exception 'unassigned Brand member unexpectedly has message permission';
  end if;

  if cosign_private.can_read_private_message_topic(
      'deal:' || current_setting(
        'cosign.test.private_message_deal_id') || ':messages'
    ) then
    raise exception 'unassigned Brand member received a private deal-message invalidation';
  end if;

  if cosign_private.can_read_private_message_topic(
      'campaign:' || v_campaign_id::text || ':channel:main:messages'
    ) or cosign_private.can_read_private_message_topic(
      'campaign:' || v_campaign_id::text || ':channel:announcement:messages'
    ) then
    raise exception 'unassigned Brand member received a private campaign-message invalidation';
  end if;

  perform set_config('realtime.topic',
    'deal:' || current_setting(
      'cosign.test.private_message_deal_id') || ':messages', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Realtime policy exposed private message activity to an unassigned Brand member';
  end if;

  perform set_config('realtime.topic',
    'campaign:' || current_setting(
      'cosign.test.private_message_campaign_id') || ':channel:main:messages', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Realtime policy exposed main-room activity to an unassigned Brand member';
  end if;

  perform set_config('realtime.topic',
    'campaign:' || current_setting(
      'cosign.test.private_message_campaign_id') || ':channel:announcement:messages', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Realtime policy exposed announcement activity to an unassigned Brand member';
  end if;

  if exists (
      select 1 from public.list_my_in_app_notifications_for_role('brand') notification
      where notification.notification_id in (
        'f9100000-0000-4000-8000-000000000011',
        'f9100000-0000-4000-8000-000000000012'
      )
    ) then
    raise exception 'unassigned Brand member read a message notification';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(
      'f9100000-0000-4000-8000-000000000011'
    );
    raise exception 'unassigned Brand member marked a message alert as read';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_unavailable' then raise; end if;
  end;
end;
$$;

-- The same member can subscribe once the owner grants both the capability and
-- this campaign assignment.
reset role;
delete from public.in_app_notifications
where id in (
  'f9100000-0000-4000-8000-000000000011',
  'f9100000-0000-4000-8000-000000000012'
);
update public.brand_workspace_member_access
set can_message_creators = true,
    access_version = access_version + 1,
    updated_by_user_id = '00000000-0000-0000-0000-000000000006'
where workspace_id = current_setting(
    'cosign.test.private_message_workspace_id')::uuid
  and user_id = '00000000-0000-0000-0000-000000000004';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.private_message_workspace_id')::uuid,
  '00000000-0000-0000-0000-000000000004',
  current_setting('cosign.test.private_message_campaign_id')::uuid,
  '00000000-0000-0000-0000-000000000006'
);
insert into cosign_private.deal_message_notification_outbox (
  message_id, recipient_user_id
) values (
  'f9100000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000004'
);
insert into cosign_private.campaign_room_notification_outbox (
  message_id, recipient_user_id
) values (
  'f9100000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000004'
);
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', true);
do $$
declare
  v_workspace_id uuid := current_setting(
    'cosign.test.private_message_workspace_id')::uuid;
  v_campaign_id uuid := current_setting(
    'cosign.test.private_message_campaign_id')::uuid;
  v_deal_id uuid := current_setting(
    'cosign.test.private_message_deal_id')::uuid;
begin
  if not cosign_private.brand_workspace_member_has_permission(
      v_workspace_id, auth.uid(), 'message_creators', v_campaign_id
    ) then
    raise exception 'assigned Brand member did not receive campaign messaging permission';
  end if;

  perform set_config('realtime.topic', 'deal:' || v_deal_id::text || ':messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'assigned Brand member could not receive the deal invalidation';
  end if;
  perform set_config('realtime.topic',
    'campaign:' || v_campaign_id::text || ':channel:main:messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'assigned Brand member could not receive the main-room invalidation';
  end if;
  perform set_config('realtime.topic',
    'campaign:' || v_campaign_id::text || ':channel:announcement:messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'assigned Brand member could not receive the announcement invalidation';
  end if;
  if not exists (
      select 1 from public.list_my_in_app_notifications_for_role('brand') notification
      where notification.source_message_id =
        'f9100000-0000-4000-8000-000000000001'
        and notification.event_type = 'private_message'
    ) or not exists (
      select 1 from public.list_my_in_app_notifications_for_role('brand') notification
      where notification.source_message_id =
        'f9100000-0000-4000-8000-000000000002'
        and notification.event_type = 'campaign_room_message'
    ) then
    raise exception 'assigned Brand member could not read authorized message notifications';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
do $$
declare
  v_workspace_id uuid := current_setting(
    'cosign.test.private_message_workspace_id')::uuid;
  v_campaign_id uuid := current_setting(
    'cosign.test.private_message_campaign_id')::uuid;
begin
  if not cosign_private.can_read_private_message_topic(
      'campaign:' || v_campaign_id::text || ':channel:main:messages'
    ) or not cosign_private.can_read_private_message_topic(
      'campaign:' || v_campaign_id::text || ':channel:announcement:messages'
    ) then
    raise exception 'Brand owner lost private campaign message access';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_workspace_id, auth.uid(), 'message_creators', v_campaign_id
    ) then
    raise exception 'Brand owner lost message_creators authorization';
  end if;
  perform set_config('realtime.topic',
    'deal:' || current_setting(
      'cosign.test.private_message_deal_id') || ':messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Brand owner lost authorized private message invalidations';
  end if;
  perform set_config('realtime.topic',
    'campaign:' || v_campaign_id::text || ':channel:main:messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Brand owner lost authorized main-room invalidation';
  end if;
  perform set_config('realtime.topic',
    'campaign:' || v_campaign_id::text || ':channel:announcement:messages', true);
  if not exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Brand owner lost authorized announcement invalidation';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
do $$
declare
  v_campaign_id uuid := current_setting(
    'cosign.test.private_message_campaign_id')::uuid;
begin
  if not cosign_private.can_read_private_message_topic(
      'campaign:' || v_campaign_id::text || ':channel:main:messages'
    ) then
    raise exception 'Creator lost private campaign message access';
  end if;
end;
$$;

reset role;
rollback;

select 'private_message_realtime_member_scope PASS' as result;

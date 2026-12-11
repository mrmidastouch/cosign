-- Run after 20261022000500_support_ticket_notifications.sql in a disposable DB.
-- Creator and Brand owners receive generic private-case alerts on staff replies.
begin;

insert into auth.users (id) values
  ('d1000000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000002'),
  ('d1000000-0000-4000-8000-000000000003'),
  ('d1000000-0000-4000-8000-000000000004');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('d2000000-0000-4000-8000-000000000001', 'creator',
    'support_notice_creator', 'Support Notice Creator',
    'd1000000-0000-4000-8000-000000000001', now()),
  ('d2000000-0000-4000-8000-000000000002', 'brand',
    'support_notice_brand', 'Support Notice Brand',
    'd1000000-0000-4000-8000-000000000002', now()),
  ('d2000000-0000-4000-8000-000000000003', 'creator',
    'support_notice_outsider', 'Support Notice Outsider',
    'd1000000-0000-4000-8000-000000000004', now());
insert into public.creator_accounts (user_id, profile_id) values
  ('d1000000-0000-4000-8000-000000000001',
    'd2000000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000004',
    'd2000000-0000-4000-8000-000000000003');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('d3000000-0000-4000-8000-000000000001',
  'd2000000-0000-4000-8000-000000000002',
  'd1000000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('d3000000-0000-4000-8000-000000000001',
  'd1000000-0000-4000-8000-000000000002', 'owner');
insert into cosign_private.staff_accounts (user_id)
values ('d1000000-0000-4000-8000-000000000003');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('d1000000-0000-4000-8000-000000000003', 'support_tickets:review');

select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_ticket uuid;
begin
  select ticket_id into v_ticket from public.create_support_ticket(
    'd4000000-0000-4000-8000-000000000001', 'technical',
    'Creator support alert', 'Please help with the Creator dashboard.', 'test'
  );
  perform set_config('cosign.test.support_creator_ticket', v_ticket::text, false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000002', false);
set role authenticated;
do $$
declare v_ticket uuid;
begin
  select ticket_id into v_ticket from public.create_support_ticket(
    'd4000000-0000-4000-8000-000000000002', 'account',
    'Brand support alert', 'Please help with the Brand workspace.', 'test'
  );
  perform set_config('cosign.test.support_brand_ticket', v_ticket::text, false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_creator_ticket uuid := current_setting('cosign.test.support_creator_ticket')::uuid;
  v_brand_ticket uuid := current_setting('cosign.test.support_brand_ticket')::uuid;
  v_first record;
  v_retry record;
begin
  select * into v_first from public.reply_to_support_ticket(
    v_creator_ticket, 1, 'We can help with the dashboard.',
    'd4000000-0000-4000-8000-000000000003'
  );
  select * into v_retry from public.reply_to_support_ticket(
    v_creator_ticket, 1, 'We can help with the dashboard.',
    'd4000000-0000-4000-8000-000000000003'
  );
  if v_first.status <> 'awaiting_user' or v_first.version <> 2
      or v_retry.version <> v_first.version then
    raise exception 'Creator staff reply or exact retry failed';
  end if;
  perform public.reply_to_support_ticket(
    v_brand_ticket, 1, 'We can help with the workspace.',
    'd4000000-0000-4000-8000-000000000004'
  );
end;
$$;
reset role;

-- A later requester reply must not invalidate an older unread staff alert.
select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
begin
  perform public.reply_to_support_ticket(
    current_setting('cosign.test.support_creator_ticket')::uuid, 2,
    'Thank you, I can continue now.', 'd4000000-0000-4000-8000-000000000005'
  );
end;
$$;
do $$
declare v_notice record;
begin
  select * into v_notice from public.list_my_in_app_notifications_for_role('creator')
    where event_type = 'support_ticket_reply';
  if v_notice.notification_id is null
      or v_notice.target_path <> '/app/support?ticket='
        || current_setting('cosign.test.support_creator_ticket')
      or v_notice.campaign_id is not null or v_notice.deal_id is not null
      or public.mark_my_in_app_notification_read(v_notice.notification_id) is null then
    raise exception 'Creator could not open and acknowledge the private support alert';
  end if;
  if (select count(*) from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'support_ticket_reply') <> 0 then
    raise exception 'Creator support alert appeared in the Brand feed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000002', false);
set role authenticated;
do $$
declare v_notice record;
begin
  select * into v_notice from public.list_my_in_app_notifications_for_role('brand')
    where event_type = 'support_ticket_reply';
  if v_notice.notification_id is null
      or v_notice.target_path <> '/app/support?ticket='
        || current_setting('cosign.test.support_brand_ticket')
      or v_notice.campaign_id is not null or v_notice.deal_id is not null then
    raise exception 'Brand could not open its private support alert';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'd1000000-0000-4000-8000-000000000004', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'support_ticket_reply') <> 0 then
    raise exception 'another Creator saw a private support reply alert';
  end if;
end;
$$;
reset role;

do $$
declare
  v_creator_ticket uuid := current_setting('cosign.test.support_creator_ticket')::uuid;
  v_brand_ticket uuid := current_setting('cosign.test.support_brand_ticket')::uuid;
  v_creator_reply uuid;
  v_brand_reply uuid;
begin
  select id into v_creator_reply from cosign_private.support_ticket_messages
    where ticket_id = v_creator_ticket and author_role = 'staff';
  select id into v_brand_reply from cosign_private.support_ticket_messages
    where ticket_id = v_brand_ticket and author_role = 'staff';
  if (select count(*) from public.in_app_notifications
      where source_kind = 'support' and source_message_id = v_creator_reply
        and recipient_user_id = 'd1000000-0000-4000-8000-000000000001'
        and recipient_role = 'creator'
        and event_type = 'support_ticket_reply'
        and target_path = '/app/support?ticket=' || v_creator_ticket::text
        and campaign_id is null and deal_id is null and brand_workspace_id is null) <> 1
      or (select count(*) from public.in_app_notifications
        where source_kind = 'support' and source_message_id = v_brand_reply
          and recipient_user_id = 'd1000000-0000-4000-8000-000000000002'
          and recipient_role = 'brand'
          and event_type = 'support_ticket_reply'
          and target_path = '/app/support?ticket=' || v_brand_ticket::text
          and campaign_id is null and deal_id is null and brand_workspace_id is null) <> 1 then
    raise exception 'staff reply notifications did not bind to the owner and exact case';
  end if;
  if cosign_private.notification_category('support_ticket_reply', 'creator') <> 'support'
      or cosign_private.notification_category('support_ticket_reply', 'brand') <> 'support'
      or cosign_private.notification_category('private_message', 'creator') <> 'deals'
      or cosign_private.notification_category('campaign_room_message', 'brand') <> 'campaigns'
      or cosign_private.notification_category('circle_invite', 'creator') <> 'community' then
    raise exception 'support category mapping changed or dropped an existing event mapping';
  end if;
  if exists (select 1 from cosign_private.notification_delivery_outbox job
      join public.in_app_notifications notification
        on notification.id = job.notification_id
      where notification.source_kind = 'support'
        and notification.source_message_id in (v_creator_reply, v_brand_reply)) then
    raise exception 'support email or push queued without explicit category consent';
  end if;
  if cosign_private.can_read_in_app_notification(
      (select id from public.in_app_notifications
        where source_kind = 'support' and source_message_id = v_creator_reply),
      'd1000000-0000-4000-8000-000000000001'
    ) is not true
      or cosign_private.can_read_in_app_notification(
        (select id from public.in_app_notifications
          where source_kind = 'support' and source_message_id = v_creator_reply),
        'd1000000-0000-4000-8000-000000000004'
      ) is not false then
    raise exception 'support notification access was not restricted to the case owner';
  end if;
end;
$$;

rollback;

select 'support_ticket_notifications PASS' as result;

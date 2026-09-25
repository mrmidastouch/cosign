-- Durable Creator in-app notification for an accepted application.
-- Acceptance's existing private outbox remains pending for later push/email.
-- Backfill: accepted deals with an existing private acceptance intent.
-- RLS: no new client grants; role and party checks use migration thirty-two.
-- Repair: forward migration preserving source IDs and read state.
-- Test: application_accept_notifications.sql.

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement',
    'campaign_room_message', 'application_accepted'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in ('private', 'room', 'accept'));

-- source_message_id is the opaque source UUID in the existing feed contract;
-- an acceptance record uses the deal UUID. No message body is stored.
create function cosign_private.record_accept_in_app_notification(
  p_deal_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_row record;
begin
  select deal.id as deal_id, deal.creator_user_id,
    deal.campaign_id, deal.brand_workspace_id,
    intent.created_at
    into v_row
    from cosign_private.deal_accept_notification_outbox intent
    join public.deals deal on deal.id = intent.deal_id
    where intent.deal_id = p_deal_id
      and intent.creator_user_id = deal.creator_user_id;
  if not found then return; end if;
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_row.creator_user_id, 'creator', 'application_accepted', 'accept',
    v_row.deal_id, v_row.campaign_id, v_row.deal_id,
    v_row.brand_workspace_id,
    '/deals/' || v_row.deal_id::text || '/room', v_row.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
end;
$$;
revoke all on function cosign_private.record_accept_in_app_notification(uuid)
  from public, anon, authenticated;

create function cosign_private.record_accept_notification_from_outbox()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.record_accept_in_app_notification(new.deal_id);
  return new;
end;
$$;
revoke all on function cosign_private.record_accept_notification_from_outbox()
  from public, anon, authenticated;
create trigger deal_accept_record_in_app_notification
  after insert on cosign_private.deal_accept_notification_outbox
  for each row execute function
    cosign_private.record_accept_notification_from_outbox();

do $$
declare v_row record;
begin
  for v_row in select deal_id
      from cosign_private.deal_accept_notification_outbox loop
    perform cosign_private.record_accept_in_app_notification(v_row.deal_id);
  end loop;
end;
$$;

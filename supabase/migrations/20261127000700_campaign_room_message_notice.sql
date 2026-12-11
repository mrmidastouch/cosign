-- Resolve an existing room alert while its recipient can still read the room.
create function public.get_my_campaign_room_message_notice(
  p_notification_id uuid,
  p_campaign_id uuid,
  p_message_id uuid,
  p_channel text,
  p_deal_id uuid default null,
  p_workspace_id uuid default null
)
returns table (message_id uuid, channel text, body text, sent_at timestamptz, sender_role text)
language sql stable security definer set search_path = ''
as $$
  select message.id, message.channel, message.body, message.sent_at, message.sender_role
  from public.in_app_notifications notice
  join public.campaign_room_messages message
    on message.id = notice.source_message_id and message.campaign_id = notice.campaign_id
  where notice.id = p_notification_id
    and notice.recipient_user_id = auth.uid()
    and notice.source_kind = 'room'
    and notice.event_type in ('campaign_room_message', 'campaign_announcement')
    and notice.campaign_id = p_campaign_id
    and notice.source_message_id = p_message_id
    and message.channel = p_channel
    and notice.deal_id is not distinct from p_deal_id
    and p_workspace_id is not distinct from
      (case when notice.recipient_role = 'brand' then notice.brand_workspace_id end)
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid());
$$;

revoke all on function public.get_my_campaign_room_message_notice(uuid, uuid, uuid, text, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_campaign_room_message_notice(uuid, uuid, uuid, text, uuid, uuid)
  to authenticated;

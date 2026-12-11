-- Resolve the exact message behind an existing private-message notification.
create function public.get_my_deal_message_notice(
  p_notification_id uuid, p_deal_id uuid, p_campaign_id uuid,
  p_message_id uuid, p_role text, p_workspace_id uuid default null
)
returns table (message_id uuid, body text, sent_at timestamptz, campaign_title text)
language sql stable security definer set search_path = ''
as $$
  select message.id, message.body, message.sent_at, version.title
  from public.in_app_notifications notice
  join public.deal_private_messages message
    on message.id = notice.source_message_id and message.deal_id = notice.deal_id
  join public.deals deal on deal.id = message.deal_id
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  where notice.id = p_notification_id
    and notice.recipient_user_id = auth.uid()
    and notice.event_type = 'private_message' and notice.source_kind = 'private'
    and notice.recipient_role = p_role and notice.recipient_role in ('creator', 'brand')
    and notice.campaign_id = p_campaign_id and notice.deal_id = p_deal_id
    and notice.source_message_id = p_message_id
    and p_workspace_id is not distinct from
      (case when notice.recipient_role = 'brand' then notice.brand_workspace_id end)
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid());
$$;

revoke all on function public.get_my_deal_message_notice(uuid,uuid,uuid,uuid,text,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_deal_message_notice(uuid,uuid,uuid,uuid,text,uuid)
  to authenticated;

-- Resolve the exact incoming message behind a recipient's Friend notification.
create function public.get_my_creator_friend_message_notice(
  p_notification_id uuid,
  p_profile_id uuid,
  p_message_id uuid
)
returns table (
  message_id uuid, profile_id uuid, body text, sent_at timestamptz, sender_display_name text
)
language sql stable security definer set search_path = ''
as $$
  select message.id, sender.id, message.body, message.sent_at, sender.display_name
  from public.in_app_notifications notice
  join public.creator_friend_messages message on message.id = notice.source_message_id
  join public.profiles sender on sender.id = p_profile_id
    and sender.kind = 'creator' and sender.owner_user_id = message.sender_user_id
    and sender.published_at is not null
  where notice.id = p_notification_id
    and notice.recipient_user_id = auth.uid()
    and notice.recipient_role = 'creator'
    and notice.source_kind = 'friend' and notice.event_type = 'creator_friend_message'
    and notice.source_message_id = p_message_id and message.sender_user_id <> auth.uid()
    and notice.campaign_id is null and notice.deal_id is null and notice.brand_workspace_id is null
    and notice.target_path = '/app/creator/community/friends/' || p_profile_id::text || '/messages'
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
    and exists (
      select 1 from public.get_creator_friend_thread(p_profile_id) conversation
      where conversation.thread_id = message.thread_id
    );
$$;

revoke all on function public.get_my_creator_friend_message_notice(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_friend_message_notice(uuid, uuid, uuid)
  to authenticated;

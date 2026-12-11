-- Friend action request IDs are scoped to an actor. Bind the selected action
-- to the notification's stored connection and event type before resolving it.
create or replace function public.get_my_creator_friend_notice_connection(p_event_id uuid, p_connection_id uuid)
returns table (
  connection_id uuid, state text, direction text, version integer,
  profile_id uuid, handle text, display_name text, avatar_path text, updated_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select connection.id, connection.state,
    case when connection.state = 'accepted' then 'friends' else 'incoming' end,
    connection.version, profile.id, profile.handle, profile.display_name, profile.avatar_path, connection.updated_at
  from public.in_app_notifications notice
  join cosign_private.creator_friend_action_requests action
    on action.request_id = notice.source_message_id and action.target_user_id = notice.recipient_user_id
  join public.creator_friend_connections connection on connection.id = action.connection_id
  join public.profiles profile on profile.owner_user_id = action.actor_user_id and profile.kind = 'creator'
  where notice.source_message_id = p_event_id and connection.id = p_connection_id
    and notice.recipient_role = 'creator' and notice.recipient_user_id = auth.uid()
    and notice.source_kind = notice.event_type
    and (
      (notice.event_type = 'friend_request' and action.operation = 'send'
        and action.result_state = 'pending' and connection.requested_by_user_id = action.actor_user_id)
      or (notice.event_type = 'friend_accepted' and action.operation = 'accept'
        and action.result_state = 'accepted')
    )
    and notice.target_path = '/app/creator/community?friendBucket='
      || case when action.operation = 'send' then 'incoming' else 'friends' end
      || '&connection=' || connection.id::text || '&event=' || action.request_id::text
    and connection.state = action.result_state and connection.version = action.result_version
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
    and not exists (select 1 from public.creator_friend_blocks block
      where (block.blocker_user_id = auth.uid() and block.blocked_user_id = action.actor_user_id)
        or (block.blocker_user_id = action.actor_user_id and block.blocked_user_id = auth.uid()))
$$;

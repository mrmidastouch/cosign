-- Persist a role-scoped in-app alert for each Circle invitation and keep its
-- exact target private to the invited Creator while the invitation is valid.
-- Push delivery remains unconfigured and is not claimed here.
-- Backfill: none; older invitations remain available in the Community list.
-- RLS: existing server-only notification writes and scoped read RPCs remain.
-- Repair: forward-only; preserve notification rows and read state.
-- Test: creator_circle_invite_notifications.sql.

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend', 'circle'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in ('friend', 'circle'))
    and (source_kind <> 'friend' or (
      recipient_role = 'creator' and event_type = 'creator_friend_message'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle' or (
      recipient_role = 'creator' and event_type = 'circle_invite'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
  );

create function cosign_private.record_creator_circle_invitation_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    new.invited_user_id, 'creator', 'circle_invite', 'circle',
    new.id, null, null, null,
    '/app/creator/community?circleInvite=' || new.id::text,
    new.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_circle_invitation_notification()
  from public, anon, authenticated;
create trigger creator_circle_invitation_record_notification
  after insert on cosign_private.creator_circle_invitations
  for each row execute function
    cosign_private.record_creator_circle_invitation_notification();

create or replace function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.in_app_notifications notification
    where notification.id = p_notification_id
      and notification.recipient_user_id = p_actor
      and (
        (notification.recipient_role = 'brand' and exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = notification.brand_workspace_id
            and membership.user_id = p_actor
            and membership.revoked_at is null
        ))
        or (notification.recipient_role = 'creator' and (
          exists (
            select 1 from public.deals deal
            where deal.id = notification.deal_id
              and deal.creator_user_id = p_actor
          )
          or (notification.source_kind = 'friend'
            and notification.event_type = 'creator_friend_message'
            and exists (
              select 1 from public.creator_friend_messages message
              join public.creator_friend_threads thread
                on thread.id = message.thread_id
              join public.creator_friend_connections connection
                on connection.id = thread.connection_id
              where message.id = notification.source_message_id
                and message.sender_user_id <> p_actor
                and p_actor in (connection.user_low_id, connection.user_high_id)
                and message.sender_user_id in (
                  connection.user_low_id, connection.user_high_id
                ) and connection.state = 'accepted'
                and notification.target_path =
                  '/app/creator/community/friends/' || (
                    select profile.id::text from public.profiles profile
                    where profile.owner_user_id = message.sender_user_id
                      and profile.kind = 'creator' and profile.published_at is not null
                  ) || '/messages'
                and not exists (
                  select 1 from public.creator_friend_blocks block
                  where (block.blocker_user_id = connection.user_low_id
                      and block.blocked_user_id = connection.user_high_id)
                    or (block.blocker_user_id = connection.user_high_id
                      and block.blocked_user_id = connection.user_low_id)
                )
            )
          )
          or (notification.source_kind = 'circle'
            and notification.event_type = 'circle_invite'
            and notification.campaign_id is null
            and notification.deal_id is null
            and notification.brand_workspace_id is null
            and exists (
              select 1
              from cosign_private.creator_circle_invitations invitation
              join public.creator_circles circle
                on circle.id = invitation.circle_id
              join public.creator_circle_memberships membership
                on membership.circle_id = invitation.circle_id
                  and membership.user_id = invitation.invited_user_id
                  and membership.state = 'invited'
              where invitation.id = notification.source_message_id
                and invitation.invited_user_id = p_actor
                and invitation.status = 'pending'
                and circle.state = 'active'
                and notification.target_path =
                  '/app/creator/community?circleInvite=' || invitation.id::text
                and not exists (
                  select 1 from public.creator_friend_blocks block
                  where (block.blocker_user_id = p_actor
                      and block.blocked_user_id = invitation.invited_by_user_id)
                    or (block.blocked_user_id = p_actor
                      and block.blocker_user_id = invitation.invited_by_user_id)
                )
            )
          )
        ))
      )
  );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

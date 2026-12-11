-- A newly matched TikTok post creates an in-app-only alert for Brand members
-- allowed to review deliverables on that assigned campaign. It never queues
-- email or push delivery.

begin;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'application_under_review',
    'completion_submitted', 'support_ticket_reply', 'application_withdrawn',
    'application_passed', 'completion_approved', 'friend_request',
    'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_approved', 'circle_join_declined', 'contract_for_review',
    'campaign_post_linked'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_decision', 'contract', 'campaign_post_link'
  ));

alter table public.in_app_notifications
  add constraint in_app_notifications_campaign_post_link_shape check (
    (event_type <> 'campaign_post_linked' or (
      recipient_role = 'brand' and source_kind = 'campaign_post_link'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'campaign_post_link' or (
      recipient_role = 'brand' and event_type = 'campaign_post_linked'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
    ))
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_campaign_post_links;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_campaign_post_links(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_campaign_post_links(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join public.deals deal on deal.id = notification.deal_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'brand'
        and notification.event_type = 'campaign_post_linked'
        and notification.source_kind = 'campaign_post_link'
        and notification.campaign_id = deal.campaign_id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and notification.target_path = '/brand/inbox/' || deal.id::text
          || '?workspace=' || deal.brand_workspace_id::text
        and cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, p_actor, 'approve_deliverables', deal.campaign_id
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

comment on constraint in_app_notifications_campaign_post_link_shape
  on public.in_app_notifications is
  'A Creator post-match notice is in-app activity for an authorized Brand deal reviewer only.';
comment on function cosign_private.can_read_in_app_notification(uuid, uuid) is
  'Authorizes in-app post-match notices only while the recipient retains deliverable-review access to the assigned Brand campaign; the event has no email or push category.';

commit;

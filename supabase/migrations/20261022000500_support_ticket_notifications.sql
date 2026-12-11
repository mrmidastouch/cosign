-- Notify a support-case owner when Staff replies, without copying reply text
-- into an alert, email, push payload, or analytics record.
-- Backfill: none; existing support replies remain available in their cases.
-- RLS: existing owner-only notification RPCs validate the exact staff reply.
-- Repair: forward-only; case history and notification read state are retained.
-- Test: support_ticket_notifications.sql.

begin;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response',
    'application_under_review', 'completion_submitted', 'support_ticket_reply'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion', 'support'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in ('friend', 'circle', 'application_review', 'support'))
    and (source_kind <> 'friend' or (
      recipient_role = 'creator' and event_type = 'creator_friend_message'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle' or (
      recipient_role = 'creator' and event_type = 'circle_invite'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'application_review' or (
      recipient_role = 'creator' and event_type = 'application_under_review'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'completion' or (
      recipient_role = 'brand' and event_type = 'completion_submitted'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'support' or (
      event_type = 'support_ticket_reply'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (event_type <> 'support_ticket_reply' or source_kind = 'support')
  );

create or replace function cosign_private.notification_category(
  p_event_type text, p_role text
)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_event_type in (
      'private_message', 'application_accepted', 'deliverable_submitted',
      'revision_requested', 'deliverable_approved', 'completion_submitted'
    ) then 'deals'
    when p_event_type in (
      'campaign_announcement', 'campaign_room_message', 'new_application',
      'application_under_review', 'campaign_outreach_response'
    ) then 'campaigns'
    when p_event_type in ('creator_friend_message', 'circle_invite')
      and p_role = 'creator' then 'community'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_support;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_support(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_support(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.support_ticket_messages message
        on message.id = notification.source_message_id
      join cosign_private.support_tickets ticket
        on ticket.id = message.ticket_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and ticket.requester_user_id = p_actor
        and message.actor_user_id <> p_actor
        and message.author_role = 'staff'
        and message.request_kind = 'reply'
        and notification.recipient_role in ('creator', 'brand')
        and notification.event_type = 'support_ticket_reply'
        and notification.source_kind = 'support'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.created_at = message.created_at
        and notification.target_path = '/app/support?ticket=' || ticket.id::text
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_support_ticket_reply_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_requester uuid;
  v_role text;
begin
  if new.author_role <> 'staff' or new.request_kind <> 'reply' then
    return new;
  end if;

  select ticket.requester_user_id into v_requester
    from cosign_private.support_tickets ticket
    where ticket.id = new.ticket_id;
  if v_requester is null then return new; end if;

  -- Signup rules keep Creator and Brand identities separate. Resolve the role
  -- from the account identity, not client metadata or notification contents.
  if exists (
    select 1 from public.creator_accounts account
    where account.user_id = v_requester
  ) then
    v_role := 'creator';
  elsif exists (
    select 1 from public.brand_memberships membership
    where membership.user_id = v_requester
      and membership.revoked_at is null
  ) then
    v_role := 'brand';
  else
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_requester, v_role, 'support_ticket_reply', 'support',
    new.id, null, null, null,
    '/app/support?ticket=' || new.ticket_id::text, new.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.record_support_ticket_reply_notification()
  from public, anon, authenticated;
create trigger support_ticket_staff_reply_notification
  after insert on cosign_private.support_ticket_messages
  for each row execute function
    cosign_private.record_support_ticket_reply_notification();

comment on function cosign_private.record_support_ticket_reply_notification() is
  'Creates an owner-only generic in-app notification for a Staff support reply. Message body is never copied into notification or delivery records.';

commit;

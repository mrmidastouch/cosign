-- Add in-app notifications for a new incoming Creator friend request and for
-- an accepted request. These are generic community events: never email them,
-- and send push only when the Creator has opted in to Community alerts.
-- Backfill: none; only new friend actions create notifications.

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
    'application_under_review', 'completion_submitted', 'support_ticket_reply',
    'application_withdrawn', 'application_passed', 'completion_approved',
    'friend_request', 'friend_accepted'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support',
        'application_passed', 'friend_request', 'friend_accepted'
      ))
    and (source_kind <> 'friend' or (
      recipient_role = 'creator' and event_type = 'creator_friend_message'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle' or (
      recipient_role = 'creator' and event_type = 'circle_invite'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'friend_request' or (
      recipient_role = 'creator' and event_type = 'friend_request'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'friend_accepted' or (
      recipient_role = 'creator' and event_type = 'friend_accepted'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'application_review' or (
      recipient_role = 'creator' and event_type = 'application_under_review'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'application_passed' or (
      recipient_role = 'creator' and event_type = 'application_passed'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'completion' or (
      campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
      and (
        (recipient_role = 'brand' and event_type = 'completion_submitted')
        or (recipient_role = 'creator' and event_type = 'completion_approved')
      )
    ))
    and (source_kind <> 'support' or (
      event_type = 'support_ticket_reply'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'application_withdrawal' or (
      recipient_role = 'brand' and event_type = 'application_withdrawn'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (event_type <> 'support_ticket_reply' or source_kind = 'support')
    and (event_type <> 'application_withdrawn'
      or source_kind = 'application_withdrawal')
    and (event_type <> 'application_passed'
      or source_kind = 'application_passed')
    and (event_type not in ('completion_submitted', 'completion_approved')
      or source_kind = 'completion')
    and (event_type <> 'friend_request' or source_kind = 'friend_request')
    and (event_type <> 'friend_accepted' or source_kind = 'friend_accepted')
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
      'revision_requested', 'deliverable_approved', 'completion_submitted',
      'completion_approved'
    ) then 'deals'
    when p_event_type in (
      'campaign_announcement', 'campaign_room_message', 'new_application',
      'application_under_review', 'campaign_outreach_response',
      'application_withdrawn', 'application_passed'
    ) then 'campaigns'
    when p_event_type in (
      'creator_friend_message', 'circle_invite', 'friend_request',
      'friend_accepted'
    ) and p_role = 'creator' then 'community'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;
revoke all on function cosign_private.notification_category(text, text)
  from public, anon, authenticated;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_friend_requests;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_friend_requests(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_friend_requests(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.creator_friend_action_requests action
        on action.request_id = notification.source_message_id
        and action.target_user_id = notification.recipient_user_id
      join public.creator_friend_connections connection
        on connection.id = action.connection_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and connection.id is not null
        and p_actor <> action.actor_user_id
        and p_actor in (connection.user_low_id, connection.user_high_id)
        and action.target_user_id in (connection.user_low_id, connection.user_high_id)
        and (
          (
            notification.event_type = 'friend_request'
            and notification.source_kind = 'friend_request'
            and action.operation = 'send'
            and action.result_state = 'pending'
            and exists (
              select 1
              from cosign_private.creator_friend_request_events request_event
              where request_event.actor_user_id = action.actor_user_id
                and request_event.request_id = action.request_id
                and request_event.target_user_id = action.target_user_id
            )
            and notification.target_path =
              '/app/creator/community?friendBucket=incoming&connection='
              || connection.id::text || '&event=' || action.request_id::text
          )
          or (
            notification.event_type = 'friend_accepted'
            and notification.source_kind = 'friend_accepted'
            and action.operation = 'accept'
            and action.result_state = 'accepted'
            and notification.target_path =
              '/app/creator/community?friendBucket=friends&connection='
              || connection.id::text || '&event=' || action.request_id::text
          )
        )
        and exists (
          select 1 from public.creator_accounts account
          where account.user_id = p_actor
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create or replace function cosign_private.queue_notification_email()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_category text := cosign_private.notification_category(new.event_type, new.recipient_role);
  v_email_enabled boolean := false;
  v_categories jsonb;
begin
  -- Friend requests are in-app and optional push only, per the notification
  -- contract. They never enter the email outbox, regardless of preferences.
  if new.event_type in ('friend_request', 'friend_accepted') then
    return new;
  end if;
  if v_category is null then
    return new;
  end if;
  select coalesce(preference.email_enabled, false), preference.category_preferences
    into v_email_enabled, v_categories
    from public.notification_preferences preference
    where preference.user_id = new.recipient_user_id
      and preference.role = new.recipient_role;
  if not found or not v_email_enabled
      or coalesce((v_categories ->> v_category)::boolean, false) is not true then
    return new;
  end if;

  insert into cosign_private.notification_delivery_outbox (
    notification_id, recipient_user_id, recipient_role, channel, category
  ) values (
    new.id, new.recipient_user_id, new.recipient_role, 'email', v_category
  ) on conflict (notification_id, channel) do nothing;
  update public.in_app_notifications notification
    set email_state = 'pending'
    where notification.id = new.id;
  return new;
end;
$$;
revoke all on function cosign_private.queue_notification_email()
  from public, anon, authenticated;

create function cosign_private.record_creator_friend_action_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_event_type text;
  v_source_kind text;
  v_bucket text;
begin
  if new.connection_id is null then
    return new;
  end if;
  if new.operation = 'send' and new.result_state = 'pending'
      and exists (
        select 1 from cosign_private.creator_friend_request_events request_event
        where request_event.actor_user_id = new.actor_user_id
          and request_event.request_id = new.request_id
          and request_event.target_user_id = new.target_user_id
      ) then
    v_event_type := 'friend_request';
    v_source_kind := 'friend_request';
    v_bucket := 'incoming';
  elsif new.operation = 'accept' and new.result_state = 'accepted' then
    v_event_type := 'friend_accepted';
    v_source_kind := 'friend_accepted';
    v_bucket := 'friends';
  else
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    new.target_user_id, 'creator', v_event_type, v_source_kind,
    new.request_id, null, null, null,
    '/app/creator/community?friendBucket=' || v_bucket
      || '&connection=' || new.connection_id::text
      || '&event=' || new.request_id::text,
    new.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_creator_friend_action_notification()
  from public, anon, authenticated;
create trigger creator_friend_action_notify_recipient
  after insert on cosign_private.creator_friend_action_requests
  for each row execute function
    cosign_private.record_creator_friend_action_notification();

commit;

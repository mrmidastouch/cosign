-- Notify the Creator when the Brand approves completed work. The durable
-- notification records only the verified deal transition, never contract or
-- payment details. Existing approval behavior and settlement gates are intact.
-- Backfill: none; only newly approved completions create this notification.
-- Test: creator_completion_approved_notification.sql.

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
    'application_withdrawn', 'application_passed', 'completion_approved'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support',
        'application_passed'
      ))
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
    when p_event_type in ('creator_friend_message', 'circle_invite')
      and p_role = 'creator' then 'community'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;
revoke all on function cosign_private.notification_category(text, text)
  from public, anon, authenticated;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_creator_completion_approved;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_creator_completion_approved(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_creator_completion_approved(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.deal_completion_requests request
        on request.request_id = notification.source_message_id
      join public.deals deal on deal.id = request.deal_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'completion_approved'
        and notification.source_kind = 'completion'
        and notification.campaign_id = deal.campaign_id
        and notification.deal_id = deal.id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and deal.creator_user_id = p_actor
        and request.operation = 'approve_completion'
        and request.expected_stage = 'creator_marked_complete'
        and request.resulting_stage in ('approved', 'payment_due')
        and notification.target_path = '/deals/' || deal.id::text || '/messages'
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_creator_completion_approved_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_deal public.deals%rowtype;
begin
  if new.operation <> 'approve_completion'
      or new.expected_stage <> 'creator_marked_complete'
      or new.resulting_stage not in ('approved', 'payment_due') then
    return new;
  end if;

  select * into v_deal
    from public.deals deal
    where deal.id = new.deal_id;
  if not found then return new; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_deal.creator_user_id, 'creator', 'completion_approved', 'completion',
    new.request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '/messages', new.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_creator_completion_approved_notification()
  from public, anon, authenticated;
create trigger deal_completion_approved_notify_creator
  after insert on cosign_private.deal_completion_requests
  for each row execute function
    cosign_private.record_creator_completion_approved_notification();

commit;

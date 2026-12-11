-- Reclassify the first private-message alert for a Brand offer as a distinct
-- Creator invitation notice. It stays in-app only; an unmapped delivery
-- category intentionally prevents email and push from being queued.

begin;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'brand_outreach',
    'application_under_review', 'completion_submitted', 'support_ticket_reply',
    'application_withdrawn', 'application_passed', 'completion_approved',
    'friend_request', 'friend_accepted', 'circle_mention',
    'circle_join_request', 'circle_join_approved', 'circle_join_declined',
    'contract_for_review', 'campaign_post_linked', 'creator_payout_paid',
    'creator_payout_failed', 'payment_available', 'creator_contract_signed',
    'campaign_due_soon', 'campaign_deadline', 'completion_disputed',
    'dispute_response_received', 'dispute_resolved'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention',
    'circle_join_request', 'circle_join_decision', 'contract',
    'campaign_post_link', 'wallet_paid', 'wallet_failed',
    'wallet_payment_available', 'deadline', 'dispute', 'brand_outreach'
  ));

alter table public.in_app_notifications
  add constraint in_app_notifications_brand_outreach_shape check (
    (event_type <> 'brand_outreach' or (
      recipient_role = 'creator'
      and source_kind = 'brand_outreach'
      and campaign_id is not null
      and deal_id is not null
      and brand_workspace_id is not null
      and target_path = '/deals'
    ))
    and (source_kind <> 'brand_outreach' or event_type = 'brand_outreach')
  );

create function cosign_private.route_brand_outreach_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_offer_id uuid;
begin
  if new.event_type <> 'private_message'
      or new.source_kind <> 'private'
      or new.recipient_role <> 'creator'
      or new.deal_id is null then
    return new;
  end if;

  select offer.id into v_offer_id
    from public.deals deal
    join public.campaign_outreach_offers offer
      on offer.id = deal.outreach_offer_id
    where deal.id = new.deal_id
      and deal.campaign_id = new.campaign_id
      and deal.brand_workspace_id = new.brand_workspace_id
      and offer.creator_user_id = new.recipient_user_id
      and offer.initial_message_id = new.source_message_id
      and offer.state = 'sent';
  if v_offer_id is null then
    return new;
  end if;

  new.event_type := 'brand_outreach';
  new.source_kind := 'brand_outreach';
  new.source_message_id := v_offer_id;
  new.target_path := '/deals';
  return new;
end;
$$;
revoke all on function cosign_private.route_brand_outreach_notification()
  from public, anon, authenticated;

create trigger in_app_notification_route_brand_outreach
  before insert on public.in_app_notifications
  for each row execute function cosign_private.route_brand_outreach_notification();

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_brand_outreach;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_brand_outreach(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select case when exists (
    select 1 from public.in_app_notifications notification
    where notification.id = p_notification_id
      and notification.event_type = 'brand_outreach'
  ) then exists (
    select 1
    from public.in_app_notifications notification
    join public.deals deal
      on deal.id = notification.deal_id
    join public.campaign_outreach_offers offer
      on offer.id = deal.outreach_offer_id
    where notification.id = p_notification_id
      and notification.recipient_user_id = p_actor
      and notification.recipient_role = 'creator'
      and notification.event_type = 'brand_outreach'
      and notification.source_kind = 'brand_outreach'
      and notification.source_message_id = offer.id
      and notification.campaign_id = deal.campaign_id
      and notification.deal_id = deal.id
      and notification.brand_workspace_id = deal.brand_workspace_id
      and notification.target_path = '/deals'
      and deal.creator_user_id = p_actor
      and offer.creator_user_id = p_actor
      and offer.campaign_id = deal.campaign_id
      and offer.brand_workspace_id = deal.brand_workspace_id
  ) else cosign_private.can_read_in_app_notification_pre_brand_outreach(
    p_notification_id, p_actor
  ) end;
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

comment on function cosign_private.route_brand_outreach_notification() is
  'Turns the initial private-message alert for a sent Brand offer into one Creator-owned invitation notification. The event has no email or push category.';

commit;

-- Notify active Brand workspace members after the Creator countersigns a
-- contract. This creates an in-app notice only; email and push stay disabled.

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
    'campaign_post_linked', 'creator_payout_paid', 'creator_payout_failed',
    'payment_available', 'creator_contract_signed'
  ));

alter table public.in_app_notifications
  add constraint in_app_notifications_creator_contract_signed_shape check (
    event_type <> 'creator_contract_signed' or (
      recipient_role = 'brand' and source_kind = 'contract'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
      and target_path = (
        '/brand/contracts?workspace=' || brand_workspace_id::text
          || '&deal=' || deal_id::text
      )
    )
  );

alter table public.in_app_notifications
  add constraint in_app_notifications_contract_source_shape check (
    source_kind <> 'contract'
    or (recipient_role = 'creator' and event_type = 'contract_for_review')
    or (recipient_role = 'brand' and event_type = 'creator_contract_signed')
  );

-- Keep the feed's row-level security helper aligned with the new Brand event.
-- A notification is readable only while the user remains an active member of
-- the exact workspace and the source event is the Creator's signature for the
-- same deal. The previous helper continues to authorize all existing events.
alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_creator_contract_signed;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_creator_contract_signed(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_creator_contract_signed(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join public.brand_memberships membership
        on membership.workspace_id = notification.brand_workspace_id
        and membership.user_id = p_actor
        and membership.revoked_at is null
      join public.deals deal
        on deal.id = notification.deal_id
      join cosign_private.deal_contract_lifecycle_events signature_event
        on signature_event.deal_id = deal.id
        and signature_event.request_id = notification.source_message_id
        and signature_event.event_type = 'creator_signed'
        and signature_event.actor_user_id = deal.creator_user_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'brand'
        and notification.event_type = 'creator_contract_signed'
        and notification.source_kind = 'contract'
        and notification.campaign_id = deal.campaign_id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and notification.target_path = '/brand/contracts?workspace='
          || deal.brand_workspace_id::text || '&deal=' || deal.id::text
        and notification.created_at = signature_event.occurred_at
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_creator_contract_signed_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_deal public.deals%rowtype;
begin
  if new.event_type <> 'creator_signed' then
    return new;
  end if;

  select deal.* into v_deal
  from public.deals deal
  where deal.id = new.deal_id;

  if not found or v_deal.creator_user_id is distinct from new.actor_user_id then
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'creator_contract_signed', 'contract',
    new.request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/brand/contracts?workspace=' || v_deal.brand_workspace_id::text
      || '&deal=' || v_deal.id::text,
    new.occurred_at
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.revoked_at is null
  on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_creator_contract_signed_notification()
  from public, anon, authenticated;

create trigger deal_creator_contract_signed_notification
  after insert on cosign_private.deal_contract_lifecycle_events
  for each row execute function
    cosign_private.record_creator_contract_signed_notification();

comment on function cosign_private.record_creator_contract_signed_notification() is
  'Creates one in-app agreement notice for each active Brand workspace member when a Creator countersigns. No email or push delivery is configured.';

commit;

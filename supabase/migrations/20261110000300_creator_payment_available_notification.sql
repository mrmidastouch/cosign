-- A verified production payment credit creates a Creator in-app wallet notice.
-- No email/push category is registered here, and this never changes any
-- payment or withdrawal gate.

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
    'payment_available'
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
    'wallet_payment_available'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support', 'application_passed',
        'friend_request', 'friend_accepted', 'circle_mention',
        'circle_join_request', 'circle_join_decision', 'wallet_paid', 'wallet_failed',
        'wallet_payment_available'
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
    and (source_kind <> 'circle_mention' or (
      recipient_role = 'creator' and event_type = 'circle_mention'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle_join_request' or (
      recipient_role = 'creator' and event_type = 'circle_join_request'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle_join_decision' or (
      recipient_role = 'creator'
      and event_type in ('circle_join_approved', 'circle_join_declined')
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
    and (event_type <> 'application_withdrawn' or source_kind = 'application_withdrawal')
    and (event_type <> 'application_passed' or source_kind = 'application_passed')
    and (event_type not in ('completion_submitted', 'completion_approved')
      or source_kind = 'completion')
    and (source_kind not in ('wallet_paid', 'wallet_failed') or (
      recipient_role = 'creator'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
      and (
        (source_kind = 'wallet_paid' and event_type = 'creator_payout_paid')
        or (source_kind = 'wallet_failed' and event_type = 'creator_payout_failed')
      )
    ))
    and (event_type not in ('creator_payout_paid', 'creator_payout_failed')
      or source_kind in ('wallet_paid', 'wallet_failed'))
    and (source_kind <> 'wallet_payment_available' or (
      recipient_role = 'creator' and event_type = 'payment_available'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (event_type <> 'payment_available' or source_kind = 'wallet_payment_available')
  );

alter table public.in_app_notifications
  add constraint in_app_notifications_wallet_payment_available_shape check (
    (event_type <> 'payment_available' or (
      recipient_role = 'creator' and source_kind = 'wallet_payment_available'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
      and target_path = '/app/creator/office/wallet'
    ))
    and (source_kind <> 'wallet_payment_available' or (
      recipient_role = 'creator' and event_type = 'payment_available'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
      and target_path = '/app/creator/office/wallet'
    ))
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_payment_available;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_payment_available(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_payment_available(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.creator_wallet_ledger_entries entry
        on entry.id = notification.source_message_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'payment_available'
        and notification.source_kind = 'wallet_payment_available'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.target_path = '/app/creator/office/wallet'
        and entry.owner_user_id = p_actor
        and entry.entry_type = 'creator_payment'
        and entry.amount_minor > 0
        and notification.created_at = entry.created_at
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_creator_payment_available_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.owner_user_id is null or new.entry_type <> 'creator_payment'
      or new.amount_minor <= 0 then
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    new.owner_user_id, 'creator', 'payment_available',
    'wallet_payment_available', new.id, null, null, null,
    '/app/creator/office/wallet', new.created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_payment_available_notification()
  from public, anon, authenticated, service_role;
create trigger creator_payment_available_in_app_notification
  after insert on cosign_private.creator_wallet_ledger_entries
  for each row execute function
    cosign_private.record_creator_payment_available_notification();

comment on function cosign_private.record_creator_payment_available_notification() is
  'Creates one in-app wallet alert for an actual positive Creator campaign payment credit. The event has no email or push category and never releases or transfers funds.';

commit;

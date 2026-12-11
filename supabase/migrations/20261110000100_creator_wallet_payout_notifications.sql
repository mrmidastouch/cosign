-- Creator payout terminal states create owner-scoped in-app notices only.
-- Email and push remain unavailable for these events, and this does not
-- enable payout execution or change any money-movement gate.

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
    'campaign_post_linked', 'creator_payout_paid', 'creator_payout_failed'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_decision', 'contract', 'campaign_post_link',
    'wallet_paid', 'wallet_failed'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support', 'application_passed',
        'friend_request', 'friend_accepted', 'circle_mention',
        'circle_join_request', 'circle_join_decision', 'wallet_paid', 'wallet_failed'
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
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_creator_wallet_payout;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_creator_wallet_payout(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_creator_wallet_payout(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.creator_wallet_withdrawal_requests withdrawal
        on withdrawal.withdrawal_id = notification.source_message_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.target_path = '/app/creator/office/wallet'
        and withdrawal.owner_user_id = p_actor
        and (
          (notification.event_type = 'creator_payout_paid'
            and notification.source_kind = 'wallet_paid')
          or (notification.event_type = 'creator_payout_failed'
            and notification.source_kind = 'wallet_failed')
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_creator_wallet_payout_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_event_type text;
  v_source_kind text;
begin
  if new.owner_user_id is null
      or new.payout_state not in ('paid', 'failed')
      or old.payout_state is not distinct from new.payout_state then
    return new;
  end if;

  v_event_type := 'creator_payout_' || new.payout_state;
  v_source_kind := 'wallet_' || new.payout_state;
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    new.owner_user_id, 'creator', v_event_type, v_source_kind,
    new.withdrawal_id, null, null, null,
    '/app/creator/office/wallet', pg_catalog.clock_timestamp()
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_creator_wallet_payout_notification()
  from public, anon, authenticated;
create trigger creator_wallet_payout_in_app_notification
  after update of payout_state on cosign_private.creator_wallet_withdrawal_requests
  for each row execute function
    cosign_private.record_creator_wallet_payout_notification();

comment on function cosign_private.record_creator_wallet_payout_notification() is
  'Creates one owner-scoped in-app notification per Creator withdrawal terminal state. The event has no email or push category and never initiates money movement.';

commit;

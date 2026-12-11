-- Let a Creator know when a Brand passes on their campaign application.
-- Backfill: none; this adds notices only for pass decisions made after deploy.
-- RLS: only the application owner may read the exact notification via the
-- existing role-scoped feed; notification rows and the decision ledger remain
-- unavailable for direct client reads/writes.
-- Repair: forward-only. Existing application decisions are not replayed.
-- Test: creator_application_passed_notification.sql.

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
    'application_withdrawn', 'application_passed'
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
      recipient_role = 'brand' and event_type = 'completion_submitted'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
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

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_application_passed;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_application_passed(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_application_passed(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join public.campaign_applications application
        on application.id = notification.source_message_id
      join public.campaigns campaign
        on campaign.id = application.campaign_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'application_passed'
        and notification.source_kind = 'application_passed'
        and notification.campaign_id = application.campaign_id
        and notification.deal_id is null
        and notification.brand_workspace_id = campaign.brand_workspace_id
        and application.creator_user_id = p_actor
        and application.state = 'passed'
        and notification.target_path = '/board/campaigns/'
          || application.campaign_id::text || '?version='
          || application.campaign_version::text
        and exists (
          select 1 from cosign_private.application_decision_requests request
          where request.application_id = application.id
            and request.operation = 'pass'
            and request.resulting_state = 'passed'
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_application_passed_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_application public.campaign_applications%rowtype;
begin
  if new.operation <> 'pass' then return new; end if;

  select * into v_application
    from public.campaign_applications application
    where application.id = new.application_id
      and application.state = 'passed';
  if not found then return new; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select v_application.creator_user_id, 'creator', 'application_passed',
    'application_passed', v_application.id, v_application.campaign_id,
    null, campaign.brand_workspace_id,
    '/board/campaigns/' || v_application.campaign_id::text || '?version='
      || v_application.campaign_version::text,
    new.created_at
  from public.campaigns campaign
  where campaign.id = v_application.campaign_id
  on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.record_application_passed_notification()
  from public, anon, authenticated;
create trigger application_passed_notify_creator
  after insert on cosign_private.application_decision_requests
  for each row execute function
    cosign_private.record_application_passed_notification();

commit;

-- Notify active Brand members when a Creator submits deal completion.
-- This is a durable in-app event only; push and email remain unconfigured.
-- No provider, settlement, or legal behavior changes in this migration.

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response',
    'application_under_review', 'completion_submitted'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in ('friend', 'circle', 'application_review'))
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
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_completion;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_completion(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_completion(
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
        and notification.recipient_role = 'brand'
        and notification.event_type = 'completion_submitted'
        and notification.source_kind = 'completion'
        and notification.campaign_id = deal.campaign_id
        and notification.deal_id = deal.id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and request.actor_user_id = deal.creator_user_id
        and request.operation = 'mark_complete'
        and request.resulting_stage = 'creator_marked_complete'
        and exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = p_actor
            and membership.revoked_at is null
        )
        and notification.target_path = '/brand/inbox/' || deal.id::text
          || '?workspace=' || deal.brand_workspace_id::text
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_deal_completion_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_deal public.deals%rowtype;
begin
  if new.operation <> 'mark_complete' then return new; end if;

  select * into v_deal from public.deals deal
    where deal.id = new.deal_id
      and deal.creator_user_id = new.actor_user_id
      and deal.stage = 'creator_marked_complete';
  if not found then return new; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'completion_submitted', 'completion',
    new.request_id, v_deal.campaign_id, v_deal.id,
    v_deal.brand_workspace_id,
    '/brand/inbox/' || v_deal.id::text || '?workspace='
      || v_deal.brand_workspace_id::text,
    new.created_at
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.revoked_at is null
  on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_deal_completion_notification()
  from public, anon, authenticated;

create trigger deal_completion_record_brand_notification
  after insert on cosign_private.deal_completion_requests
  for each row execute function cosign_private.record_deal_completion_notification();

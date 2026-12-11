-- Let an active Brand member explicitly take ownership of reviewing a
-- submitted application. The transition is one-way; Accept and Pass remain
-- available from under_review. Retries use the private decision ledger.
-- Backfill: none. Existing states and decisions remain unchanged.
-- RLS: authenticated active Brand membership is checked in the definer RPC;
-- application and decision tables remain unavailable for direct writes.
-- Repair: forward-only. No undo is exposed because no review rewind rule exists.
-- Test: mark_campaign_application_under_review.sql covers grants, membership,
-- workspace/version/state checks, idempotency, audit, notification, and
-- terminal conflicts.

-- Extend the existing server-only notification feed with a safe Creator event.
-- The target opens the exact published brief version attached to the application;
-- no pitch, connected-account, or review data is copied into the notification.
alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response',
    'application_under_review'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review'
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
  );

-- Retain all existing membership, accepted-deal, friendship, and invitation
-- checks; allow the Creator to read this event only while they own its source
-- application and the exact campaign/version target is intact.
alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_application_review;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_application_review(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_application_review(
      p_notification_id, p_actor
    )
    or exists (
      select 1 from public.in_app_notifications notification
      join public.campaign_applications application
        on application.id = notification.source_message_id
      join public.campaigns campaign
        on campaign.id = application.campaign_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'application_under_review'
        and notification.source_kind = 'application_review'
        and notification.campaign_id = application.campaign_id
        and notification.deal_id is null
        and notification.brand_workspace_id = campaign.brand_workspace_id
        and application.creator_user_id = p_actor
        and notification.target_path = '/board/campaigns/'
          || application.campaign_id::text || '?version='
          || application.campaign_version::text
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.record_application_under_review_notification(
  p_application_id uuid, p_created_at timestamptz
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_application public.campaign_applications%rowtype;
begin
  select * into v_application
    from public.campaign_applications application
    where application.id = p_application_id
      and application.state = 'under_review';
  if not found then return; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_application.creator_user_id, 'creator', 'application_under_review',
    'application_review', v_application.id, v_application.campaign_id, null,
    (select campaign.brand_workspace_id from public.campaigns campaign
      where campaign.id = v_application.campaign_id),
    '/board/campaigns/' || v_application.campaign_id::text || '?version='
      || v_application.campaign_version::text,
    p_created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
end;
$$;
revoke all on function
  cosign_private.record_application_under_review_notification(uuid, timestamptz)
  from public, anon, authenticated;

create function cosign_private.record_application_under_review_from_decision()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.operation = 'mark_under_review' then
    perform cosign_private.record_application_under_review_notification(
      new.application_id, new.created_at
    );
  end if;
  return new;
end;
$$;
revoke all on function
  cosign_private.record_application_under_review_from_decision()
  from public, anon, authenticated;
create trigger application_review_record_creator_notification
  after insert on cosign_private.application_decision_requests
  for each row execute function
    cosign_private.record_application_under_review_from_decision();

alter table cosign_private.application_decision_requests
  drop constraint application_decision_requests_outcome_check;
alter table cosign_private.application_decision_requests
  add constraint application_decision_requests_outcome_check check (
    (operation = 'pass' and resulting_state = 'passed' and deal_id is null)
    or (operation = 'accept' and resulting_state = 'accepted'
      and deal_id is not null)
    or (operation = 'mark_under_review'
      and resulting_state = 'under_review' and deal_id is null)
  );

create function public.mark_campaign_application_under_review(
  p_application_id uuid,
  p_brand_workspace_id uuid,
  p_campaign_version integer,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns public.cosign_application_state
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_application public.campaign_applications%rowtype;
  v_workspace_id uuid;
  v_prior cosign_private.application_decision_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_application_id is null or p_brand_workspace_id is null
      or p_campaign_version is null or p_campaign_version < 1
      or p_request_id is null or p_expected_state is distinct from 'submitted' then
    raise exception 'invalid_application_review_request' using errcode = '22023';
  end if;

  -- Serialize review and decision operations for this one application.
  select * into v_application from public.campaign_applications application
    where application.id = p_application_id for update;
  if v_application.id is null then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  select campaign.brand_workspace_id into v_workspace_id
    from public.campaigns campaign
    where campaign.id = v_application.campaign_id;
  if v_workspace_id is null or v_workspace_id <> p_brand_workspace_id
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      ) then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  if v_application.campaign_version <> p_campaign_version then
    raise exception 'application_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_prior from cosign_private.application_decision_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.application_id <> p_application_id
        or v_prior.operation <> 'mark_under_review'
        or v_prior.expected_state <> p_expected_state then
      raise exception 'application_decision_request_conflict' using errcode = '23505';
    end if;
    return v_prior.resulting_state;
  end if;

  if v_application.state <> p_expected_state then
    raise exception 'application_decision_state_conflict' using errcode = 'P0001';
  end if;

  update public.campaign_applications
    set state = 'under_review'
    where id = p_application_id
      and campaign_version = p_campaign_version
      and state = p_expected_state;
  if not found then
    raise exception 'application_decision_state_conflict' using errcode = 'P0001';
  end if;

  insert into cosign_private.application_decision_requests (
    actor_user_id, request_id, application_id, operation,
    expected_state, resulting_state, deal_id
  ) values (
    v_actor, p_request_id, p_application_id, 'mark_under_review',
    p_expected_state, 'under_review', null
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_marked_under_review', 'application',
    p_application_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', v_application.campaign_id,
      'campaign_version', v_application.campaign_version,
      'prior_state', p_expected_state,
      'resulting_state', 'under_review'
    )
  );
  return 'under_review';
end;
$$;
revoke all on function public.mark_campaign_application_under_review(
  uuid, uuid, integer, public.cosign_application_state, uuid
) from public, anon, authenticated;
grant execute on function public.mark_campaign_application_under_review(
  uuid, uuid, integer, public.cosign_application_state, uuid
) to authenticated;

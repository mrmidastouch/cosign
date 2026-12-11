-- Let a Creator withdraw a pending campaign application without direct table
-- writes. The transition is expected-state guarded, exactly retryable, audited,
-- and notifies active Brand members without copying the application pitch.
-- Backfill: none; existing states and decisions remain unchanged.
-- RLS: the private decision ledger stays inaccessible to clients; the RPC
-- validates the authenticated application owner before reading the retry key.
-- Repair: forward-only; withdrawal is terminal and cannot be reversed.
-- Test: creator_campaign_application_withdrawal.sql.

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
    'application_withdrawn'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support'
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
      'application_withdrawn'
    ) then 'campaigns'
    when p_event_type in ('creator_friend_message', 'circle_invite')
      and p_role = 'creator' then 'community'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_application_withdrawal;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_application_withdrawal(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_application_withdrawal(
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
        and notification.recipient_role = 'brand'
        and notification.event_type = 'application_withdrawn'
        and notification.source_kind = 'application_withdrawal'
        and notification.campaign_id = application.campaign_id
        and notification.deal_id is null
        and notification.brand_workspace_id = campaign.brand_workspace_id
        and application.state = 'withdrawn_by_creator'
        and notification.target_path = '/brand/campaigns/'
          || application.campaign_id::text || '/applicants/'
          || application.id::text || '?workspace='
          || campaign.brand_workspace_id::text
        and exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = campaign.brand_workspace_id
            and membership.user_id = p_actor
            and membership.revoked_at is null
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

alter table cosign_private.application_decision_requests
  drop constraint application_decision_requests_outcome_check;
alter table cosign_private.application_decision_requests
  add constraint application_decision_requests_outcome_check check (
    (operation = 'pass' and resulting_state = 'passed' and deal_id is null)
    or (operation = 'accept' and resulting_state = 'accepted'
      and deal_id is not null)
    or (operation = 'mark_under_review'
      and resulting_state = 'under_review' and deal_id is null)
    or (operation = 'withdraw'
      and resulting_state = 'withdrawn_by_creator' and deal_id is null)
  );

create function cosign_private.record_application_withdrawal_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_application public.campaign_applications%rowtype;
begin
  if new.operation <> 'withdraw' then return new; end if;

  select * into v_application
    from public.campaign_applications application
    where application.id = new.application_id
      and application.creator_user_id = new.actor_user_id
      and application.state = 'withdrawn_by_creator';
  if not found then return new; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'application_withdrawn',
    'application_withdrawal', v_application.id, v_application.campaign_id,
    null, campaign.brand_workspace_id,
    '/brand/campaigns/' || v_application.campaign_id::text
      || '/applicants/' || v_application.id::text || '?workspace='
      || campaign.brand_workspace_id::text,
    new.created_at
  from public.campaigns campaign
  join public.brand_memberships membership
    on membership.workspace_id = campaign.brand_workspace_id
  where campaign.id = v_application.campaign_id
    and membership.revoked_at is null
    and membership.user_id <> v_application.creator_user_id
  on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.record_application_withdrawal_notification()
  from public, anon, authenticated;
create trigger application_withdrawal_notify_brand
  after insert on cosign_private.application_decision_requests
  for each row execute function
    cosign_private.record_application_withdrawal_notification();

create function public.withdraw_campaign_application(
  p_application_id uuid,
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
  v_prior cosign_private.application_decision_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_application_id is null or p_campaign_version is null
      or p_campaign_version < 1 or p_request_id is null
      or p_expected_state is null
      or p_expected_state not in ('submitted', 'under_review') then
    raise exception 'invalid_application_withdrawal' using errcode = '22023';
  end if;

  select * into v_application
    from public.campaign_applications application
    where application.id = p_application_id for update;
  if v_application.id is null or v_application.creator_user_id <> v_actor then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;
  if v_application.campaign_version <> p_campaign_version then
    raise exception 'application_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_prior
    from cosign_private.application_decision_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.application_id <> p_application_id
        or v_prior.operation <> 'withdraw'
        or v_prior.expected_state <> p_expected_state then
      raise exception 'application_withdrawal_request_conflict'
        using errcode = '23505';
    end if;
    if v_application.state <> v_prior.resulting_state then
      raise exception 'application_withdrawal_state_conflict'
        using errcode = 'P0001';
    end if;
    return v_prior.resulting_state;
  end if;

  if v_application.state <> p_expected_state then
    raise exception 'application_withdrawal_state_conflict'
      using errcode = 'P0001';
  end if;

  update public.campaign_applications
    set state = 'withdrawn_by_creator'
    where id = p_application_id
      and campaign_version = p_campaign_version
      and state = p_expected_state;
  if not found then
    raise exception 'application_withdrawal_state_conflict'
      using errcode = 'P0001';
  end if;

  insert into cosign_private.application_decision_requests (
    actor_user_id, request_id, application_id, operation,
    expected_state, resulting_state, deal_id
  ) values (
    v_actor, p_request_id, p_application_id, 'withdraw',
    p_expected_state, 'withdrawn_by_creator', null
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_withdrawn', 'application',
    p_application_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', v_application.campaign_id,
      'campaign_version', v_application.campaign_version,
      'prior_state', p_expected_state,
      'resulting_state', 'withdrawn_by_creator'
    )
  );
  return 'withdrawn_by_creator';
end;
$$;
revoke all on function public.withdraw_campaign_application(
  uuid, integer, public.cosign_application_state, uuid
) from public, anon, authenticated;
grant execute on function public.withdraw_campaign_application(
  uuid, integer, public.cosign_application_state, uuid
) to authenticated;

commit;

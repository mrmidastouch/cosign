-- Materialize in-app Creator deal-deadline and Brand application-deadline
-- reminders when the relevant deadline is within 24 hours. The app calls these
-- owner/workspace-scoped RPCs on Desk refresh; no scheduler, email, or push is
-- enabled by this migration.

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
    'payment_available', 'creator_contract_signed', 'campaign_due_soon',
    'campaign_deadline'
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
    'wallet_payment_available', 'deadline'
  ));

alter table public.in_app_notifications
  add constraint in_app_notifications_deadline_shape check (
    (event_type <> 'campaign_due_soon' or (
      recipient_role = 'creator' and source_kind = 'deadline'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
      and source_message_id = deal_id
      and target_path = '/deals/' || deal_id::text
    ))
    and (event_type <> 'campaign_deadline' or (
      recipient_role = 'brand' and source_kind = 'deadline'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
      and source_message_id = campaign_id
      and target_path = '/brand/campaigns/' || campaign_id::text
        || '/applicants?workspace=' || brand_workspace_id::text
    ))
    and (source_kind <> 'deadline' or (
      (recipient_role = 'creator' and event_type = 'campaign_due_soon'
        and campaign_id is not null and deal_id is not null
        and brand_workspace_id is not null
        and source_message_id = deal_id
        and target_path = '/deals/' || deal_id::text)
      or
      (recipient_role = 'brand' and event_type = 'campaign_deadline'
        and campaign_id is not null and deal_id is null
        and brand_workspace_id is not null
        and source_message_id = campaign_id
        and target_path = '/brand/campaigns/' || campaign_id::text
          || '/applicants?workspace=' || brand_workspace_id::text)
    ))
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_creator_deadline;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_creator_deadline(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_creator_deadline(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join public.deals deal on deal.id = notification.deal_id
      join public.campaign_versions version
        on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'campaign_due_soon'
        and notification.source_kind = 'deadline'
        and notification.source_message_id = deal.id
        and notification.campaign_id = deal.campaign_id
        and notification.deal_id = deal.id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and deal.creator_user_id = p_actor
        and notification.target_path = '/deals/' || deal.id::text
        and notification.created_at >= version.due_at - interval '24 hours'
        and notification.created_at < version.due_at
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join public.campaigns campaign
        on campaign.id = notification.campaign_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'brand'
        and notification.event_type = 'campaign_deadline'
        and notification.source_kind = 'deadline'
        and notification.source_message_id = campaign.id
        and notification.campaign_id = campaign.id
        and notification.deal_id is null
        and notification.brand_workspace_id = campaign.brand_workspace_id
        and notification.target_path = '/brand/campaigns/' || campaign.id::text
          || '/applicants?workspace=' || campaign.brand_workspace_id::text
        and exists (
          select 1
          from public.brand_memberships membership
          where membership.workspace_id = campaign.brand_workspace_id
            and membership.user_id = p_actor
            and membership.revoked_at is null
            and (
              membership.role = 'owner'
              or exists (
                select 1
                from public.brand_workspace_member_access access
                join public.brand_workspace_campaign_assignments assignment
                  on assignment.workspace_id = access.workspace_id
                  and assignment.user_id = access.user_id
                  and assignment.campaign_id = campaign.id
                where access.workspace_id = membership.workspace_id
                  and access.user_id = membership.user_id
                  and access.can_view_campaigns
                  and access.can_review_applications
              )
            )
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create function public.materialize_my_creator_deadline_notifications()
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_created integer := 0;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  with inserted as (
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
    select deal.creator_user_id, 'creator', 'campaign_due_soon', 'deadline',
      deal.id, deal.campaign_id, deal.id, deal.brand_workspace_id,
      '/deals/' || deal.id::text, v_now
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    where deal.creator_user_id = v_actor
      and deal.stage = 'in_progress'::public.cosign_deal_stage
      and version.due_at > v_now
      and version.due_at <= v_now + interval '24 hours'
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing
    returning id
  )
  select pg_catalog.count(*)::integer into v_created from inserted;

  return v_created;
end;
$$;
revoke all on function public.materialize_my_creator_deadline_notifications()
  from public, anon;
grant execute on function public.materialize_my_creator_deadline_notifications()
  to authenticated;

comment on function public.materialize_my_creator_deadline_notifications() is
  'Creates at most one in-app Creator reminder per in-progress deal when its pinned campaign deadline is within 24 hours. It does not schedule background, push, or email delivery.';

create function public.materialize_my_brand_campaign_deadline_notifications(
  p_workspace_id uuid
)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_created integer := 0;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null
     or not cosign_private.brand_workspace_member_has_permission(
       p_workspace_id, v_actor, 'view_campaigns', null
     ) then
    raise exception 'brand_workspace_unavailable' using errcode = '42501';
  end if;

  with inserted as (
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
    select membership.user_id, 'brand', 'campaign_deadline', 'deadline',
      campaign.id, campaign.id, null, campaign.brand_workspace_id,
      '/brand/campaigns/' || campaign.id::text || '/applicants?workspace='
        || campaign.brand_workspace_id::text,
      v_now
    from public.campaigns campaign
    join public.brand_memberships membership
      on membership.workspace_id = campaign.brand_workspace_id
      and membership.revoked_at is null
    where campaign.brand_workspace_id = p_workspace_id
      and campaign.state = 'published'::public.cosign_campaign_state
      and campaign.application_intake = 'open'::public.cosign_application_intake
      and campaign.applications_close_at > v_now
      and campaign.applications_close_at <= v_now + interval '24 hours'
      and (
        membership.role = 'owner'
        or exists (
          select 1
          from public.brand_workspace_member_access access
          join public.brand_workspace_campaign_assignments assignment
            on assignment.workspace_id = access.workspace_id
            and assignment.user_id = access.user_id
            and assignment.campaign_id = campaign.id
          where access.workspace_id = membership.workspace_id
            and access.user_id = membership.user_id
            and access.can_view_campaigns
            and access.can_review_applications
        )
      )
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing
    returning id
  )
  select pg_catalog.count(*)::integer into v_created from inserted;

  return v_created;
end;
$$;
revoke all on function public.materialize_my_brand_campaign_deadline_notifications(uuid)
  from public, anon;
grant execute on function public.materialize_my_brand_campaign_deadline_notifications(uuid)
  to authenticated;

comment on function public.materialize_my_brand_campaign_deadline_notifications(uuid) is
  'Creates at most one in-app reminder per open published campaign and assigned Brand reviewer when applications close within 24 hours. No background, push, or email delivery is scheduled.';

commit;

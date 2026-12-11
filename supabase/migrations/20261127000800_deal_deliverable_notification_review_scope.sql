-- Deliverable alerts use the same campaign review scope as submitted work.
begin;

-- The Creator can submit on behalf of their own deal. Recipient eligibility
-- checks the Brand member independently of the Creator's authenticated ID.
create function cosign_private.brand_member_can_receive_deliverable_alerts(
  p_workspace_id uuid, p_user_id uuid, p_campaign_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_user_id
      and membership.revoked_at is null
      and (
        membership.role = 'owner'
        or exists (
          select 1
          from public.brand_workspace_member_access access
          join public.brand_workspace_campaign_assignments assignment
            on assignment.workspace_id = access.workspace_id
            and assignment.user_id = access.user_id
            and assignment.campaign_id = p_campaign_id
          where access.workspace_id = membership.workspace_id
            and access.user_id = membership.user_id
            and access.can_approve_deliverables
        )
      )
  );
$$;
revoke all on function
  cosign_private.brand_member_can_receive_deliverable_alerts(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

create or replace function cosign_private.record_deliverable_notification(
  p_event_type text, p_request_id uuid, p_deal_id uuid,
  p_deliverable_id uuid, p_recipient_role text
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_deal public.deals%rowtype;
begin
  if p_event_type not in (
      'deliverable_submitted', 'revision_requested', 'deliverable_approved'
    ) or p_recipient_role not in ('brand', 'creator') then
    raise exception 'invalid_deliverable_notification'
      using errcode = '22023';
  end if;
  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null or not exists (
      select 1 from public.deal_deliverables item
      where item.id = p_deliverable_id and item.deal_id = v_deal.id
    ) then
    return;
  end if;

  if p_recipient_role = 'creator' then
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    ) values (
      v_deal.creator_user_id, 'creator', p_event_type, 'deliverable',
      p_request_id, v_deal.campaign_id, v_deal.id,
      v_deal.brand_workspace_id,
      '/deals/' || v_deal.id::text || '#deliverable-' || p_deliverable_id::text,
      now()
    ) on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
  else
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
      select membership.user_id, 'brand', p_event_type, 'deliverable',
        p_request_id, v_deal.campaign_id, v_deal.id,
        v_deal.brand_workspace_id,
        '/brand/inbox/' || v_deal.id::text || '?workspace='
          || v_deal.brand_workspace_id::text || '#deliverable-'
          || p_deliverable_id::text,
        now()
      from public.brand_memberships membership
      where membership.workspace_id = v_deal.brand_workspace_id
        and membership.revoked_at is null
        and membership.user_id <> v_deal.creator_user_id
        and cosign_private.brand_member_can_receive_deliverable_alerts(
          v_deal.brand_workspace_id, membership.user_id, v_deal.campaign_id
        )
    on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
  end if;
end;
$$;
revoke all on function cosign_private.record_deliverable_notification(
  text, uuid, uuid, uuid, text
) from public, anon, authenticated;

-- Recheck saved alerts with the current permission when listing, counting,
-- marking read, or preparing an already queued delivery.
alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_deliverable_review_scope;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_deliverable_review_scope(uuid, uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_deliverable_review_scope(
    p_notification_id, p_actor
  ) and not exists (
    select 1
    from public.in_app_notifications notice
    where notice.id = p_notification_id
      and notice.recipient_role = 'brand'
      and notice.source_kind = 'deliverable'
      and notice.event_type = 'deliverable_submitted'
      and not exists (
        select 1 from public.deals deal
        where deal.id = notice.deal_id
          and deal.campaign_id = notice.campaign_id
          and deal.brand_workspace_id = notice.brand_workspace_id
          and cosign_private.brand_member_can_receive_deliverable_alerts(
            deal.brand_workspace_id, p_actor, deal.campaign_id
          )
      )
  );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated, service_role;

commit;

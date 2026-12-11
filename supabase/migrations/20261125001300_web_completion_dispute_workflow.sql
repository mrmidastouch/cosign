-- Web filing eligibility, exact dispute receipts and notice routing.
begin;

create function public.list_my_disputable_deal_deliverables(
  p_deal_id uuid,
  p_workspace_id uuid
)
returns table (deliverable_id uuid, title text, current_version integer)
language sql stable security definer set search_path = ''
as $$
  select item.id, item.title, item.current_version
  from public.deals deal
  join public.deal_deliverables item on item.deal_id = deal.id
  where deal.id = p_deal_id and deal.brand_workspace_id = p_workspace_id
    and deal.stage = 'creator_marked_complete'
    and cosign_private.brand_workspace_member_has_permission(
      deal.brand_workspace_id, auth.uid(), 'approve_deliverables', deal.campaign_id
    )
    and cosign_private.deal_completion_dispute_contract_ready(deal.id)
    and not exists (
      select 1 from public.deal_deliverables other_item
      where other_item.deal_id = deal.id and other_item.state <> 'approved'
    )
    and item.state = 'approved' and item.current_version > 0
    and not exists (
      select 1 from cosign_private.deal_completion_disputes dispute
      where dispute.deal_id = deal.id and (
        dispute.status in ('open', 'creator_responded') or (
          dispute.contract_version = deal.current_contract_version
          and dispute.deliverable_id = item.id
          and dispute.deliverable_version = item.current_version
          and dispute.outcome = 'creator_upheld'
        )
      )
    )
  order by item.position, item.id
$$;
revoke all on function public.list_my_disputable_deal_deliverables(uuid, uuid) from public, anon;
grant execute on function public.list_my_disputable_deal_deliverables(uuid, uuid) to authenticated;

-- Reconcile only the caller's exact committed operation and current access.
-- The receipt contains no party-authored narrative or staff identity.
create function public.get_my_deal_completion_dispute_receipt(
  p_deal_id uuid,
  p_operation text,
  p_request_id uuid
)
returns table (dispute_id uuid, resulting_status text, resulting_stage public.cosign_deal_stage)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null or p_operation is null
      or p_operation not in ('file', 'respond', 'resolve') then
    raise exception 'invalid_deal_completion_dispute_receipt' using errcode = '22023';
  end if;
  if p_operation = 'resolve' then
    perform cosign_private.require_staff_capability('staff_access:manage');
  elsif not exists (
    select 1 from public.deals deal where deal.id = p_deal_id and (
      (p_operation = 'respond' and deal.creator_user_id = v_actor) or
      (p_operation = 'file' and cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, v_actor, 'approve_deliverables', deal.campaign_id
      ))
    )
  ) then
    raise exception 'deal_completion_dispute_unavailable' using errcode = '42501';
  end if;
  return query
    select request.dispute_id, request.resulting_status, request.resulting_stage
    from cosign_private.deal_completion_dispute_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id
      and request.deal_id = p_deal_id and request.operation = p_operation;
end;
$$;
revoke all on function public.get_my_deal_completion_dispute_receipt(uuid, text, uuid) from public, anon;
grant execute on function public.get_my_deal_completion_dispute_receipt(uuid, text, uuid) to authenticated;

-- A notification can outlive the current case. Open the case that produced
-- it and recheck the recipient's current party/workspace access.
create function public.get_my_notified_deal_completion_dispute(
  p_deal_id uuid,
  p_notification_id uuid
)
returns table (
  dispute_id uuid, deal_id uuid, status text, version integer, reason_code text,
  brand_statement text, deliverable_id uuid, deliverable_title text, deliverable_version integer,
  creator_response text, outcome text, resolution_summary text, filed_at timestamptz,
  responded_at timestamptz, resolved_at timestamptz,
  creator_response_deadline_at timestamptz, creator_can_respond boolean
)
language sql stable security definer set search_path = ''
as $$
  select dispute.id, dispute.deal_id, dispute.status, dispute.version, dispute.reason_code,
    dispute.brand_statement, dispute.deliverable_id, item.title, dispute.deliverable_version,
    dispute.creator_response, dispute.outcome, dispute.resolution_summary, dispute.filed_at,
    dispute.responded_at, dispute.resolved_at, dispute.filed_at + interval '168 hours',
    dispute.status = 'open' and dispute.creator_response is null
      and dispute.filed_at > pg_catalog.statement_timestamp() - interval '168 hours'
  from public.in_app_notifications notification
  join cosign_private.deal_completion_disputes dispute on dispute.deal_id = notification.deal_id
    and notification.source_message_id = case notification.event_type
      when 'completion_disputed' then dispute.filed_request_id
      when 'dispute_response_received' then dispute.response_request_id
      when 'dispute_resolved' then dispute.resolution_request_id
    end
  join public.deal_deliverables item on item.id = dispute.deliverable_id and item.deal_id = dispute.deal_id
  where notification.id = p_notification_id and notification.deal_id = p_deal_id
    and notification.recipient_user_id = auth.uid() and notification.source_kind = 'dispute'
    and cosign_private.can_read_in_app_notification(notification.id, auth.uid())
  limit 1
$$;
revoke all on function public.get_my_notified_deal_completion_dispute(uuid, uuid) from public, anon;
grant execute on function public.get_my_notified_deal_completion_dispute(uuid, uuid) to authenticated;

-- The mutation actor is the Creator or Staff. The actor-bound Brand guard
-- cannot choose a different recipient. Use the recipient's actual grants.
create function cosign_private.notify_brand_completion_dispute_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_event text;
  v_request_id uuid;
  v_occurred_at timestamptz;
begin
  if new.status = 'creator_responded' then
    v_event := 'dispute_response_received';
    v_request_id := new.response_request_id;
    v_occurred_at := new.responded_at;
  elsif new.status in ('creator_upheld', 'brand_upheld') then
    v_event := 'dispute_resolved';
    v_request_id := new.resolution_request_id;
    v_occurred_at := new.resolved_at;
  else
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id, target_path, created_at
  )
  select membership.user_id, 'brand', v_event, 'dispute', v_request_id,
    deal.campaign_id, deal.id, deal.brand_workspace_id,
    '/brand/inbox/' || deal.id::text || '?workspace=' || deal.brand_workspace_id::text, v_occurred_at
  from public.deals deal
  join public.brand_memberships membership on membership.workspace_id = deal.brand_workspace_id
  where deal.id = new.deal_id and deal.brand_workspace_id = new.brand_workspace_id
    and membership.revoked_at is null
    and (membership.role = 'owner' or exists (
      select 1 from public.brand_workspace_member_access access
      join public.brand_workspace_campaign_assignments assignment
        on assignment.workspace_id = access.workspace_id and assignment.user_id = access.user_id
        and assignment.campaign_id = deal.campaign_id
      where access.workspace_id = membership.workspace_id and access.user_id = membership.user_id
        and access.can_approve_deliverables
    ))
  on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.notify_brand_completion_dispute_update()
  from public, anon, authenticated, service_role;

create trigger deal_completion_dispute_brand_notice
  after update of status on cosign_private.deal_completion_disputes
  for each row when (old.status is distinct from new.status)
  execute function cosign_private.notify_brand_completion_dispute_update();

commit;

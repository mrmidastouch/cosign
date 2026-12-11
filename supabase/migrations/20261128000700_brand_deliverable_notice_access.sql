begin;

-- A notification can open an assigned review without granting access to the
-- contract, campaign budget, or payment record.
create function public.can_open_my_brand_deliverable_notice(
  p_notification_id uuid,
  p_workspace_id uuid,
  p_deal_id uuid,
  p_deliverable_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.in_app_notifications notice
    join public.deals deal
      on deal.id = notice.deal_id
      and deal.campaign_id = notice.campaign_id
      and deal.brand_workspace_id = notice.brand_workspace_id
    join public.deal_deliverables item on item.id = p_deliverable_id and item.deal_id = deal.id
    where notice.id = p_notification_id
      and notice.recipient_user_id = auth.uid()
      and notice.recipient_role = 'brand'
      and notice.source_kind = 'deliverable'
      and notice.event_type = 'deliverable_submitted'
      and deal.id = p_deal_id
      and deal.brand_workspace_id = p_workspace_id
      and notice.target_path = '/brand/inbox/' || deal.id::text || '?workspace='
        || deal.brand_workspace_id::text || '#deliverable-' || item.id::text
      and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
  );
$$;

revoke all on function public.can_open_my_brand_deliverable_notice(uuid, uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.can_open_my_brand_deliverable_notice(uuid, uuid, uuid, uuid)
  to authenticated;

commit;

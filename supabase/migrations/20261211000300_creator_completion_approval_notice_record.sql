-- Open the original Brand approval from the Creator's in-app notice.
begin;

create function public.get_my_creator_completion_approval_notice_record(
  p_notification_id uuid, p_deal_id uuid, p_completion_request_id uuid
)
returns table (
  notification_id uuid,
  deal_id uuid,
  completion_request_id uuid,
  contract_version integer,
  approved_at timestamptz,
  payment_blocker text
)
language sql stable security definer set search_path = ''
as $$
  with matches as (
    select notice.id, deal.id as deal_id, receipt.request_id,
      receipt.contract_version, receipt.created_at, receipt.payment_blocker,
      pg_catalog.count(*) over () as match_count
    from public.in_app_notifications notice
    join public.deals deal on deal.id = notice.deal_id
    join cosign_private.deal_completion_requests receipt
      on receipt.deal_id = deal.id
      and receipt.request_id = notice.source_message_id
      and receipt.created_at = notice.created_at
    where notice.id = p_notification_id
      and deal.id = p_deal_id
      and receipt.request_id = p_completion_request_id
      and notice.recipient_user_id = auth.uid()
      and deal.creator_user_id = auth.uid()
      and notice.recipient_role = 'creator'
      and notice.event_type = 'completion_approved'
      and notice.source_kind = 'completion'
      and notice.campaign_id = deal.campaign_id
      and notice.brand_workspace_id = deal.brand_workspace_id
      and notice.target_path = '/deals/' || deal.id::text || '/messages'
      and receipt.operation = 'approve_completion'
      and receipt.expected_stage = 'creator_marked_complete'
      and receipt.resulting_stage in ('approved', 'payment_due')
      and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
  )
  select match.id, match.deal_id, match.request_id, match.contract_version,
    match.created_at, match.payment_blocker
  from matches match
  where match.match_count = 1;
$$;

revoke all on function public.get_my_creator_completion_approval_notice_record(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_completion_approval_notice_record(uuid, uuid, uuid)
  to authenticated;

comment on function public.get_my_creator_completion_approval_notice_record(uuid, uuid, uuid) is
  'Read the original approval and agreement version from the exact Creator-owned completion notice.';

commit;

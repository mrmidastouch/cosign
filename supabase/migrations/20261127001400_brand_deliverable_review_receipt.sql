-- Confirm an exact Brand decision using its recorded request and event.
create function public.has_my_deal_deliverable_review_receipt(
  p_deal_id uuid,
  p_deliverable_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_operation text,
  p_feedback text default null
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_event text := case p_operation
    when 'begin_review' then 'review_started'
    when 'request_revision' then 'revision_requested'
    when 'approve' then 'approved'
  end;
begin
  perform cosign_private.require_deal_deliverable_reviewer(p_deal_id);
  return exists (
    select 1
    from cosign_private.deal_deliverable_requests receipt
    join public.deal_deliverables item on item.id = receipt.deliverable_id
    join public.deal_deliverable_review_events event
      on event.deliverable_id = item.id
      and event.request_id = receipt.request_id
      and event.actor_user_id = receipt.actor_user_id
      and event.submission_version = receipt.resulting_version
    where item.deal_id = p_deal_id
      and item.id = p_deliverable_id
      and receipt.actor_user_id = v_actor
      and receipt.request_id = p_request_id
      and receipt.operation = p_operation
      and receipt.resulting_version = p_expected_version
      and event.event_type = v_event
      and event.feedback collate pg_catalog."C" is not distinct from p_feedback collate pg_catalog."C"
      and receipt.payload = pg_catalog.jsonb_build_object(
        'operation', p_operation, 'deal_id', p_deal_id, 'deliverable_id', p_deliverable_id,
        'expected_version', p_expected_version, 'url', null::text, 'feedback', p_feedback
      )
  );
end;
$$;

revoke all on function public.has_my_deal_deliverable_review_receipt(uuid, uuid, integer, uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.has_my_deal_deliverable_review_receipt(uuid, uuid, integer, uuid, text, text)
  to authenticated;

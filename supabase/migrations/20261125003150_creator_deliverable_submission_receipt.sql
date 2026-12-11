-- Confirm a Creator's exact submission even after the normal history hides a replacement.
create function public.has_my_deal_deliverable_submission_receipt(
  p_deal_id uuid, p_deliverable_id uuid, p_expected_version integer, p_request_id uuid, p_url text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from cosign_private.deal_deliverable_requests receipt
    join public.deal_deliverable_submissions submission
      on submission.deliverable_id = receipt.deliverable_id
      and submission.version = receipt.resulting_version
      and submission.request_id = receipt.request_id
    join public.deal_deliverables item on item.id = submission.deliverable_id
    join public.deals deal on deal.id = item.deal_id
    where deal.id = p_deal_id
      and deal.creator_user_id = auth.uid()
      and item.id = p_deliverable_id
      and receipt.actor_user_id = auth.uid()
      and receipt.operation = 'submit_link'
      and receipt.request_id = p_request_id
      and submission.submitted_by_user_id = auth.uid()
      and submission.version::bigint = p_expected_version::bigint + 1
      and submission.url collate pg_catalog."C" = pg_catalog.btrim(p_url) collate pg_catalog."C"
  );
$$;

revoke all on function public.has_my_deal_deliverable_submission_receipt(uuid, uuid, integer, uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.has_my_deal_deliverable_submission_receipt(uuid, uuid, integer, uuid, text)
  to authenticated;

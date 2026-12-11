-- Confirm an exact saved draft without replaying its write. The receipt uses
-- the original actor and current campaign permissions, even after version changes.
begin;

create function public.get_my_brand_contract_draft_payment_plan_receipt(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_payment_schedule text,
  p_payment_installments jsonb,
  p_additional_terms text
)
returns integer
language sql stable security definer set search_path = ''
as $$
  select request.resulting_version
  from cosign_private.brand_contract_draft_payment_plan_requests request
  join public.deals deal on deal.id = request.deal_id
  where request.actor_user_id = auth.uid()
    and request.deal_id = p_deal_id
    and request.expected_version = p_expected_version
    and request.request_id = p_request_id
    and request.payment_schedule = p_payment_schedule
    and request.payment_installments = p_payment_installments
    and p_additional_terms is not null
    and request.additional_terms is not distinct from nullif(pg_catalog.btrim(p_additional_terms), '')
    and cosign_private.brand_workspace_member_has_permission(
      deal.brand_workspace_id, auth.uid(), 'manage_spend', deal.campaign_id
    )
    and cosign_private.brand_workspace_member_has_permission(
      deal.brand_workspace_id, auth.uid(), 'view_budget', deal.campaign_id
    );
$$;
revoke all on function public.get_my_brand_contract_draft_payment_plan_receipt(
  uuid, integer, uuid, text, jsonb, text
) from public, anon, authenticated, service_role;
grant execute on function public.get_my_brand_contract_draft_payment_plan_receipt(
  uuid, integer, uuid, text, jsonb, text
) to authenticated;

commit;

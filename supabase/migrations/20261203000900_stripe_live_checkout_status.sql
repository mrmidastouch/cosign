-- Resolve an exact saved Live checkout from existing payment evidence. Reads
-- remain available after settlement while the Brand member can manage spend.
begin;

create or replace function public.get_my_stripe_live_checkout_status(
  p_deal_id uuid, p_obligation_id uuid, p_quote_id uuid, p_payment_intent_id text
)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_obligation record;
  v_reversed_gross numeric;
begin
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  if not exists (
    select 1 from public.deals deal where deal.id = p_deal_id
      and cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
      )
  ) then
    raise exception 'stripe_live_payment_checkout_unavailable' using errcode = '42501';
  end if;

  if p_obligation_id is null or p_quote_id is null or p_payment_intent_id is null
      or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$' then
    return 'unverified';
  end if;

  select obligation.*, quote.brand_total_minor into v_obligation
  from public.deal_payment_obligations obligation
  join cosign_private.stripe_live_payment_quotes quote
    on quote.obligation_id = obligation.id and quote.quote_id = p_quote_id
    and quote.contract_version = obligation.contract_version
    and quote.amount_minor = obligation.amount_minor and quote.currency_code = obligation.currency_code
  join cosign_private.stripe_live_payment_intent_bindings binding
    on binding.quote_id = quote.quote_id and binding.payment_intent_id = p_payment_intent_id
  where obligation.deal_id = p_deal_id and obligation.id = p_obligation_id;

  if not found or v_obligation.funding_status = 'not_received' then return 'unverified'; end if;
  if not cosign_private.stripe_live_payment_capture_matches(p_quote_id, v_obligation.processor_funds_received_at)
      or (v_obligation.funding_status = 'cleared' and not cosign_private.stripe_live_payment_clearance_matches(
        p_quote_id, v_obligation.processor_funds_cleared_at
      )) then
    return 'closed';
  end if;

  v_reversed_gross := cosign_private.stripe_live_reversed_gross(p_quote_id);
  if v_reversed_gross >= v_obligation.brand_total_minor
      and v_obligation.funding_status in ('cleared', 'returned')
      and (select coalesce(sum(receipt.gross_minor), 0)
        from cosign_private.stripe_live_payment_reversal_receipts receipt
        join cosign_private.stripe_live_payment_reversal_deliveries delivery
          on delivery.provider_event_id = receipt.canonical_event_id
          and delivery.provider_adjustment_id = receipt.provider_adjustment_id
          and delivery.occurred_at = receipt.occurred_at and delivery.payload_sha256 = receipt.payload_sha256
        where receipt.quote_id = p_quote_id
          and receipt.was_cleared = (v_obligation.funding_status = 'cleared')) >= v_obligation.brand_total_minor
      and (v_obligation.funding_status = 'cleared' or exists (
        select 1 from cosign_private.deal_payment_events event
        join cosign_private.stripe_live_payment_reversal_receipts receipt
          on receipt.quote_id = p_quote_id and not receipt.was_cleared
          and event.provider_event_id = 'return:' || receipt.canonical_event_id
          and event.payload_sha256 = receipt.payload_sha256
        where event.obligation_id = v_obligation.id and event.event_type = 'funding_returned_to_brand'
          and event.provider_code = 'stripe_live' and event.provider_object_id = p_payment_intent_id
          and event.amount_minor = v_obligation.amount_minor and event.currency_code = v_obligation.currency_code
          and event.occurred_at = v_obligation.processor_funds_returned_at
      )) then
    return 'reversed';
  end if;

  if v_reversed_gross = 0 then
    if v_obligation.funding_status = 'cleared' then return 'cleared'; end if;
    if v_obligation.funding_status = 'received' then return 'captured'; end if;
  end if;
  return 'closed';
end;
$$;

revoke all on function public.get_my_stripe_live_checkout_status(uuid, uuid, uuid, text)
  from public, anon, service_role;
grant execute on function public.get_my_stripe_live_checkout_status(uuid, uuid, uuid, text) to authenticated;

comment on function public.get_my_stripe_live_checkout_status(uuid, uuid, uuid, text) is
  'Read-only exact Live checkout recovery status for current campaign budget-and-spend-authorized Brand members.';

commit;

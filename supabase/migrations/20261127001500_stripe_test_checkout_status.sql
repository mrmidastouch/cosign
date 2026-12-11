-- Safe recovery status for an already-bound Stripe Test checkout. This is a
-- read-only receipt lookup: it makes no provider request and returns no Stripe
-- identifiers or credentials to the client.

begin;

create function public.get_my_stripe_test_checkout_status(
  p_deal_id uuid,
  p_obligation_id uuid,
  p_quote_id uuid,
  p_payment_intent_id text
)
returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
  v_quote cosign_private.stripe_test_payment_fee_quotes%rowtype;
  v_receipt cosign_private.stripe_test_payment_charge_receipts%rowtype;
  v_adjusted_minor bigint;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  -- Do not reveal whether an arbitrary deal, obligation, or payment reference
  -- exists. Access is re-evaluated on every read against current campaign
  -- spend permission, including after a workspace role/assignment changes.
  select deal.* into v_deal
  from public.deals deal
  where deal.id = p_deal_id;
  if v_deal.id is null
      or not cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, v_actor, 'view_budget', v_deal.campaign_id
      )
      or not cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, v_actor, 'manage_spend', v_deal.campaign_id
      ) then
    raise exception 'stripe_test_payment_checkout_unavailable'
      using errcode = '42501';
  end if;

  if p_obligation_id is null or p_quote_id is null
      or p_payment_intent_id is null
      or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$' then
    return 'unverified';
  end if;

  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.id = p_obligation_id
    and obligation.deal_id = p_deal_id;
  if v_obligation.id is null then
    return 'unverified';
  end if;

  select intent.* into v_intent
  from cosign_private.stripe_test_payment_intents intent
  where intent.obligation_id = p_obligation_id
    and intent.payment_intent_id = p_payment_intent_id;
  select quote.* into v_quote
  from cosign_private.stripe_test_payment_fee_quotes quote
  where quote.obligation_id = p_obligation_id
    and quote.quote_id = p_quote_id;

  -- Require a complete exact binding. The intent's signed amount is Creator
  -- principal; the quote pins the separate gross Brand charge and fees.
  if v_intent.obligation_id is null or v_quote.quote_id is null
      or v_intent.payment_intent_status <> 'requires_payment_method'
      or v_intent.contract_version <> v_obligation.contract_version
      or v_intent.amount_minor <> v_obligation.amount_minor
      or v_intent.currency_code <> v_obligation.currency_code
      or v_quote.contract_version <> v_obligation.contract_version
      or v_quote.creator_amount_minor <> v_obligation.amount_minor
      or v_quote.currency_code <> v_obligation.currency_code
      or v_quote.brand_total_minor <> v_quote.creator_amount_minor
        + v_quote.cosign_fee_minor + v_quote.stripe_processing_fee_minor then
    return 'unverified';
  end if;

  -- A public receipt is authoritative only when the immutable gross receipt
  -- and the provider-event ledger agree on the same exact PI/quote binding.
  select receipt.* into v_receipt
  from cosign_private.stripe_test_payment_charge_receipts receipt
  join cosign_private.deal_payment_events event
    on event.provider_code = 'stripe_test'
    and event.provider_event_id = receipt.provider_event_id
    and event.obligation_id = receipt.obligation_id
    and event.event_type = 'funds_received'
    and event.provider_object_id = receipt.payment_intent_id
    and event.currency_code = receipt.currency_code
    and event.amount_minor = receipt.creator_amount_minor
    and event.payload_sha256 = receipt.payload_sha256
    and event.occurred_at = receipt.occurred_at
  where receipt.obligation_id = p_obligation_id
    and receipt.payment_intent_id = p_payment_intent_id
    and receipt.quote_id = p_quote_id
    and receipt.amount_minor = v_quote.brand_total_minor
    and receipt.creator_amount_minor = v_quote.creator_amount_minor
    and receipt.cosign_fee_minor = v_quote.cosign_fee_minor
    and receipt.stripe_processing_fee_minor = v_quote.stripe_processing_fee_minor
    and receipt.currency_code = v_quote.currency_code
  order by receipt.recorded_at desc, receipt.provider_event_id
  limit 1;

  if v_receipt.provider_event_id is not null then
    select coalesce(sum(adjustment.amount_minor), 0)::bigint into v_adjusted_minor
    from cosign_private.deal_payment_adjustment_events adjustment
    where adjustment.obligation_id = p_obligation_id
      and adjustment.provider_code = 'stripe_test'
      and adjustment.provider_object_id = p_payment_intent_id;

    if v_adjusted_minor >= v_receipt.creator_amount_minor
        or (v_obligation.funding_status = 'returned' and exists (
          select 1 from cosign_private.deal_payment_events event
          where event.obligation_id = p_obligation_id
            and event.event_type = 'funding_returned_to_brand'
            and event.provider_code <> 'stripe_test'
            and event.occurred_at = v_obligation.processor_funds_returned_at
        )) then
      return 'reversed';
    end if;
    return 'verified';
  end if;

  -- Another authoritative payment source may have moved the obligation past
  -- not_received before this exact Stripe receipt exists. Since obligations
  -- are immutable and cannot accept a second collection, tell the client to
  -- stop instead of offering a duplicate checkout.
  if v_obligation.funding_status <> 'not_received' then
    return 'closed';
  end if;
  return 'unverified';
end;
$$;

revoke all on function public.get_my_stripe_test_checkout_status(uuid, uuid, uuid, text)
  from public, anon, service_role;
grant execute on function public.get_my_stripe_test_checkout_status(uuid, uuid, uuid, text)
  to authenticated;

comment on function public.get_my_stripe_test_checkout_status(uuid, uuid, uuid, text) is
  'Read-only, current budget-and-spend-authorized recovery state for an exact Brand Stripe Test checkout. Returns only status; never calls Stripe or returns provider credentials/identifiers.';

commit;

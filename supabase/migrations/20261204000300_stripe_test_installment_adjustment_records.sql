-- Keep each Test adjustment with the exact verified installment receipt.
-- These records do not settle an obligation or run Live reconciliation.
begin;

-- Include historical Test adjustments only when their immutable facts agree
-- with an exact fee-bound Test charge. The current adjustment journal already
-- deduplicates deliveries for the same provider adjustment.
insert into cosign_private.stripe_test_wallet_adjustments (
  provider_event_id, charge_event_id, event_type, provider_adjustment_id,
  amount_minor, payload_sha256, occurred_at, recorded_at
)
select adjustment.provider_event_id, credit.provider_event_id, adjustment.event_type,
  adjustment.provider_adjustment_id, adjustment.amount_minor, adjustment.payload_sha256,
  adjustment.occurred_at, adjustment.recorded_at
from cosign_private.deal_payment_adjustment_events adjustment
join cosign_private.stripe_test_wallet_credits credit on credit.obligation_id = adjustment.obligation_id
  and credit.payment_intent_id = adjustment.provider_object_id
  and credit.currency_code = adjustment.currency_code
where adjustment.provider_code = 'stripe_test'
  and adjustment.provider_event_id ~ '^evt_[A-Za-z0-9]+$'
  and ((adjustment.event_type = 'refund' and adjustment.provider_adjustment_id ~ '^re_[A-Za-z0-9]+$')
    or (adjustment.event_type = 'chargeback' and adjustment.provider_adjustment_id ~ '^dp_[A-Za-z0-9]+$'))
  and adjustment.amount_minor between 1 and credit.amount_minor
  and adjustment.occurred_at >= credit.occurred_at
  and pg_catalog.isfinite(adjustment.occurred_at)
  and pg_catalog.isfinite(adjustment.recorded_at)
on conflict do nothing;

create function cosign_private.stripe_test_installment_adjustment(
  p_charge_event_id text, p_principal_minor bigint
)
returns table (state text, amount_minor bigint, occurred_at timestamptz)
language sql stable set search_path = '' as $$
  select
    case when sum(adjustment.amount_minor) >= p_principal_minor then 'reversed' else 'adjusted' end,
    least(sum(adjustment.amount_minor), p_principal_minor)::bigint,
    max(adjustment.occurred_at)
  from cosign_private.stripe_test_wallet_adjustments adjustment
  where adjustment.charge_event_id = p_charge_event_id
  having count(*) > 0 and p_principal_minor > 0;
$$;
revoke all on function cosign_private.stripe_test_installment_adjustment(text,bigint)
  from public, anon, authenticated, service_role;

create or replace function public.list_deal_payment_cycle_records(p_deal_id uuid)
returns setof jsonb language sql stable security definer set search_path = '' as $$
  select pg_catalog.to_jsonb(cycle) || pg_catalog.jsonb_build_object(
    'test_receipt_verified', credit.obligation_id is not null,
    'test_adjustment', case when adjustment.state is not null then pg_catalog.jsonb_build_object(
      'state', adjustment.state, 'amount_minor', adjustment.amount_minor, 'occurred_at', adjustment.occurred_at
    ) end,
    'live_reversal_state', case
      when reversal.gross_minor >= quote.brand_total_minor and cycle.funding_status in ('cleared', 'returned')
        then 'reversed'
      when reversal.gross_minor > 0 and cycle.funding_status = 'cleared' then 'adjusted'
      when reversal.gross_minor > 0 and cycle.funding_status = 'received' then 'held_for_reconciliation'
    end
  )
  from public.list_deal_payment_cycles(p_deal_id) cycle
  left join cosign_private.stripe_test_wallet_credits credit
    on credit.obligation_id = cycle.obligation_id and credit.deal_id = cycle.deal_id
    and credit.creator_amount_minor = cycle.amount_minor and credit.currency_code = cycle.currency_code
    and cycle.funding_status = 'received'
  left join lateral cosign_private.stripe_test_installment_adjustment(
    credit.provider_event_id, credit.creator_amount_minor
  ) adjustment on credit.obligation_id is not null
  left join cosign_private.stripe_live_payment_quotes quote on quote.obligation_id = cycle.obligation_id
    and quote.contract_version = cycle.contract_version and quote.amount_minor = cycle.amount_minor
    and quote.currency_code = cycle.currency_code and credit.obligation_id is null
  left join lateral (select cosign_private.stripe_live_reversed_gross(quote.quote_id) as gross_minor) reversal
    on quote.quote_id is not null
  order by cycle.installment_sequence;
$$;

-- Keep the exact Brand authorization and quote/intent binding in checkout
-- recovery. A full Test adjustment can use the existing reversed response.
do $$
declare
  v_definition text := pg_catalog.pg_get_functiondef(
    'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)'::regprocedure
  );
  v_selector constant text := '    if v_adjusted_minor >= v_receipt.creator_amount_minor';
begin
  if pg_catalog.strpos(v_definition, v_selector) = 0 then
    raise exception 'unexpected_stripe_test_checkout_status_selector';
  end if;
  execute pg_catalog.replace(v_definition, v_selector, $body$    v_adjusted_minor := greatest(v_adjusted_minor, coalesce((
      select adjustment.amount_minor from cosign_private.stripe_test_installment_adjustment(
        v_receipt.provider_event_id, v_receipt.creator_amount_minor
      ) adjustment
    ), 0));

$body$ || v_selector);
end;
$$;

commit;

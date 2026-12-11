begin;

create function public.get_deal_payment_preflight_record(p_deal_id uuid)
returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select pg_catalog.to_jsonb(payment) || pg_catalog.jsonb_build_object(
    'test_receipt_verified', credit.obligation_id is not null,
    'test_adjustment', case when adjustment.state is not null then pg_catalog.jsonb_build_object(
      'state', adjustment.state, 'amount_minor', adjustment.amount_minor, 'occurred_at', adjustment.occurred_at
    ) end
  )
  from public.get_deal_payment_preflight(p_deal_id) payment
  left join cosign_private.stripe_test_wallet_credits credit
    on credit.obligation_id = payment.obligation_id and credit.deal_id = payment.deal_id
    and credit.creator_amount_minor = payment.amount_minor and credit.currency_code = payment.currency_code
    and payment.funding_status = 'received'
  left join lateral cosign_private.stripe_test_installment_adjustment(
    credit.provider_event_id, credit.creator_amount_minor
  ) adjustment on credit.obligation_id is not null;
$$;

revoke all on function public.get_deal_payment_preflight_record(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_deal_payment_preflight_record(uuid) to authenticated;

comment on function public.get_deal_payment_preflight_record(uuid) is
  'Returns the authorized current payment preflight with Test receipt evidence for its exact obligation.';

commit;

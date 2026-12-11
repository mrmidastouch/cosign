-- A Test receipt is useful for QA but cannot become cleared Creator funds.
create function cosign_private.deal_payment_has_stripe_test_receipt(p_obligation_id uuid)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (
    select 1 from cosign_private.deal_payment_events event
    where event.obligation_id = p_obligation_id
      and event.event_type = 'funds_received'
      and event.provider_code = 'stripe_test'
  );
$$;

-- A historical Test provider event is enough to prevent clearance. Display
-- the new receipt label only when the fee-bound charge record also agrees.
create function cosign_private.deal_payment_event_has_stripe_test_charge(p_event_id bigint)
returns boolean
language sql stable set search_path = ''
as $$
  select exists (
    select 1 from cosign_private.deal_payment_events event
    join cosign_private.stripe_test_payment_charge_receipts receipt
      on receipt.provider_event_id = event.provider_event_id
      and receipt.obligation_id = event.obligation_id
      and receipt.payment_intent_id = event.provider_object_id
      and receipt.creator_amount_minor = event.amount_minor
      and receipt.currency_code = event.currency_code
      and receipt.occurred_at = event.occurred_at
      and receipt.payload_sha256 = event.payload_sha256
    where event.event_id = p_event_id and event.provider_code = 'stripe_test'
      and event.event_type = 'funds_received'
  );
$$;

create function cosign_private.reject_stripe_test_payment_clearance()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if cosign_private.deal_payment_has_stripe_test_receipt(old.id) then
    raise exception 'stripe_test_payment_cannot_clear' using errcode = '55000';
  end if;
  return new;
end;
$$;

revoke all on function cosign_private.deal_payment_has_stripe_test_receipt(uuid)
  from public, anon, authenticated, service_role;
revoke all on function cosign_private.deal_payment_event_has_stripe_test_charge(bigint)
  from public, anon, authenticated, service_role;
revoke all on function cosign_private.reject_stripe_test_payment_clearance()
  from public, anon, authenticated, service_role;

create trigger deal_payment_reject_stripe_test_clearance
before update of funding_status on public.deal_payment_obligations
for each row when (new.funding_status = 'cleared' and old.funding_status is distinct from new.funding_status)
execute function cosign_private.reject_stripe_test_payment_clearance();

-- Preserve the old public shapes for existing clients. New readers inherit
-- the scoped schedule and history checks and receive only the receipt class.
create function public.list_deal_payment_cycle_records(p_deal_id uuid)
returns setof jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.to_jsonb(cycle) || pg_catalog.jsonb_build_object(
    'test_receipt_verified', coalesce(cycle.funding_status = 'received'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        where event.obligation_id = cycle.obligation_id and event.event_type = 'funds_received'
          and cosign_private.deal_payment_event_has_stripe_test_charge(event.event_id)
      ), false)
  )
  from public.list_deal_payment_cycles(p_deal_id) cycle
  order by cycle.installment_sequence;
$$;

create function public.list_deal_payment_event_records(
  p_deal_id uuid, p_before_event_id bigint default null, p_limit integer default 25
)
returns table (
  event_id bigint, deal_id uuid, event_type text, occurred_at timestamptz,
  recorded_at timestamptz, has_more boolean
)
language sql stable security definer set search_path = ''
as $$
  select history.event_id, history.deal_id,
    case when history.event_type = 'funds_received'
        and cosign_private.deal_payment_event_has_stripe_test_charge(history.event_id)
      then 'stripe_test_funds_received' else history.event_type end,
    history.occurred_at, history.recorded_at, history.has_more
  from public.list_deal_payment_event_history(p_deal_id, p_before_event_id, p_limit) history
  order by history.event_id desc;
$$;

revoke all on function public.list_deal_payment_cycle_records(uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.list_deal_payment_event_records(uuid, bigint, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.list_deal_payment_cycle_records(uuid) to authenticated;
grant execute on function public.list_deal_payment_event_records(uuid, bigint, integer) to authenticated;

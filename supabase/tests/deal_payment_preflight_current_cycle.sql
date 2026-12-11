-- Run after 20261122000300 and the ordered installment/obligation fixtures.
-- The fixture contains an older-version sentinel plus two current signed cycles.

-- Insert the historical sentinel only after preceding disposable regressions
-- have finished consuming the installment fixture's aggregate row counts.
insert into public.deal_payment_obligations (
  id, deal_id, contract_version, amount_minor, currency_code, created_by_user_id
)
select
  '9a000000-0000-0000-0000-000000000100', deal.id, contract.version,
  (contract.commercial_terms ->> 'flat_pay_minor')::bigint,
  contract.commercial_terms ->> 'currency_code',
  '00000000-0000-0000-0000-000000000026'
from public.deals deal
join public.contract_versions contract
  on contract.deal_id = deal.id and contract.version = 1
where deal.id = '97000000-0000-0000-0000-000000000100'
  and deal.current_contract_version = 2;

do $$
begin
  if has_function_privilege('anon',
        'public.get_deal_payment_preflight(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_deal_payment_preflight(uuid)', 'execute') then
    raise exception 'payment preflight grants changed';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', false);
set role authenticated;
do $$
declare
  v_deal uuid := '97000000-0000-0000-0000-000000000100';
  v_preflight record;
  v_expected record;
  v_stale_version integer;
  v_stale_id uuid;
begin
  select deal.current_contract_version into v_stale_version
  from public.deals deal where deal.id = v_deal;
  if v_stale_version <> 2 then
    raise exception 'installment fixture is not on its signed current contract';
  end if;
  select obligation.contract_version, obligation.id
    into v_stale_version, v_stale_id
  from public.deal_payment_obligations obligation
  where obligation.deal_id = v_deal and obligation.contract_version = 1;
  if not found or v_stale_version <> 1 then
    raise exception 'older-version sentinel obligation is missing';
  end if;

  select cycle.* into v_expected
  from public.list_deal_payment_cycles(v_deal) cycle
  order by (cycle.cycle_state = 'payment_due') desc,
    cycle.installment_sequence
  limit 1;
  if not found or v_expected.contract_version <> 2
      or v_expected.obligation_id is null then
    raise exception 'current signed cycle fixture is incomplete';
  end if;

  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found
      or v_preflight.deal_id <> v_deal
      or v_preflight.contract_version <> v_expected.contract_version
      or v_preflight.obligation_id <> v_expected.obligation_id
      or v_preflight.amount_minor <> v_expected.amount_minor
      or v_preflight.currency_code <> v_expected.currency_code
      or v_preflight.funding_status <> v_expected.funding_status
      or v_preflight.submission_status <> v_expected.submission_status
      or v_preflight.payment_version <> v_expected.payment_version
      or v_preflight.obligation_id = v_stale_id then
    raise exception 'preflight did not return the authoritative current installment cycle';
  end if;
end;
$$;
reset role;

-- Existing one-obligation deals retain the same preflight contract, amount,
-- currency, and obligation ID after the selector becomes cycle-aware.
select set_config('cosign.test.standard_payment_deal', (
  select deal.id::text
  from public.deals deal
  join public.campaign_applications application
    on application.id = deal.application_id
  join public.campaigns campaign on campaign.id = deal.campaign_id
  where application.creator_user_id = '00000000-0000-0000-0000-000000000001'
    and application.state = 'accepted'
    and campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001'
  limit 1
), false);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.standard_payment_deal')::uuid;
  v_version integer;
  v_amount bigint;
  v_currency text;
  v_obligation_id uuid;
  v_preflight record;
begin
  select deal.current_contract_version,
      obligation.amount_minor, obligation.currency_code, obligation.id
    into v_version, v_amount, v_currency, v_obligation_id
  from public.deals deal
  join public.deal_payment_obligations obligation
    on obligation.deal_id = deal.id
      and obligation.contract_version = deal.current_contract_version
  where deal.id = v_deal
  limit 1;
  if v_deal is null or (
      select count(*) from public.deal_payment_obligations obligation
      where obligation.deal_id = v_deal
        and obligation.contract_version = v_version
    ) <> 1 then
    raise exception 'single-obligation compatibility fixture is missing or ambiguous';
  end if;

  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found
      or v_preflight.deal_id <> v_deal
      or v_preflight.contract_version <> v_version
      or v_preflight.obligation_id <> v_obligation_id
      or v_preflight.amount_minor <> v_amount
      or v_preflight.currency_code <> v_currency then
    raise exception 'single-obligation preflight behavior changed';
  end if;
end;
$$;
reset role;

-- Transaction-local date and work-state changes make only the later current
-- cycle payment_due. Suppress fixture guards only while staging these local
-- rows, restore them before reads, and roll everything back after assertions.
begin;
set local session_replication_role = replica;
update public.contract_versions contract
set commercial_terms = pg_catalog.jsonb_set(
  pg_catalog.jsonb_set(
    contract.commercial_terms,
    '{draft_terms,payment_installments,0,due_on}',
    pg_catalog.to_jsonb(pg_catalog.to_char(
      (pg_catalog.clock_timestamp() at time zone 'UTC')::date - 14,
      'YYYY-MM-DD'
    )), false
  ),
  '{draft_terms,payment_installments,1,due_on}',
  pg_catalog.to_jsonb(pg_catalog.to_char(
    (pg_catalog.clock_timestamp() at time zone 'UTC')::date - 7,
    'YYYY-MM-DD'
  )), false
)
where contract.deal_id = '97000000-0000-0000-0000-000000000100'
  and contract.version = 2;
update public.deal_payment_obligations obligation
set installment_due_on = case obligation.installment_sequence
  when 1 then (pg_catalog.clock_timestamp() at time zone 'UTC')::date - 14
  when 2 then (pg_catalog.clock_timestamp() at time zone 'UTC')::date - 7
end
where obligation.deal_id = '97000000-0000-0000-0000-000000000100'
  and obligation.contract_version = 2
  and obligation.installment_sequence in (1, 2);
update public.deal_deliverables
set state = 'in_review'
where id = '99000000-0000-0000-0000-000000000100';
set local session_replication_role = origin;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', true);
set local role authenticated;
do $$
declare
  v_deal uuid := '97000000-0000-0000-0000-000000000100';
  v_first record;
  v_second record;
  v_preflight record;
begin
  select cycle.* into v_first
  from public.list_deal_payment_cycles(v_deal) cycle
  where cycle.installment_sequence = 1;
  if not found then
    raise exception 'first installment disappeared from the cycle read';
  end if;
  select cycle.* into v_second
  from public.list_deal_payment_cycles(v_deal) cycle
  where cycle.installment_sequence = 2;
  if not found
      or v_first.cycle_state <> 'work_in_progress'
      or v_second.cycle_state <> 'payment_due'
      or v_first.obligation_id is null
      or v_second.obligation_id is null then
    raise exception 'due-cycle fixture did not isolate the later current installment';
  end if;

  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found
      or v_preflight.contract_version <> v_second.contract_version
      or v_preflight.obligation_id <> v_second.obligation_id
      or v_preflight.amount_minor <> v_second.amount_minor
      or v_preflight.currency_code <> v_second.currency_code
      or v_preflight.funding_status <> v_second.funding_status
      or v_preflight.submission_status <> v_second.submission_status
      or v_preflight.payment_version <> v_second.payment_version
      or v_preflight.obligation_id = v_first.obligation_id then
    raise exception 'preflight did not prefer the later payment_due cycle';
  end if;

end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000102', true);
-- The authenticated entry point is the fee-quote wrapper, which has separate
-- business-verification and fee-schedule gates. Exercise its internal
-- reservation implementation directly as the disposable database owner while
-- retaining the synthetic Brand JWT identity for its ownership checks.
reset role;
do $$
declare
  v_deal uuid := '97000000-0000-0000-0000-000000000100';
  v_first record;
  v_second record;
  v_preflight record;
  v_reservation record;
  v_retry record;
begin
  select cycle.* into v_first
  from public.list_deal_payment_cycles(v_deal) cycle
  where cycle.installment_sequence = 1;
  select cycle.* into v_second
  from public.list_deal_payment_cycles(v_deal) cycle
  where cycle.installment_sequence = 2;
  if not found
      or v_first.cycle_state <> 'work_in_progress'
      or v_second.cycle_state <> 'payment_due'
      or v_first.obligation_id is null
      or v_second.obligation_id is null then
    raise exception 'due-cycle fixture changed before Brand reservation';
  end if;

  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found
      or v_preflight.obligation_id <> v_second.obligation_id
      or v_preflight.contract_version <> v_second.contract_version
      or v_preflight.amount_minor <> v_second.amount_minor
      or v_preflight.currency_code <> v_second.currency_code then
    raise exception 'Brand preflight did not select the later due cycle';
  end if;

  select * into v_reservation
  from public.begin_my_stripe_test_payment_intent(v_preflight.obligation_id);
  select * into v_retry
  from public.begin_my_stripe_test_payment_intent(v_preflight.obligation_id);
  if not found
      or v_reservation.obligation_id <> v_second.obligation_id
      or v_reservation.contract_version <> v_second.contract_version
      or v_reservation.amount_minor <> v_second.amount_minor
      or v_reservation.currency_code <> v_second.currency_code
      or v_reservation.payment_intent_id is not null
      or v_retry.idempotency_key <> v_reservation.idempotency_key then
    raise exception 'Test intent reservation did not bind to the selected current cycle';
  end if;

  begin
    perform public.begin_my_stripe_test_payment_intent(v_first.obligation_id);
    raise exception 'work-in-progress cycle reserved a Test PaymentIntent';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'payment_cycle_work_not_approved' then raise; end if;
  end;
end;
$$;
rollback;

select 'deal_payment_preflight_current_cycle PASS' as result;

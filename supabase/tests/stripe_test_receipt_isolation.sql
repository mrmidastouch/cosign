-- Included by stripe_test_checkout_status.sql in its rollback-only transaction,
-- after the fixture has recorded its exact signed Test charge receipt.
do $$
declare
  v_reader text;
begin
  foreach v_reader in array array[
    'public.list_deal_payment_cycle_records(uuid)',
    'public.list_deal_payment_event_records(uuid,bigint,integer)'
  ] loop
    if not has_function_privilege('authenticated', v_reader, 'execute')
        or has_function_privilege('anon', v_reader, 'execute')
        or has_function_privilege('service_role', v_reader, 'execute') then
      raise exception 'receipt projection grants changed for %', v_reader;
    end if;
  end loop;
end;
$$;

create function pg_temp.stripe_receipt_fixture_snapshot(p_obligation uuid)
returns jsonb language sql stable as $$
  select pg_catalog.jsonb_build_object(
    'obligation', pg_catalog.to_jsonb(obligation),
    'events', (select pg_catalog.jsonb_agg(event order by event.event_id)
      from cosign_private.deal_payment_events event where event.obligation_id = p_obligation),
    'receipt', (select pg_catalog.to_jsonb(receipt)
      from cosign_private.stripe_test_payment_charge_receipts receipt
      where receipt.obligation_id = p_obligation),
    'audit_count', (select count(*) from public.audit_events audit
      where audit.subject_id in (p_obligation, obligation.deal_id)),
    'wallet_count', (select count(*) from cosign_private.creator_wallet_ledger_entries entry
      where entry.deal_id = obligation.deal_id),
    'stage', (select deal.stage from public.deals deal where deal.id = obligation.deal_id)
  )
  from public.deal_payment_obligations obligation where obligation.id = p_obligation;
$$;

do $$
begin
  perform set_config('cosign.test.stripe_isolation_before',
    pg_temp.stripe_receipt_fixture_snapshot(
      current_setting('cosign.test.checkout_status_obligation')::uuid
    )::text, true);
end;
$$;

select set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal constant uuid := '97000000-0000-0000-0000-000000000099';
  v_old_deal constant uuid := '97000000-0000-0000-0000-000000000098';
  v_actor text;
  v_cycle jsonb;
  v_old_cycle jsonb;
  v_event record;
  v_legacy jsonb;
  v_next record;
begin
  foreach v_actor in array array[
    '00000000-0000-0000-0000-000000000099', -- exact Creator
    '00000000-0000-0000-0000-000000000006', -- Brand owner
    'b2d66987-68a7-4c7f-acea-17a754927111'  -- assigned Brand budget reader with spend revoked
  ] loop
    perform set_config('request.jwt.claim.sub', v_actor, true);
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_deal) cycle;
    select pg_catalog.to_jsonb(cycle) into strict v_old_cycle
      from public.list_deal_payment_cycles(v_deal) cycle;
    if v_cycle is distinct from v_old_cycle || '{"test_receipt_verified": true}'::jsonb
        or v_cycle->>'funding_status' is distinct from 'received'
        or v_cycle->>'cycle_state' is distinct from 'processing'
        or v_cycle->>'obligation_id' is distinct from current_setting('cosign.test.checkout_status_obligation') then
      raise exception 'cycle reader lost or overexposed the exact Test receipt for %', v_actor;
    end if;

    select * into strict v_event from public.list_deal_payment_event_records(v_deal, null, 1);
    select pg_catalog.to_jsonb(event) into strict v_legacy
      from public.list_deal_payment_event_history(v_deal, null, 1) event;
    if pg_catalog.to_jsonb(v_event) is distinct from
        v_legacy || '{"event_type": "stripe_test_funds_received"}'::jsonb
        or v_event.has_more is distinct from true
        or v_legacy->>'event_type' is distinct from 'funds_received' then
      raise exception 'history reader did not safely label the Test receipt for %', v_actor;
    end if;
    select * into strict v_next from public.list_deal_payment_event_records(v_deal, v_event.event_id, 1);
    if v_next.event_id >= v_event.event_id
        or v_next.deal_id is distinct from v_deal
        or v_next.event_type is distinct from 'obligation_created'
        or v_next.has_more is distinct from false
        or exists (select 1 from public.list_deal_payment_event_records(v_deal, v_next.event_id, 1)) then
      raise exception 'Test receipt history cursor skipped, relabeled, or repeated another event for %', v_actor;
    end if;
  end loop;

  -- An old Stripe provider event has no exact immutable charge receipt.
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
  select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_old_deal) cycle;
  if v_cycle->'test_receipt_verified' is distinct from 'false'::jsonb
      or v_cycle->>'funding_status' is distinct from 'received'
      or not exists (select 1 from public.list_deal_payment_event_records(v_old_deal)
        where event_type = 'funds_received')
      or exists (select 1 from public.list_deal_payment_event_records(v_old_deal)
        where event_type = 'stripe_test_funds_received') then
    raise exception 'legacy provider event without a charge receipt appeared as verified';
  end if;

  begin
    perform 1 from public.list_deal_payment_event_records(v_deal, null, 51);
    raise exception 'oversize receipt history request was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_payment_history_request' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access access set can_view_budget = false, access_version = 4
where access.user_id = 'b2d66987-68a7-4c7f-acea-17a754927111'
  and access.workspace_id = (select brand_workspace_id from public.deals
    where id = '97000000-0000-0000-0000-000000000099');

set local role authenticated;
do $$
declare
  v_deal constant uuid := '97000000-0000-0000-0000-000000000099';
  v_actor text;
begin
  foreach v_actor in array array[
    '00000000-0000-0000-0000-000000000098', -- another deal's Creator
    'b2d66987-68a7-4c7f-acea-17a754927111'  -- still assigned, budget access revoked
  ] loop
    perform set_config('request.jwt.claim.sub', v_actor, true);
    begin
      perform 1 from public.list_deal_payment_cycle_records(v_deal);
      raise exception 'unauthorized cycle access for %', v_actor;
    exception when insufficient_privilege then
      if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
    end;
    begin
      perform 1 from public.list_deal_payment_event_records(v_deal);
      raise exception 'unauthorized payment history access for %', v_actor;
    exception when insufficient_privilege then
      if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

-- This adapter exists only in the disposable transaction. Use the same
-- non-Test clearing event for the blocked and positive-control obligations.
insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
values ('regression_processor', true);
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_obligation uuid;
  v_occurred_at timestamptz :=
    current_setting('cosign.test.checkout_status_event_time')::timestamptz + interval '1 second';
begin
  foreach v_obligation in array array[
    current_setting('cosign.test.checkout_status_obligation')::uuid,
    current_setting('cosign.test.checkout_status_generic_obligation')::uuid
  ] loop
    begin
      perform public.apply_verified_deal_payment_provider_event(
        v_obligation, 'regression_processor', 'receipt-isolation-denied-clear', 'funds_cleared',
        v_occurred_at, 12500, 'USD', repeat('c', 64), null
      );
      raise exception 'non-Test adapter cleared a Test-funded obligation %', v_obligation;
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'stripe_test_payment_cannot_clear' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

do $$
declare
  v_obligation uuid := current_setting('cosign.test.checkout_status_obligation')::uuid;
  v_before jsonb := current_setting('cosign.test.stripe_isolation_before')::jsonb;
begin
  begin
    update public.deal_payment_obligations set funding_status = 'cleared',
      processor_funds_cleared_at = processor_funds_received_at + interval '1 second',
      version = version + 1
    where id = v_obligation;
    raise exception 'direct database update cleared a verified Test receipt';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_cannot_clear' then raise; end if;
  end;
  if v_before->'receipt' = 'null'::jsonb
      or v_before->'wallet_count' is distinct from '0'::jsonb
      or pg_temp.stripe_receipt_fixture_snapshot(v_obligation) is distinct from v_before then
    raise exception 'receipt reads or denied clear changed obligation, event, audit, deal, or wallet state';
  end if;
end;
$$;

-- Reuse the approved signed installment fixture for a receipt and clearance
-- through the same non-Test adapter. Seed its historical submission fields
-- because the current app disables manual Brand submission reporting.
with submitted as (
  update public.deal_payment_obligations
    set submission_status = 'brand_reported_sent',
      brand_submitted_at = pg_catalog.clock_timestamp(), version = version + 1
    where deal_id = '97000000-0000-0000-0000-000000000100'
      and contract_version = (select deal.current_contract_version from public.deals deal
        where deal.id = '97000000-0000-0000-0000-000000000100')
      and installment_sequence = 1 and funding_status = 'not_received'
    returning id
)
select set_config('cosign.test.stripe_isolation_control', (select id::text from submitted), true);

set local role service_role;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.stripe_isolation_control')::uuid;
  v_occurred_at timestamptz := pg_catalog.clock_timestamp();
  v_result record;
begin
  select * into strict v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'regression_processor', 'receipt-isolation-control-received', 'funds_received',
    v_occurred_at, 5000, 'USD', repeat('d', 64), null
  );
  if v_result.funding_status is distinct from 'received' or v_result.duplicate then
    raise exception 'valid non-Test receipt did not apply';
  end if;
  select * into strict v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'regression_processor', 'receipt-isolation-control-cleared', 'funds_cleared',
    v_occurred_at + interval '1 second', 5000, 'USD', repeat('e', 64), null
  );
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate then
    raise exception 'valid non-Test receipt could not clear';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000100', true);
set local role authenticated;
do $$
declare
  v_deal constant uuid := '97000000-0000-0000-0000-000000000100';
  v_cycle jsonb;
begin
  select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_deal) cycle
  where cycle->>'obligation_id' = current_setting('cosign.test.stripe_isolation_control');
  if v_cycle->'test_receipt_verified' is distinct from 'false'::jsonb
      or v_cycle->>'funding_status' is distinct from 'cleared'
      or (select array_agg(event.event_type order by event.event_id desc)
        from public.list_deal_payment_event_records(v_deal, null, 2) event)
        is distinct from array['funds_cleared', 'funds_received'] then
    raise exception 'valid non-Test receipt did not retain ordinary payment records';
  end if;
end;
$$;
reset role;

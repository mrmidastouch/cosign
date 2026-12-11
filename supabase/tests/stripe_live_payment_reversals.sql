-- Rollback-only verified Stripe facts. Real signed installments exercise the
-- pricing, capture, clearance, and wallet paths without provider access.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_live_reversal_denied(
  p_charge text, p_intent text, p_adjustment text, p_type text, p_event text,
  p_at timestamptz, p_gross bigint, p_currency text, p_hash text, p_state text, p_error text default null
) returns void language plpgsql as $$
begin
  perform * from public.apply_verified_stripe_live_payment_reversal(
    p_charge, p_intent, p_adjustment, p_type, p_event, p_at, p_gross, p_currency, p_hash);
  raise exception 'Live reversal passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

create function pg_temp.reserve_live_reversal_wallet(p_owner uuid, p_amount bigint)
returns uuid language plpgsql as $$
declare
  v_quote uuid;
  v_withdrawal uuid;
  v_request uuid := gen_random_uuid();
begin
  insert into cosign_private.creator_wallet_withdrawal_quotes
    (wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor,
      wallet_revision, minimum_amount_minor, fee_schedule_reference, expires_at)
  select wallet_id, owner_user_id, currency_code, p_amount, 0, 0, p_amount,
    revision, 1500, 'local-reversal-reserve-only', clock_timestamp() + interval '1 hour'
  from cosign_private.creator_wallet_accounts where owner_user_id = p_owner and currency_code = 'USD'
  returning quote_id into strict v_quote;
  insert into cosign_private.creator_wallet_withdrawal_requests
    (request_id, quote_id, wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor,
      stripe_fee_minor, payout_amount_minor, fee_schedule_reference)
  select v_request, quote_id, wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor,
    stripe_fee_minor, payout_amount_minor, fee_schedule_reference
  from cosign_private.creator_wallet_withdrawal_quotes where quote_id = v_quote
  returning withdrawal_id into strict v_withdrawal;
  update cosign_private.creator_wallet_withdrawal_quotes set consumed_by_request_id = v_request, consumed_at = clock_timestamp()
    where quote_id = v_quote;
  return v_withdrawal;
end;
$$;

do $$
declare
  v_rpc constant text := 'public.apply_verified_stripe_live_payment_reversal(text,text,text,text,text,timestamptz,bigint,text,text)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_referrer uuid := gen_random_uuid();
  v_reward uuid;
  v_claim uuid;
  v_held_pi constant text := 'pi_localReversal01';
  v_held_charge constant text := 'ch_localReversal01';
  v_test_pi constant text := 'pi_localReversalTest';
  v_paid_pi constant text := 'pi_localReversal02';
  v_paid_charge constant text := 'ch_localReversal02';
  v_held_refund constant text := 're_localReversal01';
  v_paid_refund constant text := 're_localReversal03';
  v_paid_dispute constant text := 'dp_localReversal04';
  v_held_evt constant text := 'evt_localReversal01';
  v_paid_evt constant text := 'evt_localReversal03';
  v_lost_evt constant text := 'evt_localReversal04';
  v_hash constant text := repeat('a', 64);
  v_gross constant bigint := 5206;
  v_principal constant bigint := 5000;
  v_partial_loss constant bigint := 959;
  v_marginal_loss constant bigint := 4041;
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_owner uuid;
  v_workspace uuid;
  v_held record;
  v_paid record;
  v_test record;
  v_held_quote uuid;
  v_paid_quote uuid;
  v_test_quote uuid := gen_random_uuid();
  v_capture_at timestamptz;
  v_checked_at timestamptz;
  v_held_at timestamptz;
  v_partial_at timestamptz;
  v_lost_at timestamptz;
  v_result record;
  v_allocation record;
  v_table text;
  v_actor uuid;
  v_balance_before bigint;
  v_reserved_before bigint;
  v_reserved bigint;
  v_withdrawal uuid;
  v_referral_withdrawal uuid;
  v_outbox_count bigint;
  v_wallet jsonb;
  v_withdrawal_before jsonb;
  v_referral_withdrawal_before jsonb;
  v_cycle jsonb;
begin
  if not has_function_privilege('service_role', v_rpc, 'execute')
    or has_function_privilege('authenticated', v_rpc, 'execute')
    or has_function_privilege('anon', v_rpc, 'execute')
    or exists (select from cosign_private.deal_payment_provider_adapters where provider_code = 'stripe_live') then
    raise exception 'Stripe Live reversal grants or default provider state are unsafe';
  end if;
  foreach v_table in array array['stripe_live_payment_reversal_receipts', 'stripe_live_payment_reversal_deliveries'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Reversal evidence table % is not private', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.stripe_live_payment_reversal_receipts)
    or exists (select from cosign_private.stripe_live_payment_reversal_deliveries) then
    raise exception 'Migration seeded Stripe Live reversal evidence';
  end if;
  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_owner
  from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
    and member.role = 'owner' and member.revoked_at is null
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_held from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_paid from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_test from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-reversal-fee-only', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona_production', 'local-reversal-verification-only', 'verified', now(), now())
  on conflict (workspace_id) do update set provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference, status = excluded.status,
    provider_occurred_at = excluded.provider_occurred_at, verified_at = excluded.verified_at;
  insert into cosign_private.stripe_test_payment_intents
    (obligation_id, contract_version, amount_minor, currency_code, idempotency_key,
      payment_intent_id, payment_intent_status, bound_at)
    values (v_test.obligation_id, 2, v_principal, 'USD', 'cosign_staging_pi_' || v_test.obligation_id::text,
      v_test_pi, 'requires_payment_method', clock_timestamp());
  insert into cosign_private.stripe_test_payment_fee_quotes
    (quote_id, obligation_id, contract_version, creator_amount_minor, currency_code,
      cosign_fee_basis_points, cosign_fee_minor, stripe_fee_basis_points, stripe_fee_fixed_minor,
      stripe_processing_fee_minor, brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until)
    values (v_test_quote, v_test.obligation_id, 2, v_principal, 'USD', 50, 25, 0, 0, 0, 5025,
      'local-reversal-test-verification-only', clock_timestamp(), clock_timestamp() + interval '1 day');

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select quote_id into strict v_held_quote from public.quote_my_stripe_live_payment_intent(v_held.obligation_id);
  select quote_id into strict v_paid_quote from public.quote_my_stripe_live_payment_intent(v_paid.obligation_id);
  reset role;
  v_held_at := clock_timestamp();
  set local role service_role;
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, 1000, 'USD', v_hash, '42501');
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_held.obligation_id, v_held_quote, v_held_pi,
    v_gross, 'USD', 'requires_payment_method', true, v_held.obligation_id, 2, v_held_quote);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_paid.obligation_id, v_paid_quote, v_paid_pi,
    v_gross, 'USD', 'requires_payment_method', true, v_paid.obligation_id, 2, v_paid_quote);
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_live', true), ('local_reversal_processor', true);
  v_capture_at := date_trunc('second', clock_timestamp());
  v_held_at := clock_timestamp();
  set local role service_role;
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, 1000, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_capture_unavailable');
  perform pg_temp.expect_live_reversal_denied('ch_fixtureUnknown', null, 're_fixtureUnknown', 'refund', 'evt_fixtureUnknown',
    v_held_at, 1000, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_capture_unavailable');
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(
    'ch_fixtureUnrelated', 'pi_fixtureUnrelated', 're_fixtureUnrelated', 'refund', 'evt_fixtureUnrelated',
    v_held_at, 1000, 'USD', v_hash);
  if v_result.obligation_id is not null or v_result.ignored is distinct from true then
    raise exception 'An unrelated PaymentIntent did not return ignored';
  end if;
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_held.obligation_id, v_held_quote, v_held_pi,
    v_held_charge, 2, 'evt_localReversalCapture01', v_capture_at, v_gross, 'USD', repeat('b', 64));
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_paid.obligation_id, v_paid_quote, v_paid_pi,
    v_paid_charge, 2, 'evt_localReversalCapture02', v_capture_at, v_gross, 'USD', repeat('c', 64));
  select * into strict v_result from public.apply_verified_stripe_test_payment_succeeded_event(
    v_test.obligation_id, 'evt_localReversalTestCapture', clock_timestamp(), 5025, 'USD', repeat('e', 64), v_test_pi, v_test_quote);
  if v_result.funding_status <> 'received' or v_result.duplicate then
    raise exception 'The independent Test fixture did not record its receipt';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(
    'ch_fixtureTest', v_test_pi, 're_fixtureTest', 'refund', 'evt_fixtureTest', v_held_at, 1000, 'USD', v_hash);
  if v_result.obligation_id is not null or v_result.ignored is distinct from true then
    raise exception 'Live reversal resolved a Stripe Test PaymentIntent';
  end if;
  v_checked_at := clock_timestamp();
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_paid_quote, v_paid_charge,
    'txn_localReversal', v_gross, 180, 5026, 'USD', v_capture_at, v_checked_at, repeat('f', 64));
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate is distinct from false then
    raise exception 'Post-clear reversal fixture did not credit its signed installment';
  end if;
  reset role;

  select coalesce(sum(amount_minor), 0)::bigint into v_balance_before
    from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD';
  select coalesce(sum(amount_minor), 0)::bigint into v_reserved_before
    from cosign_private.creator_wallet_withdrawal_requests
      where owner_user_id = v_creator and currency_code = 'USD' and status = 'requested';
  v_reserved := v_balance_before - v_reserved_before - 500;
  if v_reserved < 1500 then raise exception 'The cleared fixture could not reserve its payout balance'; end if;
  v_withdrawal := pg_temp.reserve_live_reversal_wallet(v_creator, v_reserved);
  select to_jsonb(request) into strict v_withdrawal_before from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = v_withdrawal;

  -- Model a prior six-cent commission already claimed by a different recipient.
  -- The partial loss reduces that commission by one cent, then the full loss
  -- removes five cents. Only one cent is available outside the pending payout.
  insert into auth.users (id, email) values (v_referrer, 'live-reversal-referrer@example.test');
  insert into cosign_private.referral_rewards (receiver_user_id, deal_id, idempotency_key, reward_type,
    currency_code, amount_minor, status, eligible_at, available_at, claimed_at)
  values (v_referrer, v_paid.deal_id, 'local-reversal-claimed-commission', 'transaction_commission', 'USD', 6,
    'claimed', now(), now(), now()) returning id into strict v_reward;
  insert into cosign_private.referral_claims (user_id, request_id, currency_code, amount_minor)
    values (v_referrer, gen_random_uuid(), 'USD', 6) returning id into strict v_claim;
  insert into cosign_private.referral_claim_items (claim_id, reward_id, amount_minor) values (v_claim, v_reward, 6);
  insert into cosign_private.creator_wallet_ledger_entries
    (owner_user_id, currency_code, amount_minor, entry_type, source_key, referral_claim_id)
    values (v_referrer, 'USD', 6, 'referral_claim', 'local-reversal-commission-credit', v_claim),
      (v_referrer, 'USD', 1499, 'adjustment', 'local-reversal-referrer-opening-balance', null);
  v_referral_withdrawal := pg_temp.reserve_live_reversal_wallet(v_referrer, 1504);
  select to_jsonb(request) into strict v_referral_withdrawal_before from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = v_referral_withdrawal;
  select count(*) into v_outbox_count from cosign_private.notification_delivery_outbox;

  if not exists (select from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_held_quote) then
    raise exception 'The pre-clear payment was not queued before any reversal';
  end if;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = false where provider_code = 'stripe_live';
  set local role service_role;
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, 1000, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_not_configured');
  reset role;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = true where provider_code = 'stripe_live';
  set local role service_role;
  perform pg_temp.expect_live_reversal_denied(v_paid_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, 1000, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_mismatch');
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_capture_at - interval '1 second', 1000, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_mismatch');
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, v_gross + 1, 'USD', v_hash, '55000', 'stripe_live_payment_reversal_mismatch');
  perform pg_temp.expect_live_reversal_denied(v_held_charge, v_held_pi, v_held_refund, 'refund', v_held_evt,
    v_held_at, 1000, 'EUR', v_hash, '55000', 'stripe_live_payment_reversal_mismatch');
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_held_charge,
    v_held_pi, v_held_refund, 'refund', v_held_evt, v_held_at, 1000, 'USD', v_hash);
  if v_result.obligation_id is distinct from v_held.obligation_id or v_result.funding_status is distinct from 'received'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'The pending capture retry did not produce an exact pre-clear hold';
  end if;
  begin
    perform * from public.apply_verified_stripe_live_payment_clearance(v_held_quote, v_held_charge,
      'txn_localReversalHeld', v_gross, 180, 5026, 'USD', v_capture_at, clock_timestamp(), v_hash);
    raise exception 'A partially refunded charge could still clear';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_funding_evidence_required' then raise; end if;
  end;
  reset role;
  if exists (select from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_held_quote)
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id = v_held.deal_id) then
    raise exception 'A pre-clear partial refund could still enter clearance or the wallet';
  end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_held.deal_id, v_held.obligation_id, v_held_quote, v_held_pi) is distinct from 'adjusted' then
    raise exception 'Pre-clear partial loss did not read as adjusted for the exact Brand checkout';
  end if;
  select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_held.deal_id) cycle
    where cycle->>'obligation_id' = v_held.obligation_id::text;
  if v_cycle->>'live_reversal_state' is distinct from 'held_for_reconciliation'
    or v_cycle->>'cycle_state' is distinct from 'processing' then
    raise exception 'Participant cycle did not distinguish a pre-clear hold from ordinary processing';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_held_charge, null,
    're_localReversal02', 'refund', 'evt_localReversal02', clock_timestamp(), 4206, 'USD', repeat('b', 64));
  if v_result.obligation_id is distinct from v_held.obligation_id or v_result.funding_status is distinct from 'returned'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'Cumulative whole gross did not return the held obligation';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_held_charge, v_held_pi,
    v_held_refund, 'refund', v_held_evt, v_held_at, 1000, 'USD', v_hash);
  if v_result.funding_status is distinct from 'returned' or v_result.duplicate is distinct from true then
    raise exception 'An exact reversal retry did not preserve the later terminal return';
  end if;
  reset role;
  if exists (select from cosign_private.creator_wallet_ledger_entries where deal_id = v_held.deal_id)
    or exists (select from cosign_private.creator_payment_adjustment_allocations where deal_id = v_held.deal_id)
    or exists (select from cosign_private.stripe_live_payment_clearance_receipts where quote_id = v_held_quote) then
    raise exception 'An entirely pre-clear return changed Creator accounting or clearance evidence';
  end if;

  -- Make sure the shared legacy reducer cannot create competing evidence on a
  -- Stripe Live obligation, regardless of its configured provider label.
  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  begin
    perform * from public.apply_verified_deal_payment_adjustment_provider_event(v_paid.obligation_id,
      'local_reversal_processor', 'evt_fixtureGenericReversal', 'refund', clock_timestamp(), 500, 'USD', v_hash);
    raise exception 'The generic adjustment reducer created Stripe Live wallet evidence';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_adjustment_evidence_required' then raise; end if;
  end;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_test.obligation_id, 'local_reversal_processor',
      'evt_fixtureGenericTestClearance', 'funds_cleared', clock_timestamp(), v_principal, 'USD', v_hash, null);
    raise exception 'Generic provider moved a Stripe Test charge into the wallet';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_cannot_clear' then raise; end if;
  end;
  perform set_config('request.jwt.claim.role', '', true);
  v_partial_at := clock_timestamp();
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_paid_charge, v_paid_pi,
    v_paid_refund, 'refund', v_paid_evt, v_partial_at, 999, 'USD', v_hash);
  if v_result.obligation_id is distinct from v_paid.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'The partially adjusted payment lost its immutable cleared funding state';
  end if;
  reset role;
  select allocation.* into strict v_allocation from cosign_private.creator_payment_adjustment_allocations allocation
  join cosign_private.deal_payment_adjustment_events event on event.event_id = allocation.adjustment_event_id
  where allocation.deal_id = v_paid.deal_id and event.event_type = 'refund';
  if v_allocation.amount_minor is distinct from v_partial_loss
    or v_allocation.wallet_recovered_minor is distinct from 500::bigint
    or v_allocation.cosign_absorbed_minor is distinct from v_partial_loss - 500
    or not exists (select from cosign_private.creator_wallet_ledger_entries entry
      where entry.id = v_allocation.wallet_ledger_entry_id and entry.owner_user_id = v_creator
        and entry.amount_minor = -500 and entry.currency_code = 'USD' and entry.entry_type = 'creator_payment_reversal') then
    raise exception 'The gross partial refund did not allocate floor(principal * 999 / gross) without taking reserved funds';
  end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_paid.deal_id, v_paid.obligation_id, v_paid_quote, v_paid_pi) is distinct from 'adjusted' then
    raise exception 'A post-clear partial refund did not read as adjusted';
  end if;
  select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_paid.deal_id) cycle
    where cycle->>'obligation_id' = v_paid.obligation_id::text;
  if v_cycle->>'live_reversal_state' is distinct from 'adjusted' or v_cycle->>'cycle_state' is distinct from 'paid' then
    raise exception 'Participant cycle did not project a partial adjustment without rewriting settled funding';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_paid_charge, v_paid_pi,
    v_paid_refund, 'refund', v_paid_evt, v_partial_at, 999, 'USD', v_hash);
  if v_result.ignored is distinct from false or v_result.duplicate is distinct from true then
    raise exception 'Same Stripe refund event was not recognized as a duplicate';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_paid_charge, v_paid_pi,
    v_paid_refund, 'refund', 'evt_localReversalAlias03', v_partial_at + interval '1 second', 999, 'USD', repeat('c', 64));
  if v_result.ignored is distinct from false or v_result.duplicate is distinct from true then
    raise exception 'Alias of the same Stripe refund was not recognized as a duplicate';
  end if;
  perform pg_temp.expect_live_reversal_denied(v_paid_charge, v_paid_pi, v_paid_refund, 'refund', v_paid_evt,
    v_partial_at, 999, 'USD', repeat('d', 64), '23505');
  perform pg_temp.expect_live_reversal_denied(v_paid_charge, v_paid_pi, v_paid_refund, 'refund', 'evt_fixtureChangedRefund',
    v_partial_at, 1000, 'USD', v_hash, '23505');
  perform pg_temp.expect_live_reversal_denied(v_paid_charge, v_paid_pi, 're_fixtureChangedRefund', 'refund', v_paid_evt,
    v_partial_at, 999, 'USD', v_hash, '23505');
  v_lost_at := clock_timestamp();
  -- Refund and dispute amounts can overlap at Stripe. Clamp their total at
  -- the signed gross before calculating the marginal Creator loss.
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_paid_charge, v_paid_pi,
    v_paid_dispute, 'chargeback', v_lost_evt, v_lost_at, 4500, 'USD', repeat('d', 64));
  if v_result.obligation_id is distinct from v_paid.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'The final lost dispute did not preserve its prior funding and new loss';
  end if;
  reset role;

  select allocation.* into strict v_allocation from cosign_private.creator_payment_adjustment_allocations allocation
  join cosign_private.deal_payment_adjustment_events event on event.event_id = allocation.adjustment_event_id
  where allocation.deal_id = v_paid.deal_id and event.event_type = 'chargeback';
  if v_allocation.amount_minor is distinct from v_marginal_loss
    or v_allocation.wallet_recovered_minor is distinct from 0::bigint
    or v_allocation.cosign_absorbed_minor is distinct from v_marginal_loss
    or v_allocation.wallet_ledger_entry_id is not null
    or (select sum(amount_minor) from cosign_private.creator_payment_adjustment_allocations
      where deal_id = v_paid.deal_id) is distinct from v_principal::numeric
    or (select count(*) from cosign_private.creator_wallet_ledger_entries
      where deal_id = v_paid.deal_id and owner_user_id = v_creator and entry_type = 'creator_payment_reversal') <> 1
    or (select to_jsonb(request) from cosign_private.creator_wallet_withdrawal_requests request
      where request.withdrawal_id = v_withdrawal) is distinct from v_withdrawal_before
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id = v_test.deal_id)
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_count then
    raise exception 'Cumulative loss changed the reserve, wallet debit count, Test money, or delivery';
  end if;
  if (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries
      where owner_user_id = v_referrer and currency_code = 'USD') is distinct from 1504::numeric
    or (select to_jsonb(request) from cosign_private.creator_wallet_withdrawal_requests request
      where request.withdrawal_id = v_referral_withdrawal) is distinct from v_referral_withdrawal_before
    or not exists (select from cosign_private.referral_reward_reversals
      where reward_id = v_reward and amount_minor = 1 and wallet_recovered_minor = 1 and cosign_absorbed_minor = 0)
    or not exists (select from cosign_private.referral_reward_reversals
      where reward_id = v_reward and amount_minor = 5 and wallet_recovered_minor = 0 and cosign_absorbed_minor = 5) then
    raise exception 'A claimed referral reversal consumed the recipient’s reserved payout or lost the Cosign shortfall';
  end if;
  if (select count(*) from cosign_private.stripe_live_payment_reversal_receipts) <> 4
    or (select count(*) from cosign_private.stripe_live_payment_reversal_deliveries) <> 5
    or not exists (select from cosign_private.stripe_live_payment_reversal_receipts
      where provider_adjustment_id = v_paid_dispute and quote_id = v_paid_quote
        and gross_minor = 4500 and principal_minor = v_marginal_loss and was_cleared)
    or not exists (select from cosign_private.stripe_live_payment_reversal_deliveries
      where provider_event_id = 'evt_localReversalAlias03' and provider_adjustment_id = v_paid_refund
        and payload_sha256 = repeat('c', 64)) then
    raise exception 'Exact, alias, or rejected reversal evidence changed the receipt ledger';
  end if;
  begin
    delete from cosign_private.stripe_live_payment_reversal_receipts where provider_adjustment_id = v_paid_refund;
    raise exception 'A Stripe reversal receipt was removed';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_held.deal_id, v_held.obligation_id, v_held_quote, v_held_pi) is distinct from 'reversed'
    or public.get_my_stripe_live_checkout_status(v_paid.deal_id, v_paid.obligation_id, v_paid_quote, v_paid_pi) is distinct from 'reversed'
    or public.get_my_stripe_live_checkout_status(v_paid.deal_id, v_paid.obligation_id, v_held_quote, v_paid_pi) is distinct from 'unverified' then
    raise exception 'Terminal Brand checkout read lost exact intent or reversal state';
  end if;
  foreach v_actor in array array[v_owner, v_creator] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    if (select count(*) from public.list_deal_payment_event_records(v_held.deal_id)
        where event_type = 'funding_returned_to_brand') <> 1
      or (select count(*) from public.list_deal_payment_event_records(v_paid.deal_id)
        where event_type in ('funding_refund_recorded', 'funding_chargeback_recorded')) <> 2 then
      raise exception 'Participant history lost the available refund, chargeback, or return labels';
    end if;
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_test.deal_id) cycle
      where cycle->>'obligation_id' = v_test.obligation_id::text;
    if v_cycle->>'funding_status' is distinct from 'received' or v_cycle->>'test_receipt_verified' is distinct from 'true'
      or v_cycle->>'live_reversal_state' is not null then
      raise exception 'The independent Test fixture lost its processing Test-only receipt';
    end if;
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_held.deal_id) cycle
      where cycle->>'obligation_id' = v_held.obligation_id::text;
    if v_cycle->>'live_reversal_state' is distinct from 'reversed' or v_cycle->>'cycle_state' is distinct from 'returned' then
      raise exception 'Participant cycle lost exact pre-clear return state';
    end if;
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_paid.deal_id) cycle
      where cycle->>'obligation_id' = v_paid.obligation_id::text;
    if v_cycle->>'live_reversal_state' is distinct from 'reversed' or v_cycle->>'cycle_state' is distinct from 'paid' then
      raise exception 'Participant cycle lost exact full reversal of a historically paid state';
    end if;
  end loop;
  v_wallet := public.get_my_creator_wallet_snapshot();
  if (select (balance->>'balance_minor')::bigint from jsonb_array_elements(v_wallet->'balances') balance
    where balance->>'currency_code' = 'USD') is distinct from v_balance_before - 500 then
    raise exception 'Normal wallet read did not preserve precisely the reserved balance after the reversal';
  end if;
  reset role;
end;
$$;

rollback;
select 'stripe_live_payment_reversals PASS' as result;

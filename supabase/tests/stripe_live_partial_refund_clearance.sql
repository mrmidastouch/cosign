-- Rollback-only exact Stripe capture, signed refund events, and provider
-- balance facts for real signed installments. No provider or payout calls.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_partial_clearance_denied(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Partial refund clearance passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

do $$
declare
  v_claim_rpc constant text := 'public.claim_stripe_live_partial_refund_clearance(integer)';
  v_apply_rpc constant text := 'public.apply_verified_stripe_live_partial_refund_clearance(uuid,text,text,bigint,bigint,bigint,text,timestamptz,timestamptz,text,jsonb)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := 'd9900000-0000-4000-8000-000000000001';
  v_owner constant uuid := 'd9900000-0000-4000-8000-000000000002';
  v_workspace constant uuid := 'd9910000-0000-4000-8000-000000000001';
  v_template constant text := 'itmpl_LocalPartialRelease';
  v_persona_ref constant text := 'inq_LocalPartialRelease';
  v_partial_pi constant text := 'pi_LocalPartialRelease01';
  v_full_pi constant text := 'pi_LocalPartialRelease02';
  v_dispute_pi constant text := 'pi_LocalPartialRelease03';
  v_plain_pi constant text := 'pi_LocalPartialRelease04';
  v_partial_charge constant text := 'ch_LocalPartialRelease01';
  v_full_charge constant text := 'ch_LocalPartialRelease02';
  v_dispute_charge constant text := 'ch_LocalPartialRelease03';
  v_plain_charge constant text := 'ch_LocalPartialRelease04';
  v_first_refund constant text := 're_LocalPartialRelease01A';
  v_second_refund constant text := 're_LocalPartialRelease01B';
  v_transaction constant text := 'txn_LocalPartialReleaseCapture';
  v_hash constant text := repeat('a', 64);
  v_gross constant bigint := 5206;
  v_principal constant bigint := 5000;
  v_refunded_gross constant bigint := 1100;
  v_first_principal_loss constant bigint := 959;
  v_second_principal_loss constant bigint := 97;
  v_remaining_principal constant bigint := 3944;
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_profile uuid;
  v_partial record;
  v_full record;
  v_dispute record;
  v_plain record;
  v_verification record;
  v_fixture record;
  v_result record;
  v_denied jsonb;
  v_partial_quote uuid;
  v_full_quote uuid;
  v_dispute_quote uuid;
  v_plain_quote uuid;
  v_capture_at timestamptz;
  v_first_at timestamptz;
  v_second_at timestamptz;
  v_checked_at timestamptz;
  v_first_evidence jsonb;
  v_second_evidence jsonb;
  v_refunds jsonb;
  v_allocation record;
  v_creator_balance bigint;
  v_wallet jsonb;
  v_cycle jsonb;
  v_before_counts bigint[];
  v_rpc text;
  v_actor uuid;
begin
  foreach v_rpc in array array[v_claim_rpc, v_apply_rpc] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Partial clearance routine % is not service-only', v_rpc;
    end if;
  end loop;
  if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = 'stripe_live_partial_refund_policies' and rowsecurity)
    or has_table_privilege('anon', 'cosign_private.stripe_live_partial_refund_policies', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.stripe_live_partial_refund_policies', 'select,insert,update,delete')
    or has_table_privilege('service_role', 'cosign_private.stripe_live_partial_refund_policies', 'select,insert,update,delete')
    or exists (select from cosign_private.stripe_live_partial_refund_policies) then
    raise exception 'Partial release policy exposed privileged data or was seeded';
  end if;
  insert into auth.users (id, email, created_at, updated_at, confirmed_at)
    values (v_creator, 'local-stripe-partial-release@example.test', now(), now(), now()),
      (v_owner, 'local-stripe-partial-release-brand@example.test', now(), now(), now());
  insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
    values ('creator', 'local_partial_refund_release', 'Disposable Partial Release Creator', v_creator, now())
    returning id into strict v_profile;
  insert into public.creator_accounts (user_id, profile_id, onboarding_state) values (v_creator, v_profile, 'complete');
  insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
    values ('brand', 'local_partial_refund_brand', 'Disposable Partial Release Brand', v_owner, now())
    returning id into strict v_profile;
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_workspace, v_profile, v_owner);
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_owner, 'owner');
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_partial from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_full from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_dispute from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_plain from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-partial-refund-release-fee', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select * into strict v_verification from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, gen_random_uuid(), v_template);
  if public.bind_brand_business_verification_live_attempt(v_verification.attempt_id, v_owner, v_persona_ref, clock_timestamp())
    is distinct from true then raise exception 'Exact Production verification fixture could not bind'; end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPartialReleaseVerified', v_verification.attempt_id,
    v_persona_ref, 'verified', clock_timestamp(), v_hash, v_template);
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select quote_id into strict v_partial_quote from public.quote_my_stripe_live_payment_intent(v_partial.obligation_id);
  select quote_id into strict v_full_quote from public.quote_my_stripe_live_payment_intent(v_full.obligation_id);
  select quote_id into strict v_dispute_quote from public.quote_my_stripe_live_payment_intent(v_dispute.obligation_id);
  select quote_id into strict v_plain_quote from public.quote_my_stripe_live_payment_intent(v_plain.obligation_id);
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled) values ('stripe_live', true);
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  for v_fixture in select * from (values
      (v_partial.obligation_id, v_partial_quote, v_partial_pi, v_partial_charge, 'evt_LocalPartialReleaseCapture01'),
      (v_full.obligation_id, v_full_quote, v_full_pi, v_full_charge, 'evt_LocalPartialReleaseCapture02'),
      (v_dispute.obligation_id, v_dispute_quote, v_dispute_pi, v_dispute_charge, 'evt_LocalPartialReleaseCapture03'),
      (v_plain.obligation_id, v_plain_quote, v_plain_pi, v_plain_charge, 'evt_LocalPartialReleaseCapture04')
    ) fixture(obligation_id, quote_id, intent_id, charge_id, event_id) loop
    perform * from public.bind_stripe_live_payment_intent_fee_quote(v_fixture.obligation_id, v_fixture.quote_id,
      v_fixture.intent_id, v_gross, 'USD', 'requires_payment_method', true, v_fixture.obligation_id, 2, v_fixture.quote_id);
    v_capture_at := date_trunc('second', clock_timestamp());
    perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_fixture.obligation_id, v_fixture.quote_id,
      v_fixture.intent_id, v_fixture.charge_id, 2, v_fixture.event_id, v_capture_at, v_gross, 'USD', v_hash);
  end loop;
  v_first_at := clock_timestamp();
  perform * from public.apply_verified_stripe_live_payment_reversal(v_partial_charge, v_partial_pi, v_first_refund,
    'refund', 'evt_LocalPartialReleaseRefund01A', v_first_at, 999, 'USD', repeat('b', 64));
  perform * from public.apply_verified_stripe_live_payment_reversal(v_full_charge, v_full_pi, 're_LocalPartialReleaseFull',
    'refund', 'evt_LocalPartialReleaseFull', clock_timestamp(), v_gross, 'USD', repeat('c', 64));
  perform * from public.apply_verified_stripe_live_payment_reversal(v_dispute_charge, v_dispute_pi, 'dp_LocalPartialReleaseDispute',
    'chargeback', 'evt_LocalPartialReleaseDispute', clock_timestamp(), 999, 'USD', repeat('d', 64));
  reset role;

  if exists (select from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator)
    or exists (select from cosign_private.creator_payment_adjustment_allocations where creator_user_id = v_creator) then
    raise exception 'Signed prerequisites credited or debited unsettled Creator funds';
  end if;
  v_first_evidence := jsonb_build_object('refund_id', v_first_refund, 'balance_transaction_id', 'txn_LocalPartialRefund01A',
    'gross_minor', 999, 'net_debit_minor', 999, 'available_at', date_trunc('second', v_first_at));
  v_checked_at := clock_timestamp();
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role service_role;
  perform pg_temp.expect_partial_clearance_denied('select * from public.claim_stripe_live_partial_refund_clearance(1)', '42501');
  perform pg_temp.expect_partial_clearance_denied(format(
    'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
    v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash, jsonb_build_array(v_first_evidence)), '42501');
  perform set_config('request.jwt.claim.role', '', true);
  if exists (select from public.claim_stripe_live_partial_refund_clearance(5)) then
    raise exception 'Default-off partial release claimed an exact held Live refund';
  end if;
  perform pg_temp.expect_partial_clearance_denied(format(
    'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
    v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash, jsonb_build_array(v_first_evidence)),
    '55000', 'stripe_live_partial_refund_not_configured');
  reset role;
  insert into cosign_private.stripe_live_partial_refund_policies (policy_version) values (v_policy);
  set local role service_role;
  if exists (select from public.claim_stripe_live_partial_refund_clearance(5)) then
    raise exception 'Unapproved partial release policy was enabled by inserting a version';
  end if;
  reset role;
  update cosign_private.stripe_live_partial_refund_policies set enabled = true where policy_version = v_policy;
  set local role service_role;
  select * into strict v_result from public.claim_stripe_live_partial_refund_clearance(5);
  if v_result.quote_id is distinct from v_partial_quote or v_result.obligation_id is distinct from v_partial.obligation_id
    or v_result.payment_intent_id is distinct from v_partial_pi or v_result.charge_id is distinct from v_partial_charge
    or v_result.brand_total_minor is distinct from v_gross or v_result.creator_amount_minor is distinct from v_principal
    or v_result.currency_code is distinct from 'USD' or v_result.refunded_gross_minor is distinct from 999::bigint
    or exists (select from public.claim_stripe_live_partial_refund_clearance(5)) then
    raise exception 'Partial claim did not isolate and reserve only the exact eligible refund';
  end if;
  select * into strict v_result from public.claim_stripe_live_payment_clearance(5);
  if v_result.quote_id is distinct from v_plain_quote then
    raise exception 'Normal clearance exposed a partial, fully refunded, or disputed charge';
  end if;
  v_second_at := clock_timestamp();
  perform * from public.apply_verified_stripe_live_payment_reversal(v_partial_charge, v_partial_pi, v_second_refund,
    'refund', 'evt_LocalPartialReleaseRefund01B', v_second_at, 101, 'USD', repeat('e', 64));
  v_second_evidence := jsonb_build_object('refund_id', v_second_refund, 'balance_transaction_id', 'txn_LocalPartialRefund01B',
    'gross_minor', 101, 'net_debit_minor', 101, 'available_at', date_trunc('second', v_second_at));
  v_refunds := jsonb_build_array(v_first_evidence, v_second_evidence);
  v_checked_at := clock_timestamp();
  reset role;
  select array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
    (select count(*) from cosign_private.creator_payment_adjustment_allocations),
    (select count(*) from cosign_private.stripe_live_payment_clearance_receipts),
    (select count(*) from cosign_private.creator_wallet_withdrawal_requests),
    (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
    (select count(*) from cosign_private.creator_wallet_live_payout_execution),
    (select count(*) from cosign_private.notification_delivery_outbox)] into v_before_counts;
  set local role service_role;
  for v_fixture in select * from (values
    (v_partial_quote, v_partial_charge, 140::bigint, 5066::bigint, jsonb_build_array(v_first_evidence), 'stripe_live_partial_refund_mismatch'),
    (v_partial_quote, v_partial_charge, 180::bigint, 5026::bigint, v_refunds, 'stripe_live_partial_refund_net_insufficient'),
    (v_full_quote, v_full_charge, 140::bigint, 5066::bigint, v_refunds, 'stripe_live_partial_refund_mismatch'),
    (v_dispute_quote, v_dispute_charge, 140::bigint, 5066::bigint, v_refunds, 'stripe_live_partial_refund_mismatch'),
    (v_plain_quote, v_plain_charge, 140::bigint, 5066::bigint, v_refunds, 'stripe_live_partial_refund_mismatch'),
    (v_partial_quote, v_full_charge, 140::bigint, 5066::bigint, v_refunds, 'stripe_live_partial_refund_mismatch')
  ) denied(quote_id, charge_id, fee, net, refunds, error_name) loop
    perform pg_temp.expect_partial_clearance_denied(format(
      'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,%s,%s,%L,%L,%L,%L,%L)',
      v_fixture.quote_id, v_fixture.charge_id, v_transaction, v_fixture.fee, v_fixture.net,
      'USD', v_capture_at, v_checked_at, v_hash, v_fixture.refunds), '55000', v_fixture.error_name);
  end loop;
  foreach v_denied in array array[
    jsonb_build_array(v_first_evidence, v_first_evidence),
    jsonb_build_array(v_first_evidence, v_second_evidence || '{"balance_transaction_id":"txn_LocalPartialRefund01A"}'::jsonb),
    jsonb_build_array(v_first_evidence, v_second_evidence || '{"gross_minor":102}'::jsonb),
    jsonb_build_array(v_first_evidence, v_second_evidence || jsonb_build_object('available_at', v_checked_at + interval '1 minute'))
  ] loop
    perform pg_temp.expect_partial_clearance_denied(format(
      'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
      v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash, v_denied),
      '55000', 'stripe_live_partial_refund_mismatch');
  end loop;
  perform pg_temp.expect_partial_clearance_denied(format(
    'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
    v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash,
    jsonb_build_array(v_first_evidence, v_second_evidence || '{"provider_note":"should not be stored"}'::jsonb)),
    '22023', 'invalid_stripe_live_partial_refund_clearance');
  perform pg_temp.expect_partial_clearance_denied(format(
    'select * from public.apply_verified_stripe_live_payment_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L)',
    v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash),
    '55000', 'stripe_live_payment_funding_evidence_required');
  reset role;
  if array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
    (select count(*) from cosign_private.creator_payment_adjustment_allocations),
    (select count(*) from cosign_private.stripe_live_payment_clearance_receipts),
    (select count(*) from cosign_private.creator_wallet_withdrawal_requests),
    (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
    (select count(*) from cosign_private.creator_wallet_live_payout_execution),
    (select count(*) from cosign_private.notification_delivery_outbox)] is distinct from v_before_counts then
    raise exception 'Rejected partial clearance changed the wallet, payment evidence, or outbound state';
  end if;

  -- Even within the clearance transaction, a wallet shortfall cannot turn the
  -- prefunding refund into a Cosign charge while making Creator funds spendable.
  begin
    insert into cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, amount_minor, entry_type, source_key)
      values (v_creator, 'USD', -4500, 'adjustment', 'disposable-partial-clearance-wallet-shortfall');
    set local role service_role;
    perform pg_temp.expect_partial_clearance_denied(format(
      'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
      v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash, v_refunds),
      '55000', 'stripe_live_partial_refund_allocation_unavailable');
    reset role;
    if exists (select from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and amount_minor > 0)
      or exists (select from cosign_private.stripe_live_partial_refund_clearance_receipts where quote_id = v_partial_quote)
      or exists (select from cosign_private.creator_payment_adjustment_allocations where creator_user_id = v_creator) then
      raise exception 'Insufficient atomic allocation left a credit, debit allocation, or partial clearance receipt';
    end if;
    raise exception 'Restore the original synthetic balance to finish the positive case' using errcode = 'P5111';
  exception when sqlstate 'P5111' then null;
  end;

  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_partial_refund_clearance(v_partial_quote,
    v_partial_charge, v_transaction, v_gross, 140, 5066, 'USD', v_capture_at, v_checked_at, v_hash, v_refunds);
  if v_result.obligation_id is distinct from v_partial.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.duplicate is distinct from false then
    raise exception 'Exact verified balance evidence did not clear the partially refunded payment';
  end if;
  reset role;
  if not exists (select from cosign_private.stripe_live_partial_refund_clearance_receipts where quote_id = v_partial_quote
      and policy_version = v_policy and balance_transaction_id = v_transaction and refunds = v_refunds
      and refunded_gross_minor = v_refunded_gross and refunded_principal_minor = v_first_principal_loss + v_second_principal_loss
      and refund_debit_minor = v_refunded_gross and remaining_balance_minor = 3966
      and remaining_principal_minor = v_remaining_principal and checked_at = v_checked_at and payload_sha256 = v_hash)
    or not exists (select from cosign_private.stripe_live_payment_clearance_receipts
      where quote_id = v_partial_quote and balance_transaction_id = v_transaction and checked_at = v_checked_at)
    or not cosign_private.stripe_live_payment_clearance_matches(v_partial_quote, v_checked_at)
    or exists (select from cosign_private.stripe_live_partial_refund_checks where quote_id = v_partial_quote) then
    raise exception 'Partial clearance did not preserve the signed amount, exact balance receipt, or terminal queue';
  end if;
  for v_fixture in select * from (values ('evt_LocalPartialReleaseRefund01A', v_first_principal_loss),
    ('evt_LocalPartialReleaseRefund01B', v_second_principal_loss)) refund(provider_event_id, principal_loss) loop
    select allocation.* into strict v_allocation from cosign_private.creator_payment_adjustment_allocations allocation
    join cosign_private.deal_payment_adjustment_events event on event.event_id = allocation.adjustment_event_id
    where allocation.deal_id = v_partial.deal_id and event.provider_event_id = v_fixture.provider_event_id;
    if v_allocation.amount_minor is distinct from v_fixture.principal_loss
      or v_allocation.wallet_recovered_minor is distinct from v_fixture.principal_loss
      or v_allocation.cosign_absorbed_minor is distinct from 0::bigint
      or not exists (select from cosign_private.creator_wallet_ledger_entries entry
        where entry.id = v_allocation.wallet_ledger_entry_id and entry.owner_user_id = v_creator
          and entry.entry_type = 'creator_payment_reversal' and entry.amount_minor = -v_fixture.principal_loss) then
      raise exception 'Verified refund did not deduct its exact marginal principal through ordinary Wallet allocation';
    end if;
  end loop;

  update cosign_private.stripe_live_partial_refund_policies set enabled = false where policy_version = v_policy;
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_partial_refund_clearance(v_partial_quote,
    v_partial_charge, v_transaction, v_gross, 140, 5066, 'USD', v_capture_at,
    v_checked_at + interval '1 second', repeat('f', 64), jsonb_build_array(v_second_evidence, v_first_evidence));
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate is distinct from true
    or exists (select from public.claim_stripe_live_partial_refund_clearance(5)) then
    raise exception 'Reordered exact completed release became new work after its policy was disabled';
  end if;
  perform pg_temp.expect_partial_clearance_denied(format(
    'select * from public.apply_verified_stripe_live_partial_refund_clearance(%L,%L,%L,5206,140,5066,%L,%L,%L,%L,%L)',
    v_partial_quote, v_partial_charge, v_transaction, 'USD', v_capture_at, v_checked_at, v_hash,
    jsonb_build_array(v_first_evidence, v_second_evidence || '{"balance_transaction_id":"txn_LocalPartialRefundWrong"}'::jsonb)),
    '23505', 'stripe_live_partial_refund_clearance_conflict');
  reset role;
  if (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and deal_id = v_partial.deal_id
      and entry_type = 'creator_payment' and amount_minor = v_principal) <> 1
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and deal_id = v_partial.deal_id
      and entry_type = 'creator_payment_reversal') <> 2
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD')
      is distinct from v_remaining_principal::numeric then
    raise exception 'Clearance or exact replay made more than the remaining verified principal spendable';
  end if;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  foreach v_actor in array array[v_owner, v_creator] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_partial.deal_id) cycle
      where cycle->>'obligation_id' = v_partial.obligation_id::text;
    if v_cycle->>'funding_status' is distinct from 'cleared' or v_cycle->>'cycle_state' is distinct from 'paid'
      or v_cycle->>'live_reversal_state' is distinct from 'adjusted'
      or (select count(*) from public.list_deal_payment_event_records(v_partial.deal_id)
        where event_type = 'funding_refund_recorded') <> 2
      or (select count(*) from public.list_deal_payment_event_records(v_partial.deal_id) where event_type = 'funds_cleared') <> 1 then
      raise exception 'The participant view duplicated a refund event or lost exact financial status';
    end if;
  end loop;
  v_wallet := public.get_my_creator_wallet_snapshot();
  select (balance->>'balance_minor')::bigint into strict v_creator_balance from jsonb_array_elements(v_wallet->'balances') balance
    where balance->>'currency_code' = 'USD';
  if v_creator_balance is distinct from v_remaining_principal then
    raise exception 'Normal Creator Wallet showed the unreduced gross credit';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_reversal(v_partial_charge, v_partial_pi,
    're_LocalPartialReleaseLater', 'refund', 'evt_LocalPartialReleaseLater', clock_timestamp(), v_gross - v_refunded_gross,
    'USD', repeat('c', 64));
  if v_result.funding_status is distinct from 'cleared' or v_result.ignored is distinct from false
    or v_result.duplicate is distinct from false then raise exception 'The later provider refund lost exact existing clearance'; end if;
  select * into strict v_result from public.apply_verified_stripe_live_partial_refund_clearance(v_partial_quote,
    v_partial_charge, v_transaction, v_gross, 140, 5066, 'USD', v_capture_at, v_checked_at, v_hash, v_refunds);
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate is distinct from true then
    raise exception 'Later refund prevented replay of the historical exact release facts';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_partial.deal_id, v_partial.obligation_id, v_partial_quote, v_partial_pi)
      is distinct from 'reversed'
    or public.get_my_stripe_live_checkout_status(v_full.deal_id, v_full.obligation_id, v_full_quote, v_full_pi)
      is distinct from 'reversed'
    or public.get_my_stripe_live_checkout_status(v_dispute.deal_id, v_dispute.obligation_id, v_dispute_quote, v_dispute_pi)
      is distinct from 'closed'
    or (select count(*) from public.list_deal_payment_event_records(v_partial.deal_id)
      where event_type = 'funding_refund_recorded') <> 3 then
    raise exception 'Signed mixed pre-/post-clearance refunds did not prove a full reversal on the exact checkout';
  end if;
  reset role;
  if (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD')
      is distinct from 0::numeric
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator) <> 4
    or exists (select from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and deal_id <> v_partial.deal_id)
    or (select count(*) from cosign_private.stripe_live_partial_refund_clearance_receipts where quote_id = v_partial_quote) <> 1
    or array[(select count(*) from cosign_private.creator_wallet_withdrawal_requests),
      (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
      (select count(*) from cosign_private.creator_wallet_live_payout_execution),
      (select count(*) from cosign_private.notification_delivery_outbox)] is distinct from v_before_counts[4:7] then
    raise exception 'Later refund duplicated release, spilled into another deal, or initiated a payout or delivery';
  end if;
end;
$$;

rollback;
select 'stripe_live_partial_refund_clearance PASS' as result;

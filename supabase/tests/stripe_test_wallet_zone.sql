-- Rollback-only Test receipts, non-Test clearance, and verified payout facts.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_wallet_zone_denial(p_statement text, p_state text, p_error text)
returns void language plpgsql as $$
begin
  execute p_statement;
  raise exception 'Wallet operation passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or sqlerrm <> p_error then raise; end if;
end;
$$;

create function pg_temp.record_test_wallet_capture(
  p_obligation uuid, p_intent text, p_event text, p_occurred_at timestamptz, p_fee_bound boolean
) returns uuid
language plpgsql as $$
declare
  v_quote uuid := gen_random_uuid();
  v_result record;
begin
  insert into cosign_private.stripe_test_payment_intents
    (obligation_id, contract_version, amount_minor, currency_code, idempotency_key, payment_intent_id,
      payment_intent_status, bound_at)
    values (p_obligation, 2, 5000, 'USD', 'cosign_staging_pi_' || p_obligation::text,
      p_intent, 'requires_payment_method', clock_timestamp());
  if p_fee_bound then
    insert into cosign_private.stripe_test_payment_fee_quotes
      (quote_id, obligation_id, contract_version, creator_amount_minor, currency_code, cosign_fee_basis_points,
        cosign_fee_minor, stripe_fee_basis_points, stripe_fee_fixed_minor, stripe_processing_fee_minor,
        brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until)
      values (v_quote, p_obligation, 2, 5000, 'USD', 50, 25, 0, 0, 0, 5025,
        'isolated-test-wallet-fees', now(), now() + interval '1 day');
    select * into strict v_result from public.apply_verified_stripe_test_payment_succeeded_event(
      p_obligation, p_event, p_occurred_at, 5025, 'USD', repeat('a', 64), p_intent, v_quote);
  else
    select * into strict v_result from public.apply_verified_deal_payment_provider_event(
      p_obligation, 'stripe_test', p_event, 'funds_received', p_occurred_at, 5000, 'USD', repeat('a', 64), p_intent);
  end if;
  if v_result.funding_status is distinct from 'received' or v_result.duplicate then
    raise exception 'The synthetic Stripe Test charge did not establish its exact receipt state';
  end if;
  return case when p_fee_bound then v_quote else null end;
end;
$$;

do $$
declare
  v_reader constant text := 'public.get_my_creator_wallet_test_balances()';
  v_owner uuid := gen_random_uuid();
  v_only_test uuid := gen_random_uuid();
  v_profile uuid;
  v_brand uuid;
  v_workspace uuid;
  v_real record;
  v_test record;
  v_legacy record;
  v_other_test record;
  v_case record;
  v_result record;
  v_json jsonb;
  v_test_request uuid := gen_random_uuid();
  v_live_request uuid := gen_random_uuid();
  v_test_withdrawal uuid;
  v_live_withdrawal uuid;
  v_test_quote uuid;
  v_live_quote uuid;
  v_capture_quote uuid;
  v_connect_key text;
  v_test_account constant text := 'acct_TestWalletIsolated';
  v_test_intent constant text := 'pi_TestWalletIsolated';
  v_legacy_intent constant text := 'pi_TestWalletLegacy';
  v_capture_event constant text := 'evt_TestWalletIsolated';
  v_refund_event constant text := 'evt_TestWalletRefunded';
  v_dispute_event constant text := 'evt_TestWalletLost';
  v_provider_refund constant text := 're_TestWalletRefunded';
  v_provider_dispute constant text := 'dp_TestWalletLost';
  v_hash constant text := repeat('b', 64);
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_credit_at timestamptz;
  v_refund_at timestamptz;
  v_payout_at timestamptz;
  v_outbox_before bigint;
  v_real_snapshot jsonb;
  v_recipient_balance bigint;
begin
  if not has_function_privilege('authenticated', v_reader, 'execute')
    or has_function_privilege('anon', v_reader, 'execute')
    or has_function_privilege('service_role', v_reader, 'execute')
    or not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = 'stripe_test_wallet_adjustments' and rowsecurity)
    or has_table_privilege('service_role', 'cosign_private.stripe_test_wallet_adjustments', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.stripe_test_wallet_credits', 'select')
    or exists (select from cosign_private.creator_wallet_withdrawal_policy where singleton and withdrawals_enabled) then
    raise exception 'Stripe Test Wallet rollout changed private access or default-off state';
  end if;
  for v_case in select * from (values
    (v_owner, 'isolated_test_owner', v_test_account, 'acct_LiveWalletIsolated'),
    (v_only_test, 'isolated_test_only', 'acct_TestWalletOnly', 'acct_LiveWalletOnly')
  ) creators(actor, handle, test_account, live_account) loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_case.actor, v_case.handle || '@example.test', now(), now(), now());
    insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
      values ('creator', v_case.handle, 'Disposable Test Wallet Creator', v_case.actor, now())
      returning id into strict v_profile;
    insert into public.creator_accounts (user_id, profile_id, onboarding_state) values (v_case.actor, v_profile, 'complete');
    insert into public.creator_social_connections (creator_user_id, platform, provider_account_id, display_handle,
      state, ownership_verified_at) values
      (v_case.actor, 'tiktok', 'local-wallet-zone-tiktok-' || v_case.actor::text, '@localwalletfixture', 'healthy', now()),
      (v_case.actor, 'instagram', 'local-wallet-zone-instagram-' || v_case.actor::text, '@localwalletfixture', 'connected', now());
    insert into cosign_private.creator_stripe_test_connect_accounts (creator_user_id, stripe_account_id,
      creation_idempotency_key, details_submitted, payouts_enabled, transfers_active, last_checked_at)
      values (v_case.actor, v_case.test_account, 'cosign_test_connect_' || v_case.actor::text, true, true, true, clock_timestamp());
    perform set_config('request.jwt.claim.role', '', true);
    perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
    set local role service_role;
    select idempotency_key into strict v_connect_key from public.begin_creator_stripe_live_connect_setup(v_case.actor);
    if public.bind_creator_stripe_live_connect_account(v_case.actor, v_case.live_account, v_connect_key) is distinct from true
      or public.update_creator_stripe_live_connect_status(v_case.actor, v_case.live_account, true, true, true,
        0, false, false, clock_timestamp()) is distinct from true then
      raise exception 'Could not verify the separate local Live destination';
    end if;
    reset role;
  end loop;
  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_brand
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config
    set enabled = true, active_policy_version = 'installment-test-policy-v1' where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_real from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_owner, v_today, 'canonical');
  select * into strict v_test from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_owner, v_today, 'canonical');
  select * into strict v_legacy from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_owner, v_today, 'canonical');
  select * into strict v_other_test from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_only_test, v_today, 'canonical');
  insert into cosign_private.creator_wallet_live_withdrawal_fee_schedules (currency_code, minimum_amount_minor,
    stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, quotes_enabled)
    values ('USD', 1500, 100, 30, 'local-zone-live-payout-fees', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.creator_wallet_payout_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at)
    values ('USD', 100, 30, 'local-zone-test-payout-fees', now())
    on conflict (currency_code) do update set stripe_fee_basis_points = excluded.stripe_fee_basis_points,
      stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor, schedule_reference = excluded.schedule_reference,
      verified_at = excluded.verified_at;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_test', true), ('zone_local_approved_processor', true)
    on conflict (provider_code) do update set verified_events_enabled = excluded.verified_events_enabled;
  update public.deal_payment_obligations set submission_status = 'brand_reported_sent',
    brand_submitted_at = clock_timestamp(), version = version + 1 where id = v_real.obligation_id;
  v_credit_at := clock_timestamp();
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.apply_verified_deal_payment_provider_event(v_real.obligation_id, 'zone_local_approved_processor',
    'zone-real-received', 'funds_received', v_credit_at, 5000, 'USD', v_hash, null);
  select * into strict v_result from public.apply_verified_deal_payment_provider_event(
    v_real.obligation_id, 'zone_local_approved_processor', 'zone-real-cleared',
    'funds_cleared', v_credit_at + interval '1 second', 5000, 'USD', v_hash, null);
  if v_result.funding_status is distinct from 'cleared' then raise exception 'Disposable real payment did not clear'; end if;
  reset role;
  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = true where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  perform pg_temp.expect_wallet_zone_denial($q$select public.quote_my_creator_wallet_withdrawal(1500, 'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  if exists (select from public.get_my_creator_wallet_test_balances()) then
    raise exception 'A real campaign credit appeared as Test money';
  end if;
  v_real_snapshot := public.get_my_creator_wallet_snapshot();
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  v_credit_at := clock_timestamp();
  v_capture_quote := pg_temp.record_test_wallet_capture(v_test.obligation_id, v_test_intent, v_capture_event, v_credit_at, true);
  perform pg_temp.record_test_wallet_capture(v_legacy.obligation_id, v_legacy_intent,
    'evt_TestWalletLegacyReceipt', v_credit_at, false);
  perform pg_temp.record_test_wallet_capture(v_other_test.obligation_id, 'pi_TestWalletOnly',
    'evt_TestWalletOnlyReceipt', v_credit_at, true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_test_payment_succeeded_event(
    v_test.obligation_id, v_capture_event, v_credit_at, 5025, 'USD', repeat('a',64), v_test_intent, v_capture_quote);
  if v_result.duplicate is distinct from true then raise exception 'Exact Stripe Test capture replay was not idempotent'; end if;
  perform pg_temp.expect_wallet_zone_denial(format(
    'select * from public.apply_verified_stripe_test_payment_adjustment_provider_event(%L,%L,%L,1000,%L,%L,%L,%L)',
    'evt_TestWalletUnbound', 'refund', v_credit_at, 'USD', v_hash, v_legacy_intent, 're_TestWalletUnbound'),
    '55000', 'verified_stripe_test_adjustment_charge_mismatch');
  if exists (select from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_TestWalletUnrelated', 'refund', v_credit_at, 1000, 'USD', v_hash, 'pi_TestWalletUnrelated', 're_TestWalletUnrelated')) then
    raise exception 'Unrelated provider adjustment was matched to a Creator';
  end if;
  perform set_config('request.jwt.claim.role', 'service_role', true);
  perform pg_temp.expect_wallet_zone_denial(format(
    'select * from public.apply_verified_deal_payment_adjustment_provider_event(%L,%L,%L,%L,%L,1000,%L,%L,%L,%L)',
    v_test.obligation_id, 'stripe_test', 'evt_TestWalletGeneric', 'refund', v_credit_at, 'USD', v_hash, v_test_intent, 're_TestWalletGeneric'),
    '55000', 'stripe_test_adjustment_requires_test_wallet');
  reset role;
  if cosign_private.creator_wallet_test_balance(v_owner, 'USD') is distinct from 5000::numeric
    or cosign_private.creator_wallet_test_balance(v_only_test, 'USD') is distinct from 5000::numeric
    or cosign_private.creator_wallet_unreserved_withdrawal_balance(v_only_test, 'USD') is distinct from 0::numeric then
    raise exception 'Distinct fee-bound Test capture was duplicated, widened to a legacy receipt, or treated as real funds';
  end if;

  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = false where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if exists (select from public.get_my_creator_wallet_test_balances()) then
    raise exception 'Test balance read exposed receipts with Test withdrawal policy off';
  end if;
  reset role;
  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = true where singleton;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_only_test::text, true);
  v_json := public.quote_my_creator_wallet_withdrawal(1500, 'USD');
  if v_json->>'available_balance_minor' is distinct from '5000' then
    raise exception 'A Test-only creator could not spend the signed Test balance';
  end if;
  perform pg_temp.expect_wallet_zone_denial($q$select public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  if public.get_my_creator_wallet_snapshot()->'balances' is distinct from '[]'::jsonb then
    raise exception 'A fee-bound Test receipt appeared in the real Native wallet';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.get_my_creator_wallet_snapshot() is distinct from v_real_snapshot then
    raise exception 'Fee-bound or historical Test receipts changed the real Native wallet';
  end if;
  v_json := public.quote_my_creator_wallet_withdrawal(1500, 'USD');
  v_test_quote := (v_json->>'quote_id')::uuid;
  perform pg_temp.expect_wallet_zone_denial(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_test_quote, gen_random_uuid()), '22023', 'withdrawal_quote_unavailable');
  v_json := public.request_my_creator_wallet_withdrawal(v_test_quote, v_test_request);
  v_test_withdrawal := (v_json->>'withdrawal_id')::uuid;
  if v_test_withdrawal is null or public.request_my_creator_wallet_withdrawal(v_test_quote, v_test_request) is distinct from v_json then
    raise exception 'Exact Test Wallet reservation did not replay';
  end if;
  v_json := public.quote_my_creator_wallet_live_withdrawal(4000, 'USD');
  v_live_quote := (v_json->>'quote_id')::uuid;
  if v_json->>'available_balance_minor' is distinct from '5000' then
    raise exception 'A Test hold reduced available Live funds';
  end if;
  perform pg_temp.expect_wallet_zone_denial(format('select public.request_my_creator_wallet_withdrawal(%L,%L)',
    v_live_quote, gen_random_uuid()), '22023', 'withdrawal_quote_unavailable');
  v_live_withdrawal := (public.request_my_creator_wallet_live_withdrawal(v_live_quote, v_live_request)->>'withdrawal_id')::uuid;
  select amount_minor into strict v_recipient_balance from public.get_my_creator_wallet_test_balances() where currency_code = 'USD';
  select * into strict v_result from public.get_my_creator_wallet_overview() where currency_code = 'USD';
  if v_recipient_balance <> 3500 or v_live_withdrawal is null or v_result.balance_minor <> 5000
    or v_result.reserved_minor <> 4000 or v_result.available_minor <> 1000 or v_result.clearing_minor <> 0 then
    raise exception 'Both Wallet modes did not reserve only within their own balances and Web projections';
  end if;
  perform set_config('request.jwt.claim.sub', v_only_test::text, true);
  if public.get_my_creator_wallet_withdrawal_receipt(v_test_request, null) is not null
    or (select amount_minor from public.get_my_creator_wallet_test_balances() where currency_code = 'USD')
      is distinct from 5000::bigint then
    raise exception 'A different Creator could recover the other owner’s Test reservation or balance';
  end if;
  reset role;

  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;
  v_refund_at := v_credit_at + interval '1 second';
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  begin
    perform * from public.apply_verified_stripe_test_payment_adjustment_provider_event(
      'evt_TestWalletBeforePayoutLoss', 'chargeback', v_refund_at, 5025, 'USD', v_hash, v_test_intent, 'dp_TestWalletBeforePayoutLoss');
    perform pg_temp.expect_wallet_zone_denial(format('select public.begin_creator_wallet_withdrawal_payout(%L,%L,false)',
      v_owner, v_test_request), '22023', 'withdrawal_exceeds_available_balance');
    raise exception 'Restore signed-capture Test balance' using errcode = 'P0421';
  exception when sqlstate 'P0421' then null;
  end;
  select * into strict v_result from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    v_refund_event, 'refund', v_refund_at, 1000, 'USD', v_hash, v_test_intent, v_provider_refund);
  if v_result.duplicate is distinct from false or v_result.total_adjusted_minor <> 1000 then
    raise exception 'Verified partial refund did not remove exact Test funds';
  end if;
  select * into strict v_result from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    v_refund_event, 'refund', v_refund_at, 1000, 'USD', v_hash, v_test_intent, v_provider_refund);
  if v_result.duplicate is distinct from true or v_result.total_adjusted_minor <> 1000 then
    raise exception 'Exact refund replay charged the Test Wallet twice';
  end if;
  select * into strict v_result from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_TestWalletRefundedAlias', 'refund', v_refund_at + interval '1 second', 1000, 'USD',
    repeat('c', 64), v_test_intent, v_provider_refund);
  if v_result.duplicate is distinct from true or v_result.total_adjusted_minor <> 1000 then
    raise exception 'A separate signed delivery replayed the same economic refund';
  end if;
  perform pg_temp.expect_wallet_zone_denial(format(
    'select * from public.apply_verified_stripe_test_payment_adjustment_provider_event(%L,%L,%L,1001,%L,%L,%L,%L)',
    v_refund_event, 'refund', v_refund_at, 'USD', v_hash, v_test_intent, v_provider_refund),
    '23505', 'verified_stripe_test_adjustment_conflict');
  reset role;
  if cosign_private.creator_wallet_test_balance(v_owner, 'USD') is distinct from 4000::numeric
    or cosign_private.creator_wallet_test_unreserved_balance(v_owner, 'USD') is distinct from 2500::numeric
    or cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, 'USD') is distinct from 1000::numeric then
    raise exception 'Verified Test refund touched Live availability or ignored the Test hold';
  end if;

  set local role service_role;
  perform pg_temp.expect_wallet_zone_denial(format('select public.begin_creator_wallet_withdrawal_payout(%L,%L,false)',
    v_owner, v_live_request), '22023', 'withdrawal_request_unavailable');
  v_json := public.begin_creator_wallet_withdrawal_payout(v_owner, v_test_request, false);
  v_recipient_balance := (v_json->>'payout_amount_minor')::bigint;
  if v_json->>'withdrawal_id' is distinct from v_test_withdrawal::text
    or v_json->>'stripe_account_id' is distinct from v_test_account
    or v_json->>'payout_state' is distinct from 'processing'
    or public.record_creator_wallet_withdrawal_transfer(v_owner, v_test_request, v_test_account, 'tr_TestWalletIsolated')
      is distinct from true then
    raise exception 'Test payout worker did not bind the exact simulated reserve and destination';
  end if;
  v_json := public.record_creator_wallet_withdrawal_payout_created(
    v_owner, v_test_request, v_test_account, 1, 'po_TestWalletIsolated', v_recipient_balance, 'USD');
  if v_json->>'payout_state' is distinct from 'pending' then raise exception 'Exact local Test payout did not enter pending'; end if;
  v_payout_at := clock_timestamp();
  v_json := public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestWalletIsolatedPaid', v_hash, v_test_withdrawal, v_test_account, 1,
    'po_TestWalletIsolated', 'paid', v_recipient_balance, 'USD', v_payout_at);
  if v_json->>'status' is distinct from 'paid' or v_json->>'payout_state' is distinct from 'paid' then
    raise exception 'Verified Test payout did not replace the reservation with an exact Test debit';
  end if;
  v_json := public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestWalletIsolatedPaid', v_hash, v_test_withdrawal, v_test_account, 1,
    'po_TestWalletIsolated', 'paid', v_recipient_balance, 'USD', v_payout_at);
  if v_json->'duplicate' is distinct from 'true'::jsonb then raise exception 'Test payout replay was not idempotent'; end if;
  reset role;
  if cosign_private.creator_wallet_test_balance(v_owner, 'USD') is distinct from 2500::numeric
    or cosign_private.creator_wallet_test_unreserved_balance(v_owner, 'USD') is distinct from 2500::numeric
    or cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, 'USD') is distinct from 1000::numeric
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_owner
      and source_key = 'creator_withdrawal_paid:' || v_test_withdrawal::text and amount_minor = -1500) <> 1 then
    raise exception 'Test payout did not debit only its own balance exactly once';
  end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  if public.get_my_creator_wallet_snapshot() is distinct from v_real_snapshot
    or exists (select from public.list_my_creator_wallet_activity('transactions', null, null, 20)
      where entry_type = 'creator_withdrawal') then
    raise exception 'Verified Test payout debit leaked into real Native Wallet or Web transaction history';
  end if;
  select * into strict v_result from public.list_my_creator_wallet_activity('withdrawals', null, null, 20);
  v_json := public.get_my_creator_wallet_withdrawals();
  if v_result.entry_id is distinct from v_live_withdrawal or v_result.amount_minor is distinct from 4000::bigint
    or v_result.payout_state is distinct from 'not_started'
    or jsonb_array_length(v_json) is distinct from 1
    or v_json->0->>'withdrawal_id' is distinct from v_test_withdrawal::text
    or v_json->0->>'payout_state' is distinct from 'paid' then
    raise exception 'Ordinary withdrawal activity and Test history did not keep their mode-specific records';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    v_dispute_event, 'chargeback', v_refund_at + interval '2 seconds', 5025, 'USD', v_hash, v_test_intent, v_provider_dispute);
  if v_result.duplicate is distinct from false or v_result.total_adjusted_minor <> 5000 then
    raise exception 'Mixed refund and lost dispute did not cap the Test charge at its signed principal';
  end if;
  reset role;
  if cosign_private.creator_wallet_test_balance(v_owner, 'USD') is distinct from -1500::numeric
    or cosign_private.creator_wallet_test_unreserved_balance(v_owner, 'USD') is distinct from -1500::numeric
    or cosign_private.creator_wallet_test_balance(v_only_test, 'USD') is distinct from 5000::numeric
    or cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, 'USD') is distinct from 1000::numeric
    or exists (select from cosign_private.deal_payment_adjustment_events event where event.obligation_id = v_test.obligation_id)
    or exists (select from cosign_private.creator_wallet_ledger_entries entry
      where entry.deal_id in (v_test.deal_id, v_legacy.deal_id, v_other_test.deal_id))
    or (select funding_status from public.deal_payment_obligations where id = v_test.obligation_id) is distinct from 'received'
    or (select stage::text from public.deals where id = v_test.deal_id) is distinct from 'in_progress'
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before then
    raise exception 'Test loss altered a real obligation, benefit, ledger, Creator, or delivery';
  end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if (select amount_minor from public.get_my_creator_wallet_test_balances() where currency_code = 'USD') is distinct from 0::bigint
    or public.get_my_creator_wallet_snapshot() is distinct from v_real_snapshot then
    raise exception 'Test deficits were spendable or changed the real balance';
  end if;
  perform pg_temp.expect_wallet_zone_denial($q$select public.quote_my_creator_wallet_withdrawal(1500, 'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  reset role;
end;
$$;

rollback;
select 'stripe_test_wallet_zone PASS' as result;

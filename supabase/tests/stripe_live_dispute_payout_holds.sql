-- Rollback-only signed charges, Wallet reservations, and synthetic Stripe events.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_dispute_denial(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Dispute operation passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

do $$
declare
  v_rpc constant text := 'public.apply_verified_stripe_live_dispute_state(text,text,text,text,timestamptz,bigint,text,text,text,text)';
  v_creator constant uuid := 'd9b00000-0000-4000-8000-000000000001';
  v_other constant uuid := 'd9b00000-0000-4000-8000-000000000002';
  v_policy constant text := 'installment-test-policy-v1';
  v_won_pi constant text := 'pi_LocalDisputeWon';
  v_won_charge constant text := 'ch_LocalDisputeWon';
  v_won_dispute constant text := 'dp_LocalDisputeWon';
  v_lost_pi constant text := 'pi_LocalDisputeLost';
  v_lost_charge constant text := 'ch_LocalDisputeLost';
  v_lost_dispute constant text := 'dp_LocalDisputeLost';
  v_test_pi constant text := 'pi_LocalDisputeTest';
  v_live_account constant text := 'acct_LocalDisputeLive';
  v_test_account constant text := 'acct_LocalDisputeTest';
  v_gross constant bigint := 5206;
  v_principal constant bigint := 5000;
  v_reserved constant bigint := 6500;
  v_hash constant text := repeat('a', 64);
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_actor uuid;
  v_profile uuid;
  v_brand uuid;
  v_workspace uuid;
  v_won record;
  v_lost record;
  v_test record;
  v_case record;
  v_verification record;
  v_result record;
  v_allocation record;
  v_won_quote uuid;
  v_lost_quote uuid;
  v_test_quote uuid := gen_random_uuid();
  v_connect_key text;
  v_capture_at timestamptz;
  v_open_at timestamptz;
  v_won_at timestamptz;
  v_reinstated_at timestamptz;
  v_lost_at timestamptz;
  v_pending_quote uuid;
  v_saved_quote uuid;
  v_request constant uuid := 'd9b10000-0000-4000-8000-000000000001';
  v_unconsumed_request constant uuid := 'd9b10000-0000-4000-8000-000000000002';
  v_other_request constant uuid := 'd9b10000-0000-4000-8000-000000000003';
  v_test_request constant uuid := 'd9b10000-0000-4000-8000-000000000004';
  v_withdrawal uuid;
  v_other_withdrawal uuid;
  v_lease uuid;
  v_result_json jsonb;
  v_request_before jsonb;
  v_wallet_before numeric;
  v_entries_before bigint;
  v_outbox_before bigint;
  v_table text;
begin
  if not has_function_privilege('service_role', v_rpc, 'execute')
    or has_function_privilege('authenticated', v_rpc, 'execute')
    or has_function_privilege('anon', v_rpc, 'execute') then
    raise exception 'Dispute intake is not service-only';
  end if;
  foreach v_table in array array['stripe_live_disputes', 'stripe_live_dispute_deliveries'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Dispute rows were exposed through %', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.stripe_live_disputes)
    or exists (select from cosign_private.stripe_live_dispute_deliveries) then
    raise exception 'Dispute rows were seeded';
  end if;

  foreach v_actor in array array[v_creator, v_other] loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_actor, 'dispute-hold-' || v_actor::text || '@example.test', now(), now(), now());
    insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
      values ('creator', 'local_dispute_' || right(v_actor::text, 4), 'Disposable Dispute Creator', v_actor, now())
      returning id into strict v_profile;
    insert into public.creator_accounts (user_id, profile_id, onboarding_state)
      values (v_actor, v_profile, 'complete');
    insert into public.creator_social_connections (creator_user_id, platform, provider_account_id, display_handle,
      state, ownership_verified_at)
      values (v_actor, 'tiktok', 'dispute-hold-tiktok-' || v_actor::text, '@localdisputefixture', 'healthy', now()),
        (v_actor, 'instagram', 'dispute-hold-ig-' || v_actor::text, '@localdisputefixture', 'connected', now());
  end loop;
  insert into cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, amount_minor, entry_type, source_key)
    values (v_other, 'USD', 2000, 'adjustment', 'local-dispute-unrelated-owner'),
      (v_creator, 'EUR', 2000, 'adjustment', 'local-dispute-unrelated-currency');
  insert into cosign_private.creator_stripe_test_connect_accounts (creator_user_id, stripe_account_id,
    creation_idempotency_key, details_submitted, payouts_enabled, transfers_active, last_checked_at)
    values (v_creator, v_test_account, 'cosign_test_connect_' || v_creator::text, true, true, true, clock_timestamp());
  insert into cosign_private.creator_wallet_live_withdrawal_fee_schedules (currency_code, minimum_amount_minor,
    stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, quotes_enabled)
    values ('USD', 1500, 100, 30, 'local-dispute-usd-fees', now() - interval '1 minute', now() + interval '1 day', true),
      ('EUR', 1500, 100, 30, 'local-dispute-eur-fees', now() - interval '1 minute', now() + interval '1 day', true);
  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = true where singleton;
  insert into cosign_private.creator_wallet_payout_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at)
    values ('USD', 100, 30, 'local-dispute-test-fees', now())
    on conflict (currency_code) do update set stripe_fee_basis_points = excluded.stripe_fee_basis_points,
      stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor, schedule_reference = excluded.schedule_reference,
      verified_at = excluded.verified_at;
  insert into cosign_private.creator_wallet_live_payout_policy (singleton, enabled) values (true, true)
    on conflict (singleton) do update set enabled = excluded.enabled;
  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
    values ('USD', 290, 30, 'local-dispute-card-fees', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_live', true), ('stripe_test', true)
    on conflict (provider_code) do update set verified_events_enabled = excluded.verified_events_enabled;

  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_brand
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_won from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  select * into strict v_lost from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  select * into strict v_test from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_test_payment_intents (obligation_id, contract_version, amount_minor, currency_code,
    idempotency_key, payment_intent_id, payment_intent_status, bound_at)
    values (v_test.obligation_id, 2, v_principal, 'USD', 'cosign_staging_pi_' || v_test.obligation_id::text,
      v_test_pi, 'requires_payment_method', clock_timestamp());
  insert into cosign_private.stripe_test_payment_fee_quotes
    (quote_id, obligation_id, contract_version, creator_amount_minor, currency_code,
      cosign_fee_basis_points, cosign_fee_minor, stripe_fee_basis_points, stripe_fee_fixed_minor,
      stripe_processing_fee_minor, brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until)
    values (v_test_quote, v_test.obligation_id, 2, v_principal, 'USD', 50, 25, 0, 0, 0, 5025,
      'local-dispute-test-checkout', clock_timestamp(), clock_timestamp() + interval '1 day');

  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  for v_case in select * from (values (v_creator, v_live_account), (v_other, 'acct_LocalDisputeOther')) accounts(actor, account) loop
    select idempotency_key into strict v_connect_key from public.begin_creator_stripe_live_connect_setup(v_case.actor);
    if public.bind_creator_stripe_live_connect_account(v_case.actor, v_case.account, v_connect_key) is distinct from true
      or public.update_creator_stripe_live_connect_status(v_case.actor, v_case.account, true, true, true,
        0, false, false, clock_timestamp()) is distinct from true then
      raise exception 'Exact verified Live Connect fixture was unavailable';
    end if;
  end loop;
  select * into strict v_verification from public.reserve_brand_business_verification_live_attempt(
    v_workspace, v_brand, gen_random_uuid(), 'itmpl_LocalDispute');
  if public.bind_brand_business_verification_live_attempt(
    v_verification.attempt_id, v_brand, 'inq_LocalDispute', clock_timestamp()) is distinct from true then
    raise exception 'Exact Production verification fixture could not bind';
  end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalDisputeBrandVerified',
    v_verification.attempt_id, 'inq_LocalDispute', 'verified', clock_timestamp(), v_hash, 'itmpl_LocalDispute');
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  select quote_id into strict v_won_quote from public.quote_my_stripe_live_payment_intent(v_won.obligation_id);
  select quote_id into strict v_lost_quote from public.quote_my_stripe_live_payment_intent(v_lost.obligation_id);
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  v_capture_at := date_trunc('second', clock_timestamp());
  for v_case in select * from (values
    (v_won.obligation_id, v_won_quote, v_won_pi, v_won_charge, 'evt_LocalDisputeWonCapture', 'txn_LocalDisputeWon'),
    (v_lost.obligation_id, v_lost_quote, v_lost_pi, v_lost_charge, 'evt_LocalDisputeLostCapture', 'txn_LocalDisputeLost')
  ) cases(obligation, quote, intent, charge, event_id, balance_transaction) loop
    perform * from public.bind_stripe_live_payment_intent_fee_quote(v_case.obligation, v_case.quote, v_case.intent,
      v_gross, 'USD', 'requires_payment_method', true, v_case.obligation, 2, v_case.quote);
    perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_case.obligation, v_case.quote, v_case.intent,
      v_case.charge, 2, v_case.event_id, v_capture_at, v_gross, 'USD', v_hash);
    if v_case.quote = v_lost_quote then
      begin
        perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
          v_lost_dispute, 'evt_LocalDisputePreclear', v_capture_at, v_gross, 'USD', 'needs_response', 'created', v_hash);
        perform pg_temp.expect_dispute_denial(format(
          'select * from public.apply_verified_stripe_live_payment_clearance(%L,%L,%L,%s,180,5026,%L,%L,%L,%L)',
          v_case.quote, v_case.charge, v_case.balance_transaction, v_gross, 'USD', v_capture_at, clock_timestamp(), v_hash),
          '55000', 'stripe_live_payment_funding_evidence_required');
        set local role authenticated;
        perform set_config('request.jwt.claim.role', 'authenticated', true);
        perform set_config('request.jwt.claim.sub', v_creator::text, true);
        if public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')->>'quote_id' is null then
          raise exception 'An uncleared dispute held unrelated cleared funds';
        end if;
        set local role service_role;
        perform set_config('request.jwt.claim.role', '', true);
        perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
          v_lost_dispute, 'evt_LocalDisputeEarlyReinstatement', v_capture_at + interval '1 second',
          v_gross, 'USD', 'won', 'funds_reinstated', v_hash);
        select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_case.quote,
          v_case.charge, v_case.balance_transaction, v_gross, 180, 5026, 'USD', v_capture_at, clock_timestamp(), v_hash);
        if v_result.funding_status is distinct from 'cleared' then
          raise exception 'Standalone signed reinstatement did not release exact clearance';
        end if;
        raise exception 'Undo preclear and standalone reinstatement proof' using errcode = 'P5131';
      exception when sqlstate 'P5131' then null;
      end;
    end if;
    select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_case.quote,
      v_case.charge, v_case.balance_transaction, v_gross, 180, 5026, 'USD', v_capture_at, clock_timestamp(), v_hash);
    if v_result.funding_status is distinct from 'cleared' then
      raise exception 'Exact signed Live installment did not clear';
    end if;
  end loop;
  select * into strict v_result from public.apply_verified_stripe_test_payment_succeeded_event(
    v_test.obligation_id, 'evt_LocalDisputeTestCapture', clock_timestamp(), 5025, 'USD', v_hash, v_test_pi, v_test_quote);
  if v_result.funding_status is distinct from 'received' then
    raise exception 'The independent Test installment did not capture';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  v_pending_quote := (public.quote_my_creator_wallet_live_withdrawal(v_reserved, 'USD')->>'quote_id')::uuid;
  v_withdrawal := (public.request_my_creator_wallet_live_withdrawal(v_pending_quote, v_request)->>'withdrawal_id')::uuid;
  v_saved_quote := (public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')->>'quote_id')::uuid;
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  v_result_json := public.quote_my_creator_wallet_live_withdrawal(1500, 'USD');
  v_other_withdrawal := (public.request_my_creator_wallet_live_withdrawal(
    (v_result_json->>'quote_id')::uuid, v_other_request)->>'withdrawal_id')::uuid;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  begin
    -- Keep this reservation eligible for ordinary owner cancellation by
    -- settling the loss before any payout worker has claimed it.
    perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
      v_lost_dispute, 'evt_LocalDisputeBeforeCancellation', v_capture_at + interval '1 second',
      v_gross, 'USD', 'lost', 'closed', v_hash);
    set local role authenticated;
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    perform set_config('request.jwt.claim.sub', v_creator::text, true);
    v_result_json := public.cancel_my_creator_wallet_live_withdrawal(v_request);
    if v_result_json->>'status' is distinct from 'cancelled' then
      raise exception 'The owner could not close the unclaimed reservation after loss';
    end if;
    set local role service_role;
    perform set_config('request.jwt.claim.role', '', true);
    perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
      v_lost_dispute, 'evt_LocalDisputeAfterCancellation', v_capture_at + interval '2 seconds',
      v_gross, 'USD', 'lost', 'closed', v_hash);
    reset role;
    if cosign_private.creator_wallet_unreserved_withdrawal_balance(v_creator, 'USD') is distinct from v_reserved::numeric
      or (select disposition from cosign_private.stripe_live_disputes where dispute_id = v_lost_dispute)
        is distinct from 'loss_pending_withdrawal' then
      raise exception 'Closing a reservation changed the loss disposition or remaining unreserved balance';
    end if;
    set local role authenticated;
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    perform pg_temp.expect_dispute_denial($q$select public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')$q$,
      '55000', 'wallet_live_dispute_hold');
    raise exception 'Undo independent cancellation and loss' using errcode = 'P5132';
  exception when sqlstate 'P5132' then null;
  end;
  v_result_json := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_result_json->>'lease_id')::uuid;
  if v_result_json->>'withdrawal_id' is distinct from v_withdrawal::text
    or public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'setup') is distinct from true then
    raise exception 'An authorized Live withdrawal lease was unavailable before dispute';
  end if;
  reset role;
  select to_jsonb(request) into strict v_request_before from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = v_withdrawal;
  select count(*), sum(amount_minor) into v_entries_before, v_wallet_before
    from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD';
  if v_entries_before <> 2 or v_wallet_before is distinct from 10000::numeric then
    raise exception 'Expected only two real cleared credits before dispute';
  end if;
  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;

  v_open_at := v_capture_at + interval '1 second';
  v_won_at := v_capture_at + interval '3 seconds';
  v_reinstated_at := v_capture_at + interval '4 seconds';
  v_lost_at := v_capture_at + interval '8 seconds';
  set local role service_role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform pg_temp.expect_dispute_denial(format(
    'select * from public.apply_verified_stripe_live_dispute_state(%L,%L,%L,%L,%L,%s,%L,%L,%L,%L)',
    v_won_charge, v_won_pi, v_won_dispute, 'evt_LocalDisputeWrongRole', v_open_at,
    v_gross, 'USD', 'needs_response', 'created', v_hash), '42501');
  perform set_config('request.jwt.claim.role', '', true);
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state('ch_LocalDisputeTest', v_test_pi,
    'dp_LocalDisputeTest', 'evt_LocalDisputeTest', v_open_at, 5025, 'USD', 'needs_response', 'created', v_hash);
  if v_result.ignored is distinct from true or v_result.obligation_id is not null then
    raise exception 'Live disputes could identify a Stripe Test charge';
  end if;
  perform pg_temp.expect_dispute_denial(format(
    'select * from public.apply_verified_stripe_live_dispute_state(%L,%L,%L,%L,%L,%s,%L,%L,%L,%L)',
    v_won_charge, v_lost_pi, v_won_dispute, 'evt_LocalDisputeWrongIntent', v_open_at,
    v_gross, 'USD', 'needs_response', 'created', v_hash), '55000');
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeOpened', v_open_at, v_gross, 'USD', 'needs_response', 'created', v_hash);
  if v_result.obligation_id is distinct from v_won.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'Exact formal dispute did not identify its immutable cleared charge';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeOpened', v_open_at, v_gross, 'USD', 'needs_response', 'created', v_hash);
  if v_result.duplicate is distinct from true then raise exception 'Exact signed open retry was not idempotent'; end if;
  perform pg_temp.expect_dispute_denial(format(
    'select * from public.apply_verified_stripe_live_dispute_state(%L,%L,%L,%L,%L,%s,%L,%L,%L,%L)',
    v_won_charge, v_won_pi, v_won_dispute, 'evt_LocalDisputeOpened', v_open_at,
    v_gross, 'USD', 'needs_response', 'created', repeat('b', 64)), '23505');
  if public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'setup') is distinct from false
    or public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'transfer') is distinct from false then
    raise exception 'Active dispute let an existing worker lease authorize more Live movement';
  end if;
  reset role;
  if (select disposition from cosign_private.stripe_live_disputes where dispute_id = v_won_dispute) is distinct from 'open'
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD') <> v_entries_before
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD') <> v_wallet_before
    or exists (select from cosign_private.creator_payment_adjustment_allocations where deal_id in (v_won.deal_id, v_lost.deal_id))
    or (select to_jsonb(request) from cosign_private.creator_wallet_withdrawal_requests request
        where request.withdrawal_id = v_withdrawal) is distinct from v_request_before then
    raise exception 'Opening a dispute changed the ledger, reserved withdrawal, or adjustment amounts';
  end if;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  perform pg_temp.expect_dispute_denial($q$select public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')$q$,
    '55000', 'wallet_live_dispute_hold');
  perform pg_temp.expect_dispute_denial(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_saved_quote, v_unconsumed_request), '55000', 'wallet_live_dispute_hold');
  if (public.request_my_creator_wallet_live_withdrawal(v_pending_quote, v_request)->>'withdrawal_id') is distinct from v_withdrawal::text
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_request, null)->'payment_dispute_hold' is distinct from 'true'::jsonb
    or not exists (select from jsonb_array_elements(public.get_my_creator_wallet_live_withdrawals()) as withdrawal(value)
      where value->>'withdrawal_id' = v_withdrawal::text and value->'payment_dispute_hold' = 'true'::jsonb)
    or public.quote_my_creator_wallet_live_withdrawal(1500, 'EUR')->>'quote_id' is null then
    raise exception 'USD dispute lost the owner hold status, altered reservation replay, or blocked an unrelated currency';
  end if;
  begin
    v_result_json := public.quote_my_creator_wallet_withdrawal(1500, 'USD');
    v_result_json := public.request_my_creator_wallet_withdrawal((v_result_json->>'quote_id')::uuid, v_test_request);
    if v_result_json->>'withdrawal_id' is null or v_result_json ? 'payment_dispute_hold' then
      raise exception 'Live dispute affected the same owner in Stripe Test';
    end if;
    raise exception 'Undo independent Test reserve' using errcode = 'P5130';
  exception when sqlstate 'P5130' then null;
  end;
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  if public.get_my_creator_wallet_live_withdrawal_receipt(v_other_request, null)->'payment_dispute_hold'
      is distinct from 'false'::jsonb
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_request, null) is not null then
    raise exception 'Dispute status affected or leaked to a different Creator';
  end if;
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  reset role;
  update cosign_private.creator_wallet_live_payout_execution
    set lease_expires_at = clock_timestamp() - interval '1 second', next_check_at = clock_timestamp() - interval '1 second'
    where withdrawal_id = v_withdrawal;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  v_result_json := public.claim_creator_wallet_live_payout_work();
  if v_result_json->>'withdrawal_id' is distinct from v_other_withdrawal::text
    or public.claim_creator_wallet_live_payout_work() is not null then
    raise exception 'Live claim did not skip the held expired lease and preserve unrelated owner work';
  end if;
  perform * from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeWon', v_won_at, v_gross, 'USD', 'won', 'closed', v_hash);
  if public.claim_creator_wallet_live_payout_work() is not null then
    raise exception 'A won decision released Live payouts without verified funds reinstatement';
  end if;
  reset role;
  if (select disposition from cosign_private.stripe_live_disputes where dispute_id = v_won_dispute)
    is distinct from 'awaiting_funds' then raise exception 'Won decision did not wait for actual funds reinstatement'; end if;
  set local role service_role;
  perform * from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeReinstated', v_reinstated_at, v_gross, 'USD', 'won', 'funds_reinstated', v_hash);
  perform * from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeDelayedOpen', v_open_at + interval '1 second', v_gross, 'USD', 'under_review', 'updated', v_hash);
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state(v_won_charge, v_won_pi,
    v_won_dispute, 'evt_LocalDisputeOpened', v_open_at, v_gross, 'USD', 'needs_response', 'created', v_hash);
  v_result_json := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_result_json->>'lease_id')::uuid;
  if v_result.duplicate is distinct from true or v_result_json->>'withdrawal_id' is distinct from v_withdrawal::text
    or public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'transfer') is distinct from true
    or public.record_creator_wallet_live_transfer(v_withdrawal, v_lease, v_live_account, 'tr_LocalDisputeWorker',
      (v_result_json->>'payout_amount_minor')::bigint, 'USD') is distinct from true then
    raise exception 'Reinstated funds did not resume eligible work after a stale open delivery';
  end if;
  reset role;
  if (select disposition from cosign_private.stripe_live_disputes where dispute_id = v_won_dispute)
    is distinct from 'released' then raise exception 'Stale open event reactivated a terminal won dispute'; end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_temp.expect_dispute_denial(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_saved_quote, v_unconsumed_request), '40001', 'withdrawal_quote_stale');
  if public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')->>'quote_id' is null
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_request, null)->'payment_dispute_hold'
      is distinct from 'false'::jsonb then
    raise exception 'Same-currency Live quote or public hold status failed to recover after verified reinstatement';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
    v_lost_dispute, 'evt_LocalDisputeSecondOpened', v_lost_at - interval '2 seconds', v_gross, 'USD', 'needs_response', 'created', v_hash);
  perform * from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
    v_lost_dispute, 'evt_LocalDisputeFundsWithdrawn', v_lost_at - interval '1 second', v_gross, 'USD', 'under_review', 'funds_withdrawn', v_hash);
  if public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'payout') is distinct from false then
    raise exception 'A signed active dispute allowed a fresh Stripe payout after transfer';
  end if;
  reset role;
  if (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator and currency_code = 'USD') <> v_entries_before
    or exists (select from cosign_private.creator_payment_adjustment_allocations where deal_id = v_lost.deal_id) then
    raise exception 'Funds withdrawn before a final loss touched the Wallet prematurely';
  end if;
  select to_jsonb(request) into strict v_request_before from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = v_withdrawal;
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
    v_lost_dispute, 'evt_LocalDisputeLost', v_lost_at, v_gross, 'USD', 'lost', 'closed', v_hash);
  if v_result.obligation_id is distinct from v_lost.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.ignored is distinct from false or v_result.duplicate is distinct from false then
    raise exception 'Final signed loss did not apply the existing Live reversal';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_dispute_state(v_lost_charge, v_lost_pi,
    v_lost_dispute, 'evt_LocalDisputeLost', v_lost_at, v_gross, 'USD', 'lost', 'closed', v_hash);
  if v_result.duplicate is distinct from true
    or public.authorize_creator_wallet_live_payout_step(v_withdrawal, v_lease, 'payout') is distinct from false then
    raise exception 'Live payout resumed or repeated a chargeback while loss reconciliation is pending';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_temp.expect_dispute_denial($q$select public.quote_my_creator_wallet_live_withdrawal(1500, 'USD')$q$,
    '55000', 'wallet_live_dispute_hold');
  reset role;
  select allocation.* into strict v_allocation from cosign_private.creator_payment_adjustment_allocations allocation
    join cosign_private.deal_payment_adjustment_events event on event.event_id = allocation.adjustment_event_id
    where allocation.deal_id = v_lost.deal_id and event.event_type = 'chargeback';
  if v_allocation.amount_minor is distinct from v_principal
    or v_allocation.wallet_recovered_minor is distinct from 3500::bigint
    or v_allocation.cosign_absorbed_minor is distinct from 1500::bigint
    or (select disposition from cosign_private.stripe_live_disputes where dispute_id = v_lost_dispute)
      is distinct from 'loss_pending_withdrawal'
    or (select to_jsonb(request) from cosign_private.creator_wallet_withdrawal_requests request
        where request.withdrawal_id = v_withdrawal) is distinct from v_request_before
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator
      and currency_code = 'USD') is distinct from v_reserved::numeric
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_creator
      and currency_code = 'USD') <> v_entries_before + 1
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id = v_test.deal_id)
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before then
    raise exception 'Exact lost dispute did not isolate pending reserve, Stripe Test, shortfall, and delivery';
  end if;
end;
$$;

rollback;
select 'stripe_live_dispute_payout_holds PASS' as result;

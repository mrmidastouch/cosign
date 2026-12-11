-- Disposable Stripe evidence. Signed installment, checkout, wallet, and
-- participant reads use their normal local database functions.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_live_clearance_denied(
  p_quote uuid, p_charge text, p_transaction text, p_gross bigint, p_fee bigint,
  p_net bigint, p_currency text, p_available timestamptz, p_checked timestamptz,
  p_digest text, p_state text, p_error text default null
) returns void language plpgsql as $$
begin
  perform * from public.apply_verified_stripe_live_payment_clearance(
    p_quote, p_charge, p_transaction, p_gross, p_fee, p_net, p_currency, p_available, p_checked, p_digest);
  raise exception 'Live clearance passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

do $$
declare
  v_claim_rpc constant text := 'public.claim_stripe_live_payment_clearance(integer)';
  v_apply_rpc constant text := 'public.apply_verified_stripe_live_payment_clearance(uuid,text,text,bigint,bigint,bigint,text,timestamptz,timestamptz,text)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_pi constant text := 'pi_localClearance01';
  v_charge constant text := 'ch_localClearance01';
  v_other_pi constant text := 'pi_localClearance02';
  v_other_charge constant text := 'ch_localClearance02';
  v_test_pi constant text := 'pi_localClearanceTest';
  v_transaction constant text := 'txn_localClearance01';
  v_digest constant text := repeat('d', 64);
  v_gross constant bigint := 5206;
  v_fee constant bigint := 180;
  v_net constant bigint := 5026;
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_owner uuid;
  v_workspace uuid;
  v_deal record;
  v_other record;
  v_test record;
  v_quote uuid;
  v_other_quote uuid;
  v_test_quote uuid := gen_random_uuid();
  v_capture_at timestamptz;
  v_checked timestamptz;
  v_claimed_until timestamptz;
  v_initial_version integer;
  v_balance_before bigint;
  v_balance_after bigint;
  v_outbox_before bigint;
  v_receipt record;
  v_ledger record;
  v_result record;
  v_denied record;
  v_table text;
  v_rpc text;
  v_actor uuid;
  v_cycle jsonb;
  v_wallet jsonb;
begin
  foreach v_rpc in array array[v_claim_rpc, v_apply_rpc] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Clearance function % is not service-role only', v_rpc;
    end if;
  end loop;
  foreach v_table in array array['stripe_live_payment_clearance_queue', 'stripe_live_payment_clearance_receipts'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Clearance table % is not private', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.deal_payment_provider_adapters where provider_code = 'stripe_live')
    or exists (select from cosign_private.stripe_live_payment_clearance_queue)
    or exists (select from cosign_private.stripe_live_payment_clearance_receipts) then
    raise exception 'Clearance seeded live configuration or evidence';
  end if;

  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_owner
  from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
    and member.role = 'owner' and member.revoked_at is null
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_deal from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_other from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_test from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-clearance-fee-only', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona_production', 'local-clearance-verification-only', 'verified', now(), now())
  on conflict (workspace_id) do update set provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference, status = excluded.status,
    provider_occurred_at = excluded.provider_occurred_at, verified_at = excluded.verified_at;
  insert into cosign_private.stripe_test_payment_intents
    (obligation_id, contract_version, amount_minor, currency_code, idempotency_key,
      payment_intent_id, payment_intent_status, bound_at)
    values (v_test.obligation_id, 2, 5000, 'USD', 'cosign_staging_pi_' || v_test.obligation_id::text,
      v_test_pi, 'requires_payment_method', clock_timestamp());
  insert into cosign_private.stripe_test_payment_fee_quotes
    (quote_id, obligation_id, contract_version, creator_amount_minor, currency_code,
      cosign_fee_basis_points, cosign_fee_minor, stripe_fee_basis_points, stripe_fee_fixed_minor,
      stripe_processing_fee_minor, brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until)
    values (v_test_quote, v_test.obligation_id, 2, 5000, 'USD', 50, 25, 0, 0, 0, 5025,
      'local-clearance-test-verification-only', clock_timestamp(), clock_timestamp() + interval '1 day');

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select quote_id into strict v_quote from public.quote_my_stripe_live_payment_intent(v_deal.obligation_id);
  select quote_id into strict v_other_quote from public.quote_my_stripe_live_payment_intent(v_other.obligation_id);
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  select coalesce((select (balance->>'balance_minor')::bigint
    from jsonb_array_elements(public.get_my_creator_wallet_snapshot()->'balances') balance
    where balance->>'currency_code' = 'USD'), 0) into v_balance_before;
  reset role;
  v_checked := clock_timestamp();
  set local role service_role;
  perform pg_temp.expect_live_clearance_denied(v_quote, v_charge, v_transaction, v_gross,
    v_fee, v_net, 'USD', v_checked, v_checked, v_digest, '42501');
  begin
    perform * from public.claim_stripe_live_payment_clearance(1);
    raise exception 'Claim accepted an ordinary JWT in the service DB role';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_deal.obligation_id, v_quote, v_pi,
    v_gross, 'USD', 'requires_payment_method', true, v_deal.obligation_id, 2, v_quote);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_other.obligation_id, v_other_quote, v_other_pi,
    v_gross, 'USD', 'requires_payment_method', true, v_other.obligation_id, 2, v_other_quote);
  reset role;
  v_capture_at := date_trunc('second', clock_timestamp());
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_live', true), ('local_clearance_processor', true);
  set local role service_role;
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_deal.obligation_id, v_quote, v_pi,
    v_charge, 2, 'evt_localClearance01', v_capture_at, v_gross, 'USD', repeat('a', 64));
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_other.obligation_id, v_other_quote, v_other_pi,
    v_other_charge, 2, 'evt_localClearance02', v_capture_at, v_gross, 'USD', repeat('b', 64));
  select * into strict v_result from public.apply_verified_stripe_test_payment_succeeded_event(
    v_test.obligation_id, 'evt_localClearanceTest', clock_timestamp(), 5025, 'USD', repeat('e', 64), v_test_pi, v_test_quote);
  if v_result.funding_status <> 'received' or v_result.duplicate then
    raise exception 'The independent Stripe Test case did not record its Test receipt';
  end if;
  reset role;
  select version into strict v_initial_version from public.deal_payment_obligations where id = v_deal.obligation_id;
  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;
  if (select count(*) from cosign_private.stripe_live_payment_clearance_queue) <> 2
    or not exists (select from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_quote)
    or not exists (select from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_other_quote) then
    raise exception 'Exactly the eligible Live captures must enter the queue';
  end if;

  v_checked := clock_timestamp();
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = false where provider_code = 'stripe_live';
  set local role service_role;
  if exists (select from public.claim_stripe_live_payment_clearance(1)) then
    raise exception 'Disabled Stripe Live adapter exposed work';
  end if;
  perform pg_temp.expect_live_clearance_denied(v_quote, v_charge, v_transaction,
    v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked, v_digest, '55000', 'stripe_live_payment_clearance_not_configured');
  reset role;
  if exists (select from cosign_private.stripe_live_payment_clearance_queue where next_check_at > clock_timestamp()) then
    raise exception 'Disabled Stripe Live adapter advanced due work';
  end if;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = true where provider_code = 'stripe_live';

  -- Make the claim order deterministic and exercise reservation and expiry.
  update cosign_private.stripe_live_payment_clearance_queue set next_check_at = now() - interval '2 minute'
    where quote_id = v_quote;
  update cosign_private.stripe_live_payment_clearance_queue set next_check_at = now() - interval '1 minute'
    where quote_id = v_other_quote;
  set local role service_role;
  begin
    perform * from public.claim_stripe_live_payment_clearance(6);
    raise exception 'An oversize Live clearance claim was accepted';
  exception when invalid_parameter_value then null;
  end;
  select * into strict v_result from public.claim_stripe_live_payment_clearance(1);
  if v_result.obligation_id is distinct from v_deal.obligation_id
    or v_result.quote_id is distinct from v_quote
    or v_result.payment_intent_id is distinct from v_pi
    or v_result.charge_id is distinct from v_charge
    or v_result.brand_total_minor is distinct from v_gross
    or v_result.creator_amount_minor is distinct from 5000::bigint
    or v_result.currency_code is distinct from 'USD' then
    raise exception 'Claim did not return the exact queued Live payment';
  end if;
  select * into strict v_result from public.claim_stripe_live_payment_clearance(5);
  if v_result.quote_id is distinct from v_other_quote
    or exists (select from public.claim_stripe_live_payment_clearance(5)) then
    raise exception 'A second claim did not skip the reserved Live payment';
  end if;
  reset role;
  select next_check_at into strict v_claimed_until
    from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_quote;
  if v_claimed_until not between v_checked + interval '14 minutes' and clock_timestamp() + interval '16 minutes' then
    raise exception 'Claim did not reserve work for the expected 15 minutes';
  end if;
  update cosign_private.stripe_live_payment_clearance_queue set next_check_at = now() - interval '1 second'
    where quote_id = v_quote;
  set local role service_role;
  if (select quote_id from public.claim_stripe_live_payment_clearance(1)) is distinct from v_quote then
    raise exception 'An expired Live check was not available for retry';
  end if;

  -- Invalid provider facts must have no payment, notice, wallet, or queue effect.
  v_checked := clock_timestamp();
  for v_denied in select * from (values
      (v_quote, v_other_charge, v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked, '55000'),
      (v_quote, v_charge, v_gross + 1, v_fee, v_net + 1, 'USD', v_capture_at, v_checked, '55000'),
      (v_quote, v_charge, v_gross, v_fee + 1, v_net, 'USD', v_capture_at, v_checked, '22023'),
      (v_quote, v_charge, v_gross, 207::bigint, 4999::bigint, 'USD', v_capture_at, v_checked, '55000'),
      (v_quote, v_charge, v_gross, v_fee, v_net, 'EUR', v_capture_at, v_checked, '55000'),
      (v_quote, v_charge, v_gross, v_fee, v_net, 'USD', v_checked + interval '1 second', v_checked, '22023'),
      (v_quote, v_charge, v_gross, v_fee, v_net, 'USD', v_checked - interval '7 minutes', v_checked - interval '6 minutes', '55000'),
      (v_quote, v_charge, v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked + interval '6 minutes', '55000'),
      (v_test_quote, v_charge, 5025::bigint, 25::bigint, 5000::bigint, 'USD', v_capture_at, v_checked, '55000')
    ) denied(quote_id, charge_id, gross, fee, net, currency, available_at, checked_at, code)
  loop
    perform pg_temp.expect_live_clearance_denied(v_denied.quote_id, v_denied.charge_id, v_transaction,
      v_denied.gross, v_denied.fee, v_denied.net, v_denied.currency, v_denied.available_at, v_denied.checked_at,
      v_digest, v_denied.code);
  end loop;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_deal.obligation_id, 'local_clearance_processor',
      'evt_localClearanceGeneric', 'funds_cleared', v_checked, 5000, 'USD', v_digest, null);
    raise exception 'Generic provider cleared a Live obligation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_funding_evidence_required' then raise; end if;
  end;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_test.obligation_id, 'local_clearance_processor',
      'evt_localClearanceGenericTest', 'funds_cleared', v_checked, 5000, 'USD', v_digest, null);
    raise exception 'Generic provider cleared a Stripe Test obligation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_cannot_clear' then raise; end if;
  end;
  reset role;
  if not exists (select from public.deal_payment_obligations where id = v_deal.obligation_id
      and version = v_initial_version and funding_status = 'received' and processor_funds_cleared_at is null)
    or exists (select from cosign_private.stripe_live_payment_clearance_receipts)
    or (select count(*) from cosign_private.stripe_live_payment_clearance_queue) <> 2
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id in (v_deal.deal_id, v_other.deal_id, v_test.deal_id)) then
    raise exception 'Rejected clearance created a receipt, removed a check, or credited the Creator';
  end if;

  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_quote, v_charge,
    v_transaction, v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked, v_digest);
  if v_result.obligation_id is distinct from v_deal.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.payment_version is distinct from v_initial_version + 1 or v_result.duplicate is distinct from false then
    raise exception 'Verified clearance did not clear and advance the exact obligation once';
  end if;
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_quote, v_charge,
    v_transaction, v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked, v_digest);
  if v_result.obligation_id is distinct from v_deal.obligation_id or v_result.funding_status is distinct from 'cleared'
    or v_result.payment_version is distinct from v_initial_version + 1 or v_result.duplicate is distinct from true then
    raise exception 'Exact Live clearance retry changed the payment receipt';
  end if;
  perform pg_temp.expect_live_clearance_denied(v_quote, v_charge, v_transaction, v_gross, v_fee + 1,
    v_net - 1, 'USD', v_capture_at, v_checked, v_digest, '23505');
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_quote, v_charge,
    v_transaction, v_gross, v_fee, v_net, 'USD', v_capture_at, v_checked + interval '1 day', repeat('c', 64));
  if v_result.payment_version is distinct from v_initial_version + 1 or v_result.duplicate is distinct from true then
    raise exception 'An exact re-observation changed the Live clearance result';
  end if;
  perform pg_temp.expect_live_clearance_denied(v_quote, v_charge, v_transaction, v_gross, v_fee,
    v_net, 'USD', v_capture_at - interval '1 second', v_checked, v_digest, '23505');
  perform pg_temp.expect_live_clearance_denied(v_other_quote, v_other_charge, v_transaction, v_gross, v_fee,
    v_net, 'USD', v_capture_at, v_checked, v_digest, '23505');
  select * into strict v_result from public.apply_verified_stripe_live_payment_succeeded_event(v_deal.obligation_id,
    v_quote, v_pi, v_charge, 2, 'evt_localClearanceAlias', v_capture_at, v_gross, 'USD', repeat('f', 64));
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate is distinct from true then
    raise exception 'A late capture retry did not preserve Live clearance';
  end if;
  reset role;

  select * into strict v_receipt from cosign_private.stripe_live_payment_clearance_receipts where quote_id = v_quote;
  if v_receipt.balance_transaction_id is distinct from v_transaction
    or v_receipt.checked_at is distinct from v_checked
    or not exists (select from cosign_private.deal_payment_events where event_id = v_receipt.payment_event_id
      and payload_sha256 = v_digest and occurred_at = v_checked and amount_minor = 5000 and provider_object_id = v_pi)
    or exists (select from cosign_private.stripe_live_payment_clearance_queue where quote_id = v_quote)
    or (select count(*) from cosign_private.stripe_live_payment_clearance_queue) <> 1
    or (select count(*) from cosign_private.stripe_live_payment_clearance_receipts) <> 1 then
    raise exception 'Clearance did not persist one immutable receipt and remove only its queue row';
  end if;
  begin
    delete from cosign_private.stripe_live_payment_clearance_receipts where quote_id = v_quote;
    raise exception 'An immutable Live clearance receipt was deleted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;
  select * into strict v_ledger from cosign_private.creator_wallet_ledger_entries where deal_id = v_deal.deal_id;
  if v_ledger.owner_user_id is distinct from v_creator or v_ledger.amount_minor is distinct from 5000::bigint
    or v_ledger.currency_code is distinct from 'USD' or v_ledger.entry_type is distinct from 'creator_payment'
    or v_ledger.source_key is distinct from 'creator_payment_cleared:' || v_deal.obligation_id::text
    or (select count(*) from public.in_app_notifications where recipient_user_id = v_creator
      and source_kind = 'wallet_payment_available' and source_message_id = v_ledger.id
      and email_state = 'not_configured' and push_state = 'not_configured') <> 1
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before
    or (select count(*) from public.audit_events where subject_id = v_deal.obligation_id
      and action = 'deal_payment_provider_event_applied' and details->>'event_type' = 'funds_cleared') <> 1
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id in (v_other.deal_id, v_test.deal_id)) then
    raise exception 'Clearance did not credit exactly the Creator principal with one in-app-only payment notice';
  end if;
  if (select stage::text from public.deals where id = v_deal.deal_id) is distinct from 'in_progress'
    or (select state::text from public.contract_versions where deal_id = v_deal.deal_id and version = 2) is distinct from 'signed'
    or exists (select from public.deal_payment_obligations where deal_id = v_deal.deal_id and installment_sequence = 2) then
    raise exception 'Clearing the first installment completed or advanced unfinished work';
  end if;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.get_my_stripe_live_checkout_status(v_deal.deal_id, v_deal.obligation_id, v_quote, v_pi) is distinct from 'cleared'
    or public.get_my_stripe_live_checkout_status(v_other.deal_id, v_other.obligation_id, v_other_quote, v_other_pi) is distinct from 'processing'
    or public.get_my_stripe_live_checkout_status(v_deal.deal_id, v_deal.obligation_id, v_other_quote, v_pi) is distinct from 'unverified' then
    raise exception 'Brand checkout did not project exact clearance or isolate pending and substituted payments';
  end if;
  foreach v_actor in array array[v_owner, v_creator] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_deal.deal_id) cycle
      where cycle->>'obligation_id' = v_deal.obligation_id::text;
    if v_cycle->>'funding_status' is distinct from 'cleared' or v_cycle->>'cycle_state' is distinct from 'paid'
      or v_cycle->>'test_receipt_verified' is distinct from 'false'
      or not exists (select from public.list_deal_payment_cycle_records(v_deal.deal_id) cycle
        where cycle->>'installment_sequence' = '2' and cycle->>'cycle_state' = 'work_in_progress'
          and cycle->>'obligation_id' is null)
      or (select count(*) from public.list_deal_payment_event_records(v_deal.deal_id) event
        where event.event_type = 'funds_cleared') <> 1
      or not exists (select from public.list_deal_payment_cycle_records(v_test.deal_id) cycle
        where cycle->>'obligation_id' = v_test.obligation_id::text and cycle->>'funding_status' = 'received'
          and cycle->>'test_receipt_verified' = 'true') then
      raise exception 'Participant status lost exact Live clearance, unfinished work, or processing Test isolation';
    end if;
  end loop;
  v_wallet := public.get_my_creator_wallet_snapshot();
  select (balance->>'balance_minor')::bigint into strict v_balance_after
    from jsonb_array_elements(v_wallet->'balances') balance where balance->>'currency_code' = 'USD';
  if v_balance_after is distinct from v_balance_before + 5000
    or (select count(*) from jsonb_array_elements(v_wallet->'entries') entry
      where entry->>'entry_id' = v_ledger.id::text and entry->>'amount_minor' = '5000' and entry->>'entry_type' = 'creator_payment') <> 1 then
    raise exception 'The normal Creator Wallet screen omitted or duplicated the verified principal';
  end if;
  reset role;
end;
$$;

rollback;
select 'stripe_live_payment_clearance PASS' as result;

-- Rollback-only Test and Live provider facts for exact signed payment cycles.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.bind_test_installment_fixture(
  p_obligation uuid, p_amount bigint, p_payment_intent text
) returns uuid
language plpgsql as $$
declare
  v_quote uuid := gen_random_uuid();
begin
  insert into cosign_private.stripe_test_payment_intents
    (obligation_id, contract_version, amount_minor, currency_code, idempotency_key, payment_intent_id,
      payment_intent_status, bound_at)
    values (p_obligation, 2, p_amount, 'USD', 'cosign_staging_pi_' || p_obligation::text,
      p_payment_intent, 'requires_payment_method', clock_timestamp());
  insert into cosign_private.stripe_test_payment_fee_quotes
    (quote_id, obligation_id, contract_version, creator_amount_minor, currency_code, cosign_fee_basis_points,
      cosign_fee_minor, stripe_fee_basis_points, stripe_fee_fixed_minor, stripe_processing_fee_minor,
      brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until)
    values (v_quote, p_obligation, 2, p_amount, 'USD', 50, 25, 0, 0, 0, p_amount + 25,
      'local-test-installment-adjustment', now(), now() + interval '1 day');
  return v_quote;
end;
$$;

create function pg_temp.expect_test_checkout_denied(
  p_deal uuid, p_obligation uuid, p_quote uuid, p_payment_intent text
) returns void language plpgsql as $$
begin
  perform public.get_my_stripe_test_checkout_status(p_deal, p_obligation, p_quote, p_payment_intent);
  raise exception 'Unauthorized actor recovered an exact Test checkout';
exception when insufficient_privilege then
  if sqlerrm <> 'stripe_test_payment_checkout_unavailable' then raise; end if;
end;
$$;

create function pg_temp.expect_wallet_payment_denied(p_deal uuid)
returns void language plpgsql as $$
begin
  perform public.get_deal_payment_preflight_record(p_deal);
  raise exception 'Unauthorized actor read the current Wallet payment';
exception when insufficient_privilege then
  if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
end;
$$;

do $$
declare
  v_creator uuid := gen_random_uuid();
  v_spender uuid := gen_random_uuid();
  v_outsider uuid := gen_random_uuid();
  v_profile uuid;
  v_brand uuid;
  v_workspace uuid;
  v_signed record;
  v_legacy record;
  v_live record;
  v_verification record;
  v_result record;
  v_actor uuid;
  v_final_item uuid;
  v_final_obligation uuid;
  v_first_quote uuid;
  v_final_quote uuid;
  v_legacy_quote uuid;
  v_live_quote uuid;
  v_first_pi constant text := 'pi_TestInstallmentOne';
  v_final_pi constant text := 'pi_TestInstallmentTwo';
  v_legacy_pi constant text := 'pi_TestInstallmentLegacy';
  v_live_pi constant text := 'pi_LiveInstallmentControl';
  v_live_charge constant text := 'ch_LiveInstallmentControl';
  v_hash constant text := repeat('a', 64);
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_received_at timestamptz;
  v_partial_at timestamptz;
  v_full_at timestamptz;
  v_final_received_at timestamptz;
  v_final_partial_at timestamptz;
  v_first_cycle jsonb;
  v_final_cycle jsonb;
  v_upcoming jsonb;
  v_final_unpaid jsonb;
  v_wallet_record jsonb;
  v_control_deal uuid;
  v_outbox_before bigint;
begin
  if not has_function_privilege('authenticated', 'public.list_deal_payment_cycle_records(uuid)', 'execute')
    or not has_function_privilege('authenticated', 'public.get_deal_payment_preflight_record(uuid)', 'execute')
    or has_function_privilege('anon', 'public.get_deal_payment_preflight_record(uuid)', 'execute')
    or has_function_privilege('service_role', 'public.get_deal_payment_preflight_record(uuid)', 'execute')
    or not has_function_privilege('authenticated', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
    or has_function_privilege('anon', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
    or has_function_privilege('service_role', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
    or has_function_privilege('authenticated', 'cosign_private.stripe_test_installment_adjustment(text,bigint)', 'execute') then
    raise exception 'Test adjustment checkout or cycle access is incorrect';
  end if;
  insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
    (v_creator, 'stripe-test-installment-owner@example.test', now(), now(), now()),
    (v_spender, 'stripe-test-installment-spender@example.test', now(), now(), now()),
    (v_outsider, 'stripe-test-installment-outsider@example.test', now(), now(), now());
  insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
    values ('creator', 'test_installment_owner', 'Disposable Test Installment Creator', v_creator, now())
    returning id into strict v_profile;
  insert into public.creator_accounts (user_id, profile_id, onboarding_state) values (v_creator, v_profile, 'complete');
  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_brand
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config
    set enabled = true, active_policy_version = 'installment-test-policy-v1' where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_signed from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  select * into strict v_legacy from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  select * into strict v_live from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_creator, v_today, 'canonical');
  select item.id into strict v_final_item from public.deal_deliverables item
    where item.deal_id = v_signed.deal_id and item.state = 'not_started';
  insert into public.brand_memberships (workspace_id, user_id, role) values (v_workspace, v_spender, 'member');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_view_campaigns, can_view_budget,
    can_manage_spend, access_version, updated_by_user_id) values (v_workspace, v_spender, true, true, true, 1, v_brand);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
    values (v_workspace, v_spender, v_signed.campaign_id, v_brand);
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_test', true), ('stripe_live', true)
    on conflict (provider_code) do update set verified_events_enabled = excluded.verified_events_enabled;
  insert into cosign_private.stripe_live_signing_policies (policy_version) values ('installment-test-policy-v1');
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
    values ('USD', 290, 30, 'local-test-installment-live-control', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select * into strict v_verification from public.reserve_brand_business_verification_live_attempt(
    v_workspace, v_brand, gen_random_uuid(), 'itmpl_TestInstallmentControl');
  if public.bind_brand_business_verification_live_attempt(v_verification.attempt_id, v_brand,
    'inq_TestInstallmentControl', clock_timestamp()) is distinct from true then
    raise exception 'Live control could not bind an exact local verification';
  end if;
  perform public.record_persona_production_brand_business_verification_event('evt_TestInstallmentVerified',
    v_verification.attempt_id, 'inq_TestInstallmentControl', 'verified', clock_timestamp(), v_hash, 'itmpl_TestInstallmentControl');
  reset role;
  v_first_quote := pg_temp.bind_test_installment_fixture(v_signed.obligation_id, 5000, v_first_pi);
  v_legacy_quote := pg_temp.bind_test_installment_fixture(v_legacy.obligation_id, 5000, v_legacy_pi);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  select quote_id into strict v_live_quote from public.quote_my_stripe_live_payment_intent(v_live.obligation_id);
  select cycle into strict v_upcoming from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
    where cycle->>'installment_sequence' = '2';
  if v_upcoming->>'amount_minor' is distinct from '5001' or v_upcoming->>'obligation_id' is not null
    or v_upcoming->>'cycle_state' is distinct from 'work_in_progress'
    or coalesce(v_upcoming->'test_adjustment', 'null'::jsonb) <> 'null'::jsonb then
    raise exception 'Upcoming second cycle did not start clear of Test outcomes';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  v_received_at := clock_timestamp();
  perform * from public.apply_verified_stripe_test_payment_succeeded_event(v_signed.obligation_id,
    'evt_TestInstallmentOne', v_received_at, 5025, 'USD', v_hash, v_first_pi, v_first_quote);
  perform * from public.apply_verified_deal_payment_provider_event(v_legacy.obligation_id, 'stripe_test',
    'evt_TestInstallmentLegacy', 'funds_received', v_received_at, 5000, 'USD', v_hash, v_legacy_pi);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_live.obligation_id, v_live_quote, v_live_pi,
    5206, 'USD', 'requires_payment_method', true, v_live.obligation_id, 2, v_live_quote);
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_live.obligation_id, v_live_quote, v_live_pi,
    v_live_charge, 2, 'evt_LiveInstallmentControl', v_received_at, 5206, 'USD', v_hash);
  v_partial_at := v_received_at + interval '1 second';
  perform * from public.apply_verified_stripe_live_payment_reversal(v_live_charge, v_live_pi, 're_LiveInstallmentControl',
    'refund', 'evt_LiveInstallmentRefund', v_partial_at, 800, 'USD', repeat('b', 64));
  perform * from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_TestInstallmentPartial', 'refund', v_partial_at, 1000, 'USD', repeat('c', 64), v_first_pi, 're_TestInstallmentPartial');
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  foreach v_actor in array array[v_creator, v_brand, v_spender] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    select cycle into strict v_first_cycle from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
      where cycle->>'installment_sequence' = '1';
    select cycle into strict v_final_cycle from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
      where cycle->>'installment_sequence' = '2';
    select record into strict v_wallet_record from public.get_deal_payment_preflight_record(v_signed.deal_id) record;
    if v_first_cycle->>'obligation_id' is distinct from v_signed.obligation_id::text
      or v_first_cycle->>'funding_status' is distinct from 'received'
      or v_first_cycle->'test_receipt_verified' is distinct from 'true'::jsonb
      or v_first_cycle->'test_adjustment' is distinct from jsonb_build_object(
        'state', 'adjusted', 'amount_minor', 1000, 'occurred_at', v_partial_at)
      or v_first_cycle::text like '%' || v_first_pi || '%'
      or v_first_cycle::text like '%' || v_first_quote::text || '%'
      or v_final_cycle is distinct from v_upcoming then
      raise exception 'Exact partial Test receipt changed another installment or exposed provider references';
    end if;
    if v_wallet_record - 'test_receipt_verified' - 'test_adjustment' is distinct from (
        select to_jsonb(preflight) from public.get_deal_payment_preflight(v_signed.deal_id) preflight
      ) or v_wallet_record->>'obligation_id' is distinct from v_first_cycle->>'obligation_id'
      or v_wallet_record->'test_receipt_verified' is distinct from 'true'::jsonb
      or v_wallet_record->'test_adjustment' is distinct from v_first_cycle->'test_adjustment' then
      raise exception 'Wallet changed the authorized preflight shape or missed the exact Test adjustment';
    end if;
  end loop;
  if public.get_my_stripe_test_checkout_status(v_signed.deal_id, v_signed.obligation_id, v_first_quote, v_first_pi)
    is distinct from 'verified' then raise exception 'Partial adjustment changed exact saved checkout recovery'; end if;
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  select cycle into strict v_first_cycle from public.list_deal_payment_cycle_records(v_live.deal_id) cycle
    where cycle->>'installment_sequence' = '1';
  select cycle into strict v_final_cycle from public.list_deal_payment_cycle_records(v_legacy.deal_id) cycle
    where cycle->>'installment_sequence' = '1';
  if v_first_cycle->>'live_reversal_state' is distinct from 'held_for_reconciliation'
    or v_first_cycle->'test_receipt_verified' is distinct from 'false'::jsonb
    or coalesce(v_first_cycle->'test_adjustment', 'null'::jsonb) <> 'null'::jsonb
    or v_final_cycle->'test_receipt_verified' is distinct from 'false'::jsonb
    or coalesce(v_final_cycle->'test_adjustment', 'null'::jsonb) <> 'null'::jsonb
    or public.get_my_stripe_test_checkout_status(v_legacy.deal_id, v_legacy.obligation_id, v_legacy_quote, v_legacy_pi)
      is distinct from 'closed'
    or public.get_my_stripe_test_checkout_status(v_live.deal_id, v_signed.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'unverified' then
    raise exception 'Live, older, or mismatched checkout acquired Test adjustment evidence';
  end if;
  foreach v_control_deal in array array[v_live.deal_id, v_legacy.deal_id] loop
    select record into strict v_wallet_record from public.get_deal_payment_preflight_record(v_control_deal) record;
    if v_wallet_record->>'funding_status' is distinct from 'received'
      or v_wallet_record->'test_receipt_verified' is distinct from 'false'::jsonb
      or v_wallet_record->'test_adjustment' is distinct from 'null'::jsonb then
      raise exception 'Wallet mislabeled a Live or historical unbound Test receipt';
    end if;
  end loop;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  v_full_at := v_received_at + interval '2 seconds';
  perform * from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_TestInstallmentLoss', 'chargeback', v_full_at, 5025, 'USD', repeat('d', 64), v_first_pi, 'dp_TestInstallmentLoss');
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  select record into strict v_wallet_record from public.get_deal_payment_preflight_record(v_signed.deal_id) record;
  if v_wallet_record->>'obligation_id' is distinct from v_signed.obligation_id::text
    or v_wallet_record->'test_adjustment' is distinct from jsonb_build_object(
      'state', 'reversed', 'amount_minor', 5000, 'occurred_at', v_full_at
    ) then
    raise exception 'Wallet did not show the full adjustment on the exact Test obligation';
  end if;
  perform * from public.submit_deal_deliverable_link(v_signed.deal_id, v_final_item, 0, gen_random_uuid(),
    'https://example.test/last-test-installment-work');
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  perform * from public.begin_deal_deliverable_review(v_signed.deal_id, v_final_item, 1, gen_random_uuid());
  perform * from public.approve_deal_deliverable(v_signed.deal_id, v_final_item, 1, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  perform * from public.mark_deal_completion(v_signed.deal_id, 'in_progress', gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  select * into strict v_result from public.approve_deal_completion(v_signed.deal_id, 'creator_marked_complete', gen_random_uuid());
  if v_result.resulting_stage <> 'payment_due' or v_result.payment_blocker is not null then
    raise exception 'Ordinary approval did not unlock the independent second installment after the first Test receipt';
  end if;
  select cycle into strict v_final_unpaid from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
    where cycle->>'installment_sequence' = '2';
  v_final_obligation := (v_final_unpaid->>'obligation_id')::uuid;
  if v_final_obligation is null or v_final_unpaid->>'amount_minor' is distinct from '5001'
    or v_final_unpaid->>'funding_status' is distinct from 'not_received'
    or v_final_unpaid->>'cycle_state' is distinct from 'scheduled'
    or coalesce(v_final_unpaid->'test_adjustment', 'null'::jsonb) <> 'null'::jsonb then
    raise exception 'Second approved installment was not scheduled independently of the first Test adjustment';
  end if;
  select record into strict v_wallet_record from public.get_deal_payment_preflight_record(v_signed.deal_id) record;
  if v_wallet_record->>'obligation_id' is distinct from v_signed.obligation_id::text
    or v_wallet_record->'test_receipt_verified' is distinct from 'true'::jsonb
    or v_wallet_record->'test_adjustment' is distinct from jsonb_build_object(
      'state', 'reversed', 'amount_minor', 5000, 'occurred_at', v_full_at
    ) then
    raise exception 'Wallet replaced the recorded Test reversal with a future installment';
  end if;
  reset role;
  v_final_quote := pg_temp.bind_test_installment_fixture(v_final_obligation, 5001, v_final_pi);

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  v_final_received_at := clock_timestamp();
  perform * from public.apply_verified_stripe_test_payment_succeeded_event(v_final_obligation,
    'evt_TestInstallmentTwo', v_final_received_at, 5026, 'USD', v_hash, v_final_pi, v_final_quote);
  v_final_partial_at := v_final_received_at + interval '3 seconds';
  perform * from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_TestInstallmentSecondPartial', 'refund', v_final_partial_at, 1250, 'USD', repeat('e', 64),
    v_final_pi, 're_TestInstallmentSecondPartial');
  reset role;
  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  select cycle into strict v_first_cycle from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
    where cycle->>'installment_sequence' = '1';
  select cycle into strict v_final_cycle from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
    where cycle->>'installment_sequence' = '2';
  if v_first_cycle->'test_adjustment' is distinct from jsonb_build_object(
      'state', 'reversed', 'amount_minor', 5000, 'occurred_at', v_full_at)
    or v_final_cycle->'test_adjustment' is distinct from jsonb_build_object(
      'state', 'adjusted', 'amount_minor', 1250, 'occurred_at', v_final_partial_at)
    or v_first_cycle->>'funding_status' is distinct from 'received'
    or v_final_cycle->>'funding_status' is distinct from 'received'
    or public.get_my_stripe_test_checkout_status(v_signed.deal_id, v_signed.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'reversed'
    or public.get_my_stripe_test_checkout_status(v_signed.deal_id, v_final_obligation, v_final_quote, v_final_pi)
      is distinct from 'verified'
    or public.get_my_stripe_test_checkout_status(v_signed.deal_id, v_final_obligation, v_first_quote, v_first_pi)
      is distinct from 'unverified' then
    raise exception 'Test adjustment amount, state, timing, or quote recovered the wrong signed installment';
  end if;
  foreach v_actor in array array[v_creator, v_outsider] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    perform pg_temp.expect_test_checkout_denied(v_signed.deal_id, v_final_obligation, v_final_quote, v_final_pi);
  end loop;
  perform pg_temp.expect_wallet_payment_denied(v_signed.deal_id);
  reset role;
  update public.brand_workspace_member_access set can_manage_spend = false, access_version = 2
    where workspace_id = v_workspace and user_id = v_spender;
  perform set_config('request.jwt.claim.sub', v_spender::text, true);
  set local role authenticated;
  perform pg_temp.expect_test_checkout_denied(v_signed.deal_id, v_signed.obligation_id, v_first_quote, v_first_pi);
  if not exists (select from public.list_deal_payment_cycle_records(v_signed.deal_id) cycle
      where cycle->>'obligation_id' = v_final_obligation::text and cycle->'test_adjustment'->>'state' = 'adjusted') then
    raise exception 'Budget-only member lost authorized cycle read when spend permission was removed';
  end if;
  if not exists (select from public.get_deal_payment_preflight_record(v_signed.deal_id) record
      where record->'test_receipt_verified' = 'true'::jsonb) then
    raise exception 'Budget-only member lost authorized Wallet read when spend permission was removed';
  end if;
  reset role;
  update public.brand_workspace_member_access set can_view_budget = false, access_version = 3
    where workspace_id = v_workspace and user_id = v_spender;
  set local role authenticated;
  perform pg_temp.expect_wallet_payment_denied(v_signed.deal_id);
  begin
    perform * from public.list_deal_payment_cycle_records(v_signed.deal_id);
    raise exception 'Revoked budget permission retained exact Test adjustment visibility';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
  reset role;
  if (select count(*) from cosign_private.stripe_test_payment_charge_receipts receipt
      where receipt.obligation_id in (v_signed.obligation_id, v_final_obligation)) <> 2
    or exists (select from cosign_private.creator_wallet_ledger_entries where deal_id in (v_signed.deal_id, v_live.deal_id, v_legacy.deal_id))
    or exists (select from cosign_private.referral_rewards where deal_id in (v_signed.deal_id, v_live.deal_id, v_legacy.deal_id))
    or exists (select from cosign_private.creator_payment_adjustment_allocations where deal_id = v_signed.deal_id)
    or (select stage::text from public.deals where id = v_signed.deal_id) in ('completed', 'read_only_archive')
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before then
    raise exception 'Test installment adjustment created clearance, real credit, reward, or outbound delivery';
  end if;
end;
$$;

rollback;
select 'stripe_test_installment_adjustment_records PASS' as result;

-- All agreements and provider evidence are synthetic. No provider API runs.
begin;
set constraints all deferred;
\ir stripe_live_payment_fixture.sql

create function pg_temp.live_capture_snapshot(p_deal uuid, p_obligation uuid)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'deal', (select to_jsonb(d) from public.deals d where id = p_deal),
    'obligation', (select to_jsonb(o) from public.deal_payment_obligations o where id = p_obligation),
    'events', (select jsonb_agg(e order by event_id) from cosign_private.deal_payment_events e
      where e.obligation_id = p_obligation),
    'audits', (select jsonb_agg(a order by id) from public.audit_events a where a.subject_id = p_obligation),
    'wallet_entries', (select count(*) from cosign_private.creator_wallet_ledger_entries),
    'wallet_accounts', (select jsonb_agg(a order by a.wallet_id) from cosign_private.creator_wallet_accounts a),
    'notices', (select count(*) from public.in_app_notifications),
    'delivery_jobs', (select count(*) from cosign_private.notification_delivery_outbox),
    'test_intents', (select count(*) from cosign_private.stripe_test_payment_intents),
    'test_receipts', (select count(*) from cosign_private.stripe_test_payment_charge_receipts)
  );
$$;

create function pg_temp.expect_live_capture_denied(
  p_obligation uuid, p_quote uuid, p_intent text, p_charge text, p_version integer,
  p_event text, p_time timestamptz, p_gross bigint, p_currency text, p_digest text,
  p_state text, p_error text
) returns void language plpgsql as $$
begin
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(
    p_obligation, p_quote, p_intent, p_charge, p_version, p_event, p_time, p_gross, p_currency, p_digest);
  raise exception 'Live capture passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate is distinct from p_state or (p_error is not null and sqlerrm is distinct from p_error) then raise; end if;
end;
$$;

do $$
declare
  v_rpc constant text := 'public.apply_verified_stripe_live_payment_succeeded_event(uuid,uuid,text,text,integer,text,timestamptz,bigint,text,text)';
  v_status_rpc constant text := 'public.get_my_stripe_live_checkout_status(uuid,uuid,uuid,text)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_intent constant text := 'pi_localCapture01';
  v_other_intent constant text := 'pi_localCapture02';
  v_charge constant text := 'ch_localCapture01';
  v_event constant text := 'evt_localCapture01';
  v_alias constant text := 'evt_localCapture02';
  v_digest constant text := repeat('a', 64);
  v_alias_digest constant text := repeat('b', 64);
  v_owner uuid;
  v_workspace uuid;
  v_primary record;
  v_other record;
  v_manual record;
  v_quote uuid;
  v_other_quote uuid;
  v_occurred timestamptz;
  v_before jsonb;
  v_after jsonb;
  v_result record;
  v_denied record;
  v_receipt record;
  v_marker record;
  v_table text;
  v_actor uuid;
  v_cycle jsonb;
begin
  if not has_function_privilege('service_role', v_rpc, 'execute')
    or has_function_privilege('authenticated', v_rpc, 'execute')
    or has_function_privilege('anon', v_rpc, 'execute')
    or not has_function_privilege('authenticated', v_status_rpc, 'execute')
    or has_function_privilege('service_role', v_status_rpc, 'execute')
    or has_function_privilege('anon', v_status_rpc, 'execute')
    or exists (select from cosign_private.deal_payment_provider_adapters where provider_code = 'stripe_live')
    or exists (select from cosign_private.stripe_live_payment_charge_receipts)
    or exists (select from cosign_private.stripe_live_payment_capture_deliveries) then
    raise exception 'Capture grants are too broad or the migration provisioned a live provider';
  end if;
  foreach v_table in array array['stripe_live_payment_charge_receipts', 'stripe_live_payment_capture_deliveries'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'The % evidence must remain private', v_table;
    end if;
  end loop;

  select d.brand_workspace_id, m.user_id into strict v_workspace, v_owner
  from public.deals d join public.brand_memberships m on m.workspace_id = d.brand_workspace_id
    and m.role = 'owner' and m.revoked_at is null
  where d.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_primary from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_other from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_manual from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-capture-fee-only', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona_production', 'local-capture-verification-only', 'verified', now(), now())
  on conflict (workspace_id) do update set provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference, status = excluded.status,
    provider_occurred_at = excluded.provider_occurred_at, verified_at = excluded.verified_at;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select quote_id into strict v_quote from public.quote_my_stripe_live_payment_intent(v_primary.obligation_id);
  select quote_id into strict v_other_quote from public.quote_my_stripe_live_payment_intent(v_other.obligation_id);
  perform * from public.record_brand_payment_submission(v_manual.deal_id, 1, gen_random_uuid());
  reset role;
  set local role service_role;
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_event, now(), 5206, 'USD', v_digest, '42501', 'stripe_live_payment_capture_service_role_required');
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_primary.obligation_id, v_quote, v_intent,
    5206, 'USD', 'requires_payment_method', true, v_primary.obligation_id, 2, v_quote);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_other.obligation_id, v_other_quote, v_other_intent,
    5206, 'USD', 'requires_payment_method', true, v_other.obligation_id, 2, v_other_quote);
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_primary.deal_id, v_primary.obligation_id, v_quote, v_intent)
      is distinct from 'pending'
    or public.get_my_stripe_live_checkout_status(v_primary.deal_id, v_primary.obligation_id, v_other_quote, v_intent)
      is distinct from 'unverified' then
    raise exception 'Owner status did not distinguish pending from substituted pins';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  -- A capture stamped in the same whole second as the binding is valid.
  select date_trunc('second', bound_at) into strict v_occurred
    from cosign_private.stripe_live_payment_intent_bindings where quote_id = v_quote;
  v_before := pg_temp.live_capture_snapshot(v_primary.deal_id, v_primary.obligation_id);

  set local role service_role;
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_event, v_occurred, 5206, 'USD', v_digest, '55000', 'stripe_live_payment_capture_not_configured');
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code) values ('stripe_live');
  set local role service_role;
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_event, v_occurred, 5206, 'USD', v_digest, '55000', 'stripe_live_payment_capture_not_configured');
  reset role;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = true where provider_code = 'stripe_live';
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
  values ('local_capture_processor', true);

  set local role service_role;
  for v_denied in select * from (values
    (v_other.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_other_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_other_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 3, v_event, v_occurred, 5206, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5000, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'EUR', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred - interval '1 second', 5206, 'USD', v_digest, '55000'),
    (v_primary.obligation_id, v_quote, v_intent, 'not_a_charge', 2, v_event, v_occurred, 5206, 'USD', v_digest, '22023'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, 'not_an_event', v_occurred, 5206, 'USD', v_digest, '22023'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, 'infinity'::timestamptz, 5206, 'USD', v_digest, '22023'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, now() + interval '6 minutes', 5206, 'USD', v_digest, '22023'),
    (v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', 'invalid', '22023')
  ) denied(obligation, quote, intent, charge, version, event, occurred, gross, currency, digest, code) loop
    perform pg_temp.expect_live_capture_denied(v_denied.obligation, v_denied.quote, v_denied.intent,
      v_denied.charge, v_denied.version, v_denied.event, v_denied.occurred, v_denied.gross,
      v_denied.currency, v_denied.digest, v_denied.code,
      case when v_denied.code = '22023' then 'invalid_stripe_live_payment_capture' else 'stripe_live_payment_capture_mismatch' end);
  end loop;
  reset role;

  begin
    update public.deal_payment_obligations set funding_status = 'received', processor_funds_received_at = v_occurred,
      version = version + 1 where id = v_primary.obligation_id;
    raise exception 'A live quote was funded without a receipt';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_funding_evidence_required' then raise; end if;
  end;
  begin
    -- Model a restored reservation whose obligation has a manual report.
    perform set_config('session_replication_role', 'replica', true);
    update public.deal_payment_obligations set submission_status = 'brand_reported_sent',
      brand_submitted_at = v_occurred, version = version + 1 where id = v_primary.obligation_id;
    perform set_config('session_replication_role', 'origin', true);
    set local role service_role;
    perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
      v_event, v_occurred, 5206, 'USD', v_digest, '55000', 'stripe_live_payment_capture_mismatch');
    raise exception 'Restore synthetic manual fixture' using errcode = 'ZX001';
  exception when sqlstate 'ZX001' then null;
  end;

  set local role service_role;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_manual.obligation_id, 'stripe_live',
      'evt_generic_no_object', 'funds_received', v_occurred + interval '2 seconds', 5000, 'USD', v_digest, null);
    raise exception 'The generic reducer minted a Stripe Live event with no bound intent';
  exception when check_violation then
    if sqlerrm not like '%deal_payment_event_stripe_live_capture_reference%' then raise; end if;
  end;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_manual.obligation_id, 'stripe_live',
      'evt_generic_with_object', 'funds_received', v_occurred + interval '2 seconds', 5000, 'USD', v_digest, v_intent);
    raise exception 'The generic reducer accepted a caller-supplied live intent';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_verified_payment_event' then raise; end if;
  end;
  reset role;
  if pg_temp.live_capture_snapshot(v_primary.deal_id, v_primary.obligation_id) is distinct from v_before
    or exists (select from public.deal_payment_obligations where id = v_manual.obligation_id and funding_status <> 'not_received')
    or exists (select from cosign_private.stripe_live_payment_charge_receipts)
    or exists (select from cosign_private.stripe_live_payment_capture_deliveries) then
    raise exception 'Denied capture or generic funding changed payment state';
  end if;

  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_succeeded_event(
    v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', v_digest);
  if v_result.obligation_id is distinct from v_primary.obligation_id or v_result.duplicate is distinct from false
    or v_result.funding_status is distinct from 'received'
    or v_result.payment_version is distinct from (v_before->'obligation'->>'version')::integer + 1 then
    raise exception 'First charge did not record one funds-received transition';
  end if;
  reset role;
  v_after := pg_temp.live_capture_snapshot(v_primary.deal_id, v_primary.obligation_id);
  select * into strict v_receipt from cosign_private.stripe_live_payment_charge_receipts where quote_id = v_quote;
  select * into strict v_marker from cosign_private.deal_payment_events where event_id = v_receipt.payment_event_id;
  if v_receipt.charge_id is distinct from v_charge or v_marker.obligation_id is distinct from v_primary.obligation_id
    or v_marker.event_type is distinct from 'funds_received'
    or v_marker.provider_code is distinct from 'stripe_live' or v_marker.provider_event_id is distinct from v_event
    or v_marker.provider_object_id is distinct from v_intent or v_marker.payload_sha256 is distinct from v_digest
    or v_marker.occurred_at is distinct from v_occurred or v_marker.amount_minor is distinct from 5000
    or v_marker.currency_code is distinct from 'USD'
    or v_after->'obligation'->>'submission_status' is distinct from 'not_reported'
    or (v_after->'obligation'->>'processor_funds_received_at')::timestamptz is distinct from v_occurred
    or v_after->'obligation'->>'processor_funds_cleared_at' is not null
    or v_after->'obligation'->>'processor_funds_returned_at' is not null
    or (v_after - array['obligation', 'events', 'audits']) is distinct from (v_before - array['obligation', 'events', 'audits'])
    or (select count(*) from public.audit_events where subject_id = v_primary.obligation_id
      and action = 'deal_payment_provider_event_applied') <> 1 then
    raise exception 'Live capture lost exact evidence or changed a balance, deal, or notification';
  end if;

  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = false where provider_code = 'stripe_live';
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_succeeded_event(
    v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_event, v_occurred, 5206, 'USD', v_digest);
  if v_result.duplicate is distinct from true or v_result.funding_status is distinct from 'received'
    or v_result.payment_version is distinct from (v_after->'obligation'->>'version')::integer then
    raise exception 'An exact recorded event did not replay while capture was disabled';
  end if;
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_alias, v_occurred + interval '1 second', 5206, 'USD', v_alias_digest, '55000', 'stripe_live_payment_capture_not_configured');
  reset role;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = true where provider_code = 'stripe_live';
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_succeeded_event(
    v_primary.obligation_id, v_quote, v_intent, v_charge, 2, v_alias, v_occurred + interval '1 second', 5206, 'USD', v_alias_digest);
  if v_result.duplicate is distinct from true or v_result.payment_version is distinct from
    (v_after->'obligation'->>'version')::integer then
    raise exception 'A second delivery for the same charge advanced funding state';
  end if;
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_alias, v_occurred + interval '2 seconds', 5206, 'USD', v_alias_digest, '23505', 'stripe_live_payment_capture_conflict');
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, v_charge, 2,
    v_alias, v_occurred + interval '1 second', 5206, 'USD', v_digest, '23505', 'stripe_live_payment_capture_conflict');
  perform pg_temp.expect_live_capture_denied(v_primary.obligation_id, v_quote, v_intent, 'ch_localCapture02', 2,
    v_event, v_occurred, 5206, 'USD', v_digest, '23505', 'stripe_live_payment_capture_conflict');
  perform pg_temp.expect_live_capture_denied(v_other.obligation_id, v_other_quote, v_other_intent, 'ch_localCapture02', 2,
    v_event, v_occurred + interval '5 seconds', 5206, 'USD', v_digest, '23505', 'stripe_live_payment_capture_conflict');
  perform pg_temp.expect_live_capture_denied(v_other.obligation_id, v_other_quote, v_other_intent, v_charge, 2,
    'evt_otherCharge01', v_occurred + interval '5 seconds', 5206, 'USD', v_digest, '23505', null);
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_primary.obligation_id, 'local_capture_processor',
      'would-clear-live', 'funds_cleared', v_occurred + interval '5 seconds', 5000, 'USD', v_digest, null);
    raise exception 'An unrelated provider cleared a Stripe Live receipt';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_funding_evidence_required' then raise; end if;
  end;
  begin
    perform * from public.apply_verified_deal_payment_provider_event(v_primary.obligation_id, 'local_capture_processor',
      'would-return-live', 'funding_returned_to_brand', v_occurred + interval '5 seconds', 5000, 'USD', v_digest, null);
    raise exception 'An unrelated provider returned Stripe Live funds';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_out_of_order' then raise; end if;
  end;
  reset role;
  begin
    update public.deal_payment_obligations set funding_status = 'returned',
      processor_funds_returned_at = v_occurred + interval '5 seconds', version = version + 1 where id = v_primary.obligation_id;
    raise exception 'A direct update returned Stripe Live funds without verified evidence';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_funding_evidence_required' then raise; end if;
  end;
  begin
    update cosign_private.stripe_live_payment_charge_receipts set charge_id = 'ch_changed' where quote_id = v_quote;
    raise exception 'An accepted charge receipt could be overwritten';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;
  begin
    delete from cosign_private.stripe_live_payment_capture_deliveries where provider_event_id = v_event;
    raise exception 'An accepted Stripe delivery could be removed';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_primary.deal_id, v_primary.obligation_id, v_quote, v_intent)
      is distinct from 'processing'
    or public.get_my_stripe_live_checkout_status(v_primary.deal_id, v_primary.obligation_id, v_quote, v_other_intent)
      is distinct from 'unverified' then
    raise exception 'Owner status did not distinguish processing from another intent';
  end if;
  foreach v_actor in array array[v_owner, v_creator] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    select cycle into strict v_cycle from public.list_deal_payment_cycle_records(v_primary.deal_id) cycle
    where cycle->>'obligation_id' = v_primary.obligation_id::text;
    if v_cycle->>'funding_status' is distinct from 'received'
      or v_cycle->>'cycle_state' is distinct from 'processing'
      or v_cycle->'test_receipt_verified' is distinct from 'false'::jsonb
      or (select count(*) from public.list_deal_payment_event_records(v_primary.deal_id)
        where event_type = 'funds_received') <> 1
      or exists (select from public.list_deal_payment_event_records(v_primary.deal_id)
        where event_type in ('stripe_test_funds_received', 'funds_cleared', 'funding_returned_to_brand')) then
      raise exception 'The common timeline did not project exactly one live funds-received state';
    end if;
  end loop;
  begin
    perform public.get_my_stripe_live_checkout_status(v_primary.deal_id, v_primary.obligation_id, v_quote, v_intent);
    raise exception 'Creator read Brand checkout status without Brand spend access';
  exception when insufficient_privilege then null;
  end;
  reset role;
  if (select count(*) from cosign_private.stripe_live_payment_charge_receipts) <> 1
    or (select count(*) from cosign_private.stripe_live_payment_capture_deliveries) <> 2
    or not exists (select from cosign_private.stripe_live_payment_capture_deliveries
      where provider_event_id = v_event and quote_id = v_quote and occurred_at = v_occurred and payload_sha256 = v_digest)
    or not exists (select from cosign_private.stripe_live_payment_capture_deliveries
      where provider_event_id = v_alias and quote_id = v_quote and occurred_at = v_occurred + interval '1 second'
        and payload_sha256 = v_alias_digest)
    or not exists (select from public.deal_payment_obligations where id = v_other.obligation_id and funding_status = 'not_received')
    or exists (select from cosign_private.deal_payment_events where provider_event_id = 'evt_otherCharge01')
    or pg_temp.live_capture_snapshot(v_primary.deal_id, v_primary.obligation_id) is distinct from v_after then
    raise exception 'Replay, denied settlement or unrelated charge changed payment evidence or balances';
  end if;
end;
$$;

rollback;
select 'stripe_live_payment_capture PASS' as result;

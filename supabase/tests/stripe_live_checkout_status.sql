-- Read through exact signed Live and Test payment facts in a disposable DB.
-- Every inquiry, receipt, wallet credit, and reversal in this test rolls back.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.live_checkout_snapshot(p_obligations uuid[])
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'obligations', (select jsonb_agg(obligation order by obligation.id) from public.deal_payment_obligations obligation
      where obligation.id = any(p_obligations)),
    'quotes', (select count(*) from cosign_private.stripe_live_payment_quotes),
    'bindings', (select count(*) from cosign_private.stripe_live_payment_intent_bindings),
    'events', (select count(*) from cosign_private.deal_payment_events),
    'capture_deliveries', (select count(*) from cosign_private.stripe_live_payment_capture_deliveries),
    'clearance_queue', (select jsonb_agg(queued order by queued.quote_id) from cosign_private.stripe_live_payment_clearance_queue queued),
    'clearances', (select count(*) from cosign_private.stripe_live_payment_clearance_receipts),
    'reversal_deliveries', (select count(*) from cosign_private.stripe_live_payment_reversal_deliveries),
    'ledger', (select count(*) from cosign_private.creator_wallet_ledger_entries),
    'audit', (select count(*) from public.audit_events),
    'notices', (select count(*) from public.in_app_notifications),
    'outbox', (select count(*) from cosign_private.notification_delivery_outbox)
  );
$$;

create function pg_temp.expect_live_checkout_scope_denied(
  p_deal uuid, p_obligation uuid, p_quote uuid, p_intent text, p_state text
) returns void language plpgsql as $$
begin
  perform public.get_my_stripe_live_checkout_status(p_deal, p_obligation, p_quote, p_intent);
  raise exception 'Unauthorized saved Live checkout was readable';
exception when others then
  if sqlstate <> p_state then raise; end if;
end;
$$;

do $$
declare
  v_rpc constant regprocedure := 'public.get_my_stripe_live_checkout_status(uuid,uuid,uuid,text)'::regprocedure;
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_spender constant uuid := 'd9700000-0000-4000-8000-000000000001';
  v_viewer constant uuid := 'd9700000-0000-4000-8000-000000000002';
  v_spend_only constant uuid := 'd9700000-0000-4000-8000-000000000003';
  v_other_member constant uuid := 'd9700000-0000-4000-8000-000000000004';
  v_template constant text := 'itmpl_LocalLiveCheckoutStatus';
  v_production_ref constant text := 'inq_LocalLiveCheckoutStatus';
  v_test_ref constant text := 'inq_LocalSandboxCheckoutStatus';
  v_first_pi constant text := 'pi_LocalLiveCheckout01';
  v_second_pi constant text := 'pi_LocalLiveCheckout02';
  v_test_pi constant text := 'pi_LocalTestCheckout03';
  v_first_charge constant text := 'ch_LocalLiveCheckout01';
  v_second_charge constant text := 'ch_LocalLiveCheckout02';
  v_hash constant text := repeat('a', 64);
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_workspace uuid;
  v_owner uuid;
  v_first record;
  v_second record;
  v_test record;
  v_production record;
  v_sandbox record;
  v_first_quote uuid;
  v_second_quote uuid;
  v_test_quote uuid;
  v_verified_at timestamptz;
  v_capture_at timestamptz;
  v_result record;
  v_obligations uuid[];
  v_actor uuid;
  v_before jsonb;
begin
  if not has_function_privilege('authenticated', v_rpc, 'execute')
    or has_function_privilege('anon', v_rpc, 'execute')
    or has_function_privilege('service_role', v_rpc, 'execute')
    or not exists (select from pg_catalog.pg_proc routine where routine.oid = v_rpc
      and routine.provolatile = 's' and routine.prosecdef and routine.prorettype = 'text'::regtype
      and not routine.proretset) then
    raise exception 'Live recovery should be a stable scalar receipt available only to authenticated callers';
  end if;
  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_owner
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_first from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_second from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  select * into strict v_test from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  v_obligations := array[v_first.obligation_id, v_second.obligation_id, v_test.obligation_id];
  insert into auth.users (id) values (v_spender), (v_viewer), (v_spend_only), (v_other_member);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_spender, 'editor'), (v_workspace, v_viewer, 'editor'),
    (v_workspace, v_spend_only, 'editor'), (v_workspace, v_other_member, 'editor');
  insert into public.brand_workspace_member_access
    (workspace_id, user_id, can_view_campaigns, can_view_budget, can_manage_spend, updated_by_user_id)
  values (v_workspace, v_spender, true, true, true, v_owner), (v_workspace, v_viewer, true, true, false, v_owner),
    (v_workspace, v_spend_only, true, false, true, v_owner), (v_workspace, v_other_member, true, true, true, v_owner);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_workspace, v_spender, v_first.campaign_id, v_owner), (v_workspace, v_viewer, v_first.campaign_id, v_owner),
    (v_workspace, v_spend_only, v_first.campaign_id, v_owner), (v_workspace, v_other_member, v_second.campaign_id, v_owner);

  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select * into strict v_production from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, gen_random_uuid(), v_template);
  if public.bind_brand_business_verification_live_attempt(v_production.attempt_id, v_owner, v_production_ref, clock_timestamp())
    is distinct from true then raise exception 'Could not bind the exact Production verification inquiry'; end if;
  v_verified_at := clock_timestamp();
  perform public.record_persona_production_brand_business_verification_event('evt_LocalLiveCheckoutVerified', v_production.attempt_id,
    v_production_ref, 'verified', v_verified_at, v_hash, v_template);
  select * into strict v_sandbox from public.reserve_brand_business_verification_attempt(v_workspace, v_owner, gen_random_uuid());
  if public.bind_brand_business_verification_attempt(v_sandbox.attempt_id, v_owner, v_test_ref, clock_timestamp())
    is distinct from true then raise exception 'Could not bind the separate Test checkout verification inquiry'; end if;
  perform public.record_persona_brand_business_verification_event('evt_LocalTestCheckoutVerified', v_workspace,
    v_test_ref, 'verified', clock_timestamp(), repeat('b', 64));
  reset role;
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-live-checkout-status-fee', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_payment_fee_schedules (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor,
    schedule_reference, verified_at, valid_until)
  values ('USD', 0, 0, 'local-test-checkout-status-fee', now() - interval '1 minute', now() + interval '1 day')
  on conflict (currency_code) do update set stripe_fee_basis_points = excluded.stripe_fee_basis_points,
    stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor, schedule_reference = excluded.schedule_reference,
    verified_at = excluded.verified_at, valid_until = excluded.valid_until;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
    values ('stripe_live', true), ('stripe_test', true)
    on conflict (provider_code) do update set verified_events_enabled = excluded.verified_events_enabled;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select quote_id into strict v_first_quote from public.quote_my_stripe_live_payment_intent(v_first.obligation_id);
  select quote_id into strict v_second_quote from public.quote_my_stripe_live_payment_intent(v_second.obligation_id);
  select quote_id into strict v_test_quote from public.quote_my_stripe_test_payment_intent(v_test.obligation_id);
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'unverified' then
    raise exception 'An unbound quote returned a payment receipt';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_first.obligation_id, v_first_quote,
    v_first_pi, 5206, 'USD', 'requires_payment_method', true, v_first.obligation_id, 2, v_first_quote);
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_second.obligation_id, v_second_quote,
    v_second_pi, 5206, 'USD', 'requires_payment_method', true, v_second.obligation_id, 2, v_second_quote);
  perform * from public.bind_stripe_test_payment_intent_fee_quote(v_test.obligation_id, v_test_quote,
    v_test_pi, 5025, 'USD', 'requires_payment_method', false, v_test.obligation_id, 2, v_test_quote);
  reset role;

  v_before := pg_temp.live_checkout_snapshot(v_obligations);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, gen_random_uuid(), v_first_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_second_quote, v_first_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_second_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_second.obligation_id, v_second_quote, v_second_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_second.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, 'malformed')
      is distinct from 'unverified'
    or public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, null)
      is distinct from 'unverified' then
    raise exception 'An exact unreceived, mismatched, or malformed checkout exposed verified payment';
  end if;
  reset role;
  if pg_temp.live_checkout_snapshot(v_obligations) is distinct from v_before then
    raise exception 'An unverified checkout read changed reservation or payment state';
  end if;

  v_capture_at := date_trunc('second', clock_timestamp());
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_first.obligation_id, v_first_quote,
    v_first_pi, v_first_charge, 2, 'evt_LocalLiveCheckoutCapture01', v_capture_at, 5206, 'USD', v_hash);
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_second.obligation_id, v_second_quote,
    v_second_pi, v_second_charge, 2, 'evt_LocalLiveCheckoutCapture02', v_capture_at, 5206, 'USD', repeat('b', 64));
  perform * from public.apply_verified_stripe_test_payment_succeeded_event(v_test.obligation_id, 'evt_LocalTestCheckoutCapture03',
    v_capture_at, 5025, 'USD', repeat('c', 64), v_test_pi, v_test_quote);
  reset role;

  v_before := pg_temp.live_checkout_snapshot(v_obligations);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'captured'
    or public.get_my_stripe_live_checkout_status(v_second.deal_id, v_second.obligation_id, v_second_quote, v_second_pi)
      is distinct from 'captured'
    or public.get_my_stripe_live_checkout_status(v_test.deal_id, v_test.obligation_id, v_test_quote, v_test_pi)
      is distinct from 'unverified'
    or public.get_my_stripe_test_checkout_status(v_test.deal_id, v_test.obligation_id, v_test_quote, v_test_pi)
      is distinct from 'verified'
    or public.get_my_stripe_test_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'unverified' then
    raise exception 'Verified Live capture or authoritative own-mode Test read leaked across payment modes';
  end if;
  perform set_config('request.jwt.claim.sub', v_spender::text, true);
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'captured' then
    raise exception 'A currently assigned budget-and-spend Brand member could not recover the exact Live receipt';
  end if;
  perform pg_temp.expect_live_checkout_scope_denied(v_second.deal_id, v_second.obligation_id, v_second_quote, v_second_pi, '42501');
  foreach v_actor in array array[v_creator, v_viewer, v_spend_only, v_other_member] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    perform pg_temp.expect_live_checkout_scope_denied(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi, '42501');
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  perform pg_temp.expect_live_checkout_scope_denied(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi, '28000');
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform pg_temp.expect_live_checkout_scope_denied(gen_random_uuid(), v_first.obligation_id, v_first_quote, v_first_pi, '42501');
  reset role;
  if pg_temp.live_checkout_snapshot(v_obligations) is distinct from v_before then
    raise exception 'Authorized or denied capture read changed payment evidence, wallet, audit, or delivery';
  end if;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_first_quote,
    v_first_charge, 'txn_LocalLiveCheckoutClearance', 5206, 180, 5026, 'USD', v_capture_at, clock_timestamp(), repeat('d', 64));
  if v_result.funding_status is distinct from 'cleared' then raise exception 'Signed clearance fixture did not clear'; end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalLiveCheckoutLaterRejected', v_production.attempt_id,
    v_production_ref, 'rejected', v_verified_at + interval '1 second', repeat('e', 64), v_template);
  reset role;
  update cosign_private.brand_business_verification_live_policy set intake_enabled = false where singleton;
  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = false where provider_code = 'stripe_live';
  v_before := pg_temp.live_checkout_snapshot(v_obligations);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'cleared' then
    raise exception 'Paid Live receipt depended on current Persona or provider activation';
  end if;
  reset role;
  if pg_temp.live_checkout_snapshot(v_obligations) is distinct from v_before then
    raise exception 'Verified clearance lookup mutated historical payment state';
  end if;

  -- Model a damaged local restore, where the aggregate still says cleared but
  -- the exact capture delivery is missing. Reading fails closed.
  begin
    set local session_replication_role = replica;
    delete from cosign_private.stripe_live_payment_capture_deliveries where quote_id = v_first_quote;
    set local session_replication_role = origin;
    set local role authenticated;
    if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
        is distinct from 'closed' then
      raise exception 'Historical settlement without exact capture evidence appeared verified';
    end if;
    reset role;
    raise exception 'Restore authentic Live capture evidence' using errcode = 'P5091';
  exception when sqlstate 'P5091' then null;
  end;

  update cosign_private.deal_payment_provider_adapters set verified_events_enabled = true where provider_code = 'stripe_live';
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.apply_verified_stripe_live_payment_reversal(v_second_charge, v_second_pi, 're_LocalLiveCheckoutPartial02',
    'refund', 'evt_LocalLiveCheckoutPartial02', clock_timestamp(), 999, 'USD', repeat('f', 64));
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_second.deal_id, v_second.obligation_id, v_second_quote, v_second_pi)
      is distinct from 'closed' then
    raise exception 'A partial reversal was exposed as an intact Live receipt or available checkout';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.apply_verified_stripe_live_payment_reversal(v_second_charge, v_second_pi, 're_LocalLiveCheckoutRest02',
    'refund', 'evt_LocalLiveCheckoutRest02', clock_timestamp(), 4207, 'USD', repeat('c', 64));
  perform * from public.apply_verified_stripe_live_payment_reversal(v_first_charge, v_first_pi, 're_LocalLiveCheckoutFull01',
    'refund', 'evt_LocalLiveCheckoutFull01', clock_timestamp(), 5206, 'USD', repeat('d', 64));
  reset role;
  v_before := pg_temp.live_checkout_snapshot(v_obligations);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'reversed'
    or public.get_my_stripe_live_checkout_status(v_second.deal_id, v_second.obligation_id, v_second_quote, v_second_pi)
      is distinct from 'reversed' then
    raise exception 'Receipt recovery did not recognize exact full post-clear and pre-clear reversals';
  end if;
  perform set_config('request.jwt.claim.sub', v_spender::text, true);
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'reversed' then
    raise exception 'Authorized delegated spender lost the settled historical receipt';
  end if;
  reset role;
  delete from public.brand_workspace_campaign_assignments
    where workspace_id = v_workspace and user_id = v_spender and campaign_id = v_first.campaign_id;
  set local role authenticated;
  perform pg_temp.expect_live_checkout_scope_denied(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi, '42501');
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.get_my_stripe_live_checkout_status(v_first.deal_id, v_first.obligation_id, v_first_quote, v_first_pi)
      is distinct from 'reversed' then
    raise exception 'A different member losing access blocked the owner receipt';
  end if;
  reset role;

  begin
    set local session_replication_role = replica;
    delete from cosign_private.stripe_live_payment_reversal_deliveries where provider_event_id = 'evt_LocalLiveCheckoutRest02';
    set local session_replication_role = origin;
    set local role authenticated;
    if public.get_my_stripe_live_checkout_status(v_second.deal_id, v_second.obligation_id, v_second_quote, v_second_pi)
        is distinct from 'closed' then
      raise exception 'A full reversal aggregate missing a canonical delivery appeared verified';
    end if;
    reset role;
    raise exception 'Restore authentic Live reversal evidence' using errcode = 'P5092';
  exception when sqlstate 'P5092' then null;
  end;
  if pg_temp.live_checkout_snapshot(v_obligations) is distinct from v_before then
    raise exception 'Receipt recovery mutated historical payment, settlement, wallet, audit, or delivery';
  end if;
end;
$$;

rollback;
select 'stripe_live_checkout_status PASS' as result;

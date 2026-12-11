-- Rollback-only signed payment, reservation, and synthetic provider evidence.
-- No Stripe account is contacted, no money moves, and no delivery is sent.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_live_payout_denied(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Payout operation unexpectedly passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

do $$
declare
  v_rpcs constant text[] := array[
    'public.claim_creator_wallet_live_payout_work()',
    'public.authorize_creator_wallet_live_payout_step(uuid,uuid,text)',
    'public.record_creator_wallet_live_transfer(uuid,uuid,text,text,bigint,text)',
    'public.record_creator_wallet_live_payout(uuid,uuid,text,text,bigint,text)',
    'public.apply_verified_creator_wallet_live_payout_event(text,text,uuid,text,text,text,bigint,text,timestamptz)'
  ];
  v_owner constant uuid := 'd9500000-0000-4000-8000-000000000001';
  v_test_owner constant uuid := 'd9500000-0000-4000-8000-000000000002';
  v_aged_owner constant uuid := 'd9500000-0000-4000-8000-000000000003';
  v_gross constant bigint := 1500;
  v_net constant bigint := 1451;
  v_account constant text := 'acct_LocalLivePayout01';
  v_test_account constant text := 'acct_LocalTestPayout01';
  v_aged_account constant text := 'acct_LocalLivePayoutAged';
  v_paid_request constant uuid := 'd9510000-0000-4000-8000-000000000001';
  v_failed_request constant uuid := 'd9510000-0000-4000-8000-000000000002';
  v_aged_request constant uuid := 'd9510000-0000-4000-8000-000000000003';
  v_test_request constant uuid := 'd9510000-0000-4000-8000-000000000004';
  v_sibling_request constant uuid := 'd9510000-0000-4000-8000-000000000005';
  v_policy constant text := 'installment-test-policy-v1';
  v_digest constant text := repeat('a', 64);
  v_paid_transfer constant text := 'tr_LocalLivePayout01';
  v_paid_object constant text := 'po_LocalLivePayout01';
  v_failed_transfer constant text := 'tr_LocalLivePayout02';
  v_failed_object constant text := 'po_LocalLivePayout02';
  v_paid_event constant text := 'evt_LocalLivePayoutPaid';
  v_failed_event constant text := 'evt_LocalLivePayoutFailed';
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_rpc text;
  v_table text;
  v_actor uuid;
  v_profile uuid;
  v_deal record;
  v_brand uuid;
  v_workspace uuid;
  v_checkout_quote uuid;
  v_capture_at timestamptz;
  v_connect_key text;
  v_fixture record;
  v_result record;
  v_value jsonb;
  v_hold jsonb;
  v_work jsonb;
  v_paid uuid;
  v_failed uuid;
  v_aged uuid;
  v_sibling uuid;
  v_test uuid;
  v_lease uuid;
  v_previous_lease uuid;
  v_transfer_started_at timestamptz;
  v_paid_at timestamptz;
  v_failed_at timestamptz;
  v_before_counts bigint[];
begin
  foreach v_rpc in array v_rpcs loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Live payout routine % is not service-role-only', v_rpc;
    end if;
  end loop;
  foreach v_table in array array['creator_wallet_live_payout_policy', 'creator_wallet_live_payout_execution',
    'creator_wallet_live_payout_events'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Payout driver table % has direct access', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.creator_wallet_live_payout_policy where enabled)
    or exists (select from cosign_private.creator_wallet_live_payout_execution) then
    raise exception 'Payout migration enabled or prepopulated a Live payout';
  end if;

  foreach v_actor in array array[v_owner, v_test_owner, v_aged_owner] loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_actor, 'live-payout-' || v_actor::text || '@example.test', now(), now(), now());
    insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
      values ('creator', 'live_payout_' || right(v_actor::text, 4), 'Disposable Payout Creator', v_actor, now())
      returning id into strict v_profile;
    insert into public.creator_accounts (user_id, profile_id, onboarding_state) values (v_actor, v_profile, 'complete');
    insert into public.creator_social_connections (creator_user_id, platform, provider_account_id, display_handle,
      state, ownership_verified_at) values (v_actor, 'tiktok', 'local-payout-tiktok-' || v_actor::text, '@payoutfixture', 'healthy', now()),
      (v_actor, 'instagram', 'local-payout-ig-' || v_actor::text, '@payoutfixture', 'connected', now());
  end loop;
  insert into cosign_private.creator_stripe_test_connect_accounts (creator_user_id, stripe_account_id,
    creation_idempotency_key, details_submitted, payouts_enabled, transfers_active, last_checked_at)
  values (v_owner, 'acct_LocalTestPayoutMirror', 'cosign_test_connect_' || v_owner::text, true, true, true, clock_timestamp()),
    (v_test_owner, v_test_account, 'cosign_test_connect_' || v_test_owner::text, true, true, true, clock_timestamp());
  insert into cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, amount_minor, entry_type, source_key)
    values (v_test_owner, 'USD', 2000, 'adjustment', 'local-payout-execution-test-opening-credit'),
      (v_aged_owner, 'USD', 2000, 'adjustment', 'local-payout-execution-aged-opening-credit');
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select idempotency_key into strict v_connect_key from public.begin_creator_stripe_live_connect_setup(v_owner);
  if public.bind_creator_stripe_live_connect_account(v_owner, v_account, v_connect_key) is distinct from true
    or public.update_creator_stripe_live_connect_status(v_owner, v_account, true, true, true,
      0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'Exact verified Creator Live Connect fixture was unavailable';
  end if;
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_aged_owner);
  if public.bind_creator_stripe_live_connect_account(v_aged_owner, v_aged_account, v_result.idempotency_key) is distinct from true
    or public.update_creator_stripe_live_connect_status(v_aged_owner, v_aged_account, true, true, true,
      0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'Independent expired-key Creator Live Connect fixture was unavailable';
  end if;
  reset role;

  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_brand
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_deal from pg_temp.make_live_payment_fixture(v_workspace, v_brand, v_owner, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-live-payout-capture-fees', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona_production', 'local-live-payout-capture-verification', 'verified', now(), now())
  on conflict (workspace_id) do update set provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference, status = excluded.status,
    provider_occurred_at = excluded.provider_occurred_at, verified_at = excluded.verified_at;
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  select quote_id into strict v_checkout_quote from public.quote_my_stripe_live_payment_intent(v_deal.obligation_id);
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled) values ('stripe_live', true);
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_deal.obligation_id, v_checkout_quote,
    'pi_LocalPayoutCredit', 5206, 'USD', 'requires_payment_method', true, v_deal.obligation_id, 2, v_checkout_quote);
  v_capture_at := date_trunc('second', clock_timestamp());
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_deal.obligation_id, v_checkout_quote,
    'pi_LocalPayoutCredit', 'ch_LocalPayoutCredit', 2, 'evt_LocalPayoutCredit', v_capture_at, 5206, 'USD', repeat('a', 64));
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_checkout_quote,
    'ch_LocalPayoutCredit', 'txn_LocalPayoutCredit', 5206, 180, 5026, 'USD', v_capture_at, clock_timestamp(), repeat('b', 64));
  reset role;
  if v_result.funding_status is distinct from 'cleared'
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_owner
      and currency_code = 'USD') is distinct from 5000::numeric then
    raise exception 'Real signed Creator payment did not credit the disposable wallet';
  end if;

  insert into cosign_private.creator_wallet_live_withdrawal_fee_schedules (currency_code, minimum_amount_minor,
    stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, quotes_enabled)
  values ('USD', 1500, 100, 30, 'local-live-payout-fees', now() - interval '1 minute', now() + interval '1 day', true);
  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = true where singleton;
  insert into cosign_private.creator_wallet_payout_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at) values ('USD', 100, 30, 'local-payout-test-fees', now())
  on conflict (currency_code) do update set stripe_fee_basis_points = excluded.stripe_fee_basis_points,
    stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor, schedule_reference = excluded.schedule_reference,
    verified_at = excluded.verified_at;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  for v_fixture in select * from (values (1, v_paid_request), (2, v_failed_request), (3, v_sibling_request)) row_data(seq, request_id)
    order by seq loop
    v_value := public.quote_my_creator_wallet_live_withdrawal(v_gross, 'USD');
    v_hold := public.request_my_creator_wallet_live_withdrawal((v_value->>'quote_id')::uuid, v_fixture.request_id);
    if v_hold->>'provider_mode' is distinct from 'live' or v_hold->>'amount_minor' is distinct from v_gross::text
      or v_hold->>'payout_amount_minor' is distinct from v_net::text then
      raise exception 'Real Live wallet reservation did not pin the expected gross and net';
    end if;
    case v_fixture.seq
      when 1 then v_paid := (v_hold->>'withdrawal_id')::uuid;
      when 2 then v_failed := (v_hold->>'withdrawal_id')::uuid;
      when 3 then v_sibling := (v_hold->>'withdrawal_id')::uuid;
    end case;
  end loop;
  perform set_config('request.jwt.claim.sub', v_aged_owner::text, true);
  v_value := public.quote_my_creator_wallet_live_withdrawal(v_gross, 'USD');
  v_aged := (public.request_my_creator_wallet_live_withdrawal((v_value->>'quote_id')::uuid, v_aged_request)->>'withdrawal_id')::uuid;
  perform set_config('request.jwt.claim.sub', v_test_owner::text, true);
  v_value := public.quote_my_creator_wallet_withdrawal(1500, 'USD');
  v_test := (public.request_my_creator_wallet_withdrawal((v_value->>'quote_id')::uuid, v_test_request)->>'withdrawal_id')::uuid;
  reset role;
  select array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
    (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
    (select count(*) from cosign_private.creator_wallet_payout_provider_events),
    (select count(*) from cosign_private.notification_delivery_outbox)] into v_before_counts;

  set local role service_role;
  perform pg_temp.expect_live_payout_denied('select public.claim_creator_wallet_live_payout_work()', '42501');
  perform set_config('request.jwt.claim.role', '', true);
  if public.claim_creator_wallet_live_payout_work() is not null then
    raise exception 'Default-off Live payout worker claimed an existing reservation';
  end if;
  reset role;
  if exists (select from cosign_private.creator_wallet_live_payout_execution) then
    raise exception 'A disabled claim mutated Live payout execution';
  end if;
  begin
    set local role service_role;
    v_value := public.begin_creator_wallet_withdrawal_payout(v_test_owner, v_test_request, false);
    if v_value->>'withdrawal_id' is distinct from v_test::text or v_value->>'payout_state' is distinct from 'processing'
      or v_value->>'stripe_account_id' is distinct from v_test_account then
      raise exception 'The mode fence broke the supported Test payout claim';
    end if;
    reset role;
    raise exception 'Roll back the independent synthetic Test worker claim' using errcode = 'P5072';
  exception when sqlstate 'P5072' then null;
  end;
  insert into cosign_private.creator_wallet_live_payout_policy (singleton, enabled) values (true, true)
    on conflict (singleton) do update set enabled = excluded.enabled;
  set local role service_role;
  v_work := public.claim_creator_wallet_live_payout_work();
  v_previous_lease := (v_work->>'lease_id')::uuid;
  if v_work->>'withdrawal_id' is distinct from v_paid::text or v_work->>'owner_user_id' is distinct from v_owner::text
    or v_work->>'connected_account_id' is distinct from v_account or v_work->>'connect_idempotency_key' is distinct from v_connect_key
    or v_work->>'payout_amount_minor' is distinct from v_net::text or v_work->>'currency_code' is distinct from 'USD'
    or v_work->>'stripe_transfer_id' is not null or v_previous_lease is null then
    raise exception 'Live payout claim did not bind exact owner, quote net, and Connect identity';
  end if;
  perform pg_temp.expect_live_payout_denied(format('select public.begin_creator_wallet_withdrawal_payout(%L,%L,false)',
    v_owner, v_paid_request), '22023', 'withdrawal_request_unavailable');
  if public.authorize_creator_wallet_live_payout_step(v_paid, gen_random_uuid(), 'setup') is distinct from false
    or public.authorize_creator_wallet_live_payout_step(v_test, v_previous_lease, 'setup') is distinct from false then
    raise exception 'Wrong worker lease or Stripe Test withdrawal could authorize Live work';
  end if;
  perform pg_temp.expect_live_payout_denied(format('select public.authorize_creator_wallet_live_payout_step(%L,%L,%L)',
    v_paid, v_previous_lease, 'unexpected'), '22023');
  reset role;
  update cosign_private.creator_wallet_live_payout_execution set lease_expires_at = clock_timestamp() + interval '25 seconds'
    where withdrawal_id = v_paid;
  set local role service_role;
  if public.authorize_creator_wallet_live_payout_step(v_paid, v_previous_lease, 'transfer') is distinct from false then
    raise exception 'A lease with less than the minimum provider window authorized money movement';
  end if;
  reset role;
  update cosign_private.creator_wallet_live_payout_execution
    set lease_expires_at = clock_timestamp() - interval '1 second', next_check_at = clock_timestamp() - interval '1 second'
    where withdrawal_id = v_paid;
  set local role service_role;
  if public.authorize_creator_wallet_live_payout_step(v_paid, v_previous_lease, 'setup') is distinct from false then
    raise exception 'Already expired worker lease still authorized provider work';
  end if;
  v_work := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_work->>'lease_id')::uuid;
  if v_work->>'withdrawal_id' is distinct from v_paid::text or v_lease is null or v_lease = v_previous_lease
    or public.authorize_creator_wallet_live_payout_step(v_paid, v_previous_lease, 'transfer') is distinct from false
    or public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'setup') is distinct from true
    or public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'payout') is distinct from false then
    raise exception 'Replacement lease did not fence its prior worker or enforce provider-step order';
  end if;
  reset role;

  begin
    insert into cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, amount_minor, entry_type, source_key)
      values (v_owner, 'USD', -1000, 'adjustment', 'local-live-payout-underfunded-savepoint');
    set local role service_role;
    if public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'transfer') is distinct from false then
      raise exception 'Provider transfer was authorized after a local balance adjustment underfunded the holds';
    end if;
    reset role;
    raise exception 'Roll back the synthetic underfunded wallet' using errcode = 'P5071';
  exception when sqlstate 'P5071' then null;
  end;

  set local role service_role;
  if public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'transfer') is distinct from true then
    raise exception 'Exact verified claim could not begin its transfer';
  end if;
  if public.record_creator_wallet_live_transfer(v_paid, v_previous_lease, v_account, v_paid_transfer, v_net, 'USD')
      is distinct from false
    or public.record_creator_wallet_live_transfer(v_paid, v_lease, v_account, v_paid_transfer, v_gross, 'USD')
      is distinct from false
    or public.record_creator_wallet_live_transfer(v_paid, v_lease, v_test_account, v_paid_transfer, v_net, 'USD')
      is distinct from false then
    raise exception 'Transfer evidence accepted an obsolete lease, gross amount, or Test account';
  end if;
  if public.record_creator_wallet_live_transfer(v_paid, v_lease, v_account, v_paid_transfer, v_net, 'USD') is distinct from true
    or public.record_creator_wallet_live_transfer(v_paid, v_lease, v_account, v_paid_transfer, v_net, 'USD') is distinct from true
    or public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'payout') is distinct from true then
    raise exception 'The exact replayed transfer did not unlock the paid provider step';
  end if;
  begin
    reset role;
    update cosign_private.creator_wallet_live_payout_execution set payout_started_at = clock_timestamp() - interval '21 hours'
      where withdrawal_id = v_paid;
    set local role service_role;
    if public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'payout') is distinct from false then
      raise exception 'An expired Stripe payout idempotency key could authorize new provider money';
    end if;
    reset role;
    if not exists (select from cosign_private.creator_wallet_live_payout_execution where withdrawal_id = v_paid
        and needs_reconciliation and stripe_payout_id is null) then
      raise exception 'An expired payout key did not mark its exact hold for review';
    end if;
    raise exception 'Roll back the synthetic aged payout to exercise a valid signed result' using errcode = 'P5074';
  exception when sqlstate 'P5074' then null;
  end;
  v_paid_at := clock_timestamp();
  perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
    v_paid_event, v_digest, v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at),
    '55000', 'creator_wallet_live_payout_receipt_pending');
  reset role;
  update cosign_private.creator_wallet_live_payout_policy set enabled = false where singleton;
  set local role service_role;
  if public.claim_creator_wallet_live_payout_work() is not null
    or public.authorize_creator_wallet_live_payout_step(v_paid, v_lease, 'payout') is distinct from false then
    raise exception 'Paused Live payout policy allowed new work';
  end if;
  if public.record_creator_wallet_live_payout(v_paid, v_previous_lease, v_account, v_paid_object, v_net, 'USD') is distinct from false
    or public.record_creator_wallet_live_payout(v_paid, v_lease, v_account, v_paid_object, v_net, 'EUR') is distinct from false
    or public.record_creator_wallet_live_payout(v_paid, v_lease, v_account, v_paid_object, v_net, 'USD') is distinct from true then
    raise exception 'Payout evidence lost its exact worker lease, currency, or net';
  end if;
  reset role;
  if not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_paid
      and status = 'requested' and payout_state = 'pending')
    or exists (select from cosign_private.creator_wallet_ledger_entries where source_key = 'creator_withdrawal_paid:' || v_paid::text) then
    raise exception 'Provider payout creation caused an unsigned settlement';
  end if;
  perform pg_temp.expect_live_payout_denied(format($q$update cosign_private.creator_wallet_withdrawal_requests
    set status = 'paid', payout_state = 'paid', paid_at = clock_timestamp() where withdrawal_id = %L$q$, v_paid),
    '55000', 'stripe_live_withdrawal_worker_required');
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_value := public.get_my_creator_wallet_live_withdrawal_receipt(v_paid_request, null);
  if v_value->>'payout_state' is distinct from 'pending' or v_value->'requires_review' is distinct from 'false'::jsonb then
    raise exception 'An ordinary pending payout was incorrectly presented as under review';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  if public.list_creator_wallet_processing_payouts(v_account) is distinct from '[]'::jsonb then
    raise exception 'Legacy Test payout recovery listed the exact Live Stripe account';
  end if;
  perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
    v_paid_event, v_digest, v_paid, v_account, v_paid_object, 'paid', v_gross, 'USD', v_paid_at),
    '23505', 'creator_wallet_live_payout_event_mismatch');
  perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
    v_paid_event, v_digest, v_paid, v_test_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at),
    '23505', 'creator_wallet_live_payout_event_mismatch');
  perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
    v_paid_event, v_digest, v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at - interval '1 minute'),
    '23505', 'creator_wallet_live_payout_event_mismatch');
  v_value := public.apply_verified_creator_wallet_live_payout_event(v_paid_event, v_digest,
    v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at);
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'false' then
    raise exception 'Verified payout.paid did not settle the exact Live withdrawal';
  end if;
  v_value := public.apply_verified_creator_wallet_live_payout_event(v_paid_event, v_digest,
    v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at);
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'true' then
    raise exception 'Exact provider event did not replay as an idempotent duplicate';
  end if;
  v_value := public.apply_verified_creator_wallet_live_payout_event('evt_LocalLivePayoutPaidAlias', repeat('b', 64),
    v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at + interval '1 second');
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'true' then
    raise exception 'A second provider event object for the same paid payout caused a new settlement';
  end if;
  perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
    v_paid_event, repeat('c', 64), v_paid, v_account, v_paid_object, 'paid', v_net, 'USD', v_paid_at),
    '23505', 'creator_wallet_live_payout_event_conflict');
  reset role;

  update cosign_private.creator_wallet_live_payout_policy set enabled = true where singleton;
  set local role service_role;
  v_work := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_work->>'lease_id')::uuid;
  if v_work->>'withdrawal_id' is distinct from v_failed::text or v_lease is null
    or public.authorize_creator_wallet_live_payout_step(v_failed, v_lease, 'transfer') is distinct from true
    or public.record_creator_wallet_live_transfer(v_failed, v_lease, v_account, v_failed_transfer, v_net, 'USD') is distinct from true
    or public.authorize_creator_wallet_live_payout_step(v_failed, v_lease, 'payout') is distinct from true
    or public.record_creator_wallet_live_payout(v_failed, v_lease, v_account, v_failed_object, v_net, 'USD') is distinct from true then
    raise exception 'The next held withdrawal did not advance after the prior payout settled';
  end if;
  v_failed_at := clock_timestamp();
  begin
    v_value := public.apply_verified_creator_wallet_live_payout_event('evt_LocalLivePayoutCanceled', repeat('e', 64),
      v_failed, v_account, v_failed_object, 'canceled', v_net, 'USD', v_failed_at);
    if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'false' then
      raise exception 'A signed payout cancellation did not preserve a failed review hold';
    end if;
    v_value := public.apply_verified_creator_wallet_live_payout_event('evt_LocalLivePayoutCanceled', repeat('e', 64),
      v_failed, v_account, v_failed_object, 'canceled', v_net, 'USD', v_failed_at);
    if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'true' then
      raise exception 'An exact signed cancellation did not replay safely';
    end if;
    perform pg_temp.expect_live_payout_denied(format('select public.apply_verified_creator_wallet_live_payout_event(%L,%L,%L,%L,%L,%L,%s,%L,%L)',
      'evt_LocalLivePayoutCanceled', repeat('e', 64), v_failed, v_account, v_failed_object, 'failed', v_net, 'USD', v_failed_at),
      '23505', 'creator_wallet_live_payout_event_conflict');
    reset role;
    if not exists (select from cosign_private.creator_wallet_live_payout_events where withdrawal_id = v_failed
        and provider_event_id = 'evt_LocalLivePayoutCanceled' and event_status = 'canceled')
      or not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_failed
        and status = 'requested' and payout_state = 'failed')
      or exists (select from cosign_private.creator_wallet_ledger_entries
        where source_key = 'creator_withdrawal_paid:' || v_failed::text) then
      raise exception 'Cancellation lost exact signed evidence, released a hold, or moved wallet funds';
    end if;
    raise exception 'Roll back signed cancellation to exercise failure separately' using errcode = 'P5073';
  exception when sqlstate 'P5073' then null;
  end;
  v_value := public.apply_verified_creator_wallet_live_payout_event(v_failed_event, repeat('d', 64),
    v_failed, v_account, v_failed_object, 'failed', v_net, 'USD', v_failed_at);
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'false' then
    raise exception 'Signed failed payout did not preserve a terminal review state';
  end if;
  v_value := public.apply_verified_creator_wallet_live_payout_event(v_failed_event, repeat('d', 64),
    v_failed, v_account, v_failed_object, 'failed', v_net, 'USD', v_failed_at);
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'true' then
    raise exception 'Signed failure retry did not acknowledge the same retained hold';
  end if;
  v_work := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_work->>'lease_id')::uuid;
  if v_work->>'withdrawal_id' is distinct from v_aged::text or v_lease is null
    or v_work->>'owner_user_id' is distinct from v_aged_owner::text
    or v_work->>'connected_account_id' is distinct from v_aged_account
    or public.authorize_creator_wallet_live_payout_step(v_aged, v_lease, 'transfer') is distinct from true then
    raise exception 'Failed payout either blocked an unrelated account or allowed its own sibling payout';
  end if;
  reset role;
  if not exists (select from cosign_private.creator_wallet_live_payout_execution where withdrawal_id = v_aged
    and transfer_started_at is not null and stripe_transfer_id is null) then
    raise exception 'First provider authorization did not retain a durable idempotency boundary';
  end if;
  update cosign_private.creator_wallet_live_payout_execution
    set lease_expires_at = clock_timestamp() - interval '1 second', next_check_at = clock_timestamp() - interval '1 second'
    where withdrawal_id = v_aged returning transfer_started_at into strict v_transfer_started_at;
  v_previous_lease := v_lease;
  set local role service_role;
  v_work := public.claim_creator_wallet_live_payout_work();
  v_lease := (v_work->>'lease_id')::uuid;
  if v_work->>'withdrawal_id' is distinct from v_aged::text or v_lease is null or v_lease = v_previous_lease
    or (v_work->>'transfer_authorized_at')::timestamptz is distinct from v_transfer_started_at
    or v_work->>'payout_authorized_at' is not null then
    raise exception 'A replacement lease did not preserve the authorized transfer timestamp';
  end if;
  reset role;
  update cosign_private.creator_wallet_live_payout_execution set transfer_started_at = clock_timestamp() - interval '21 hours'
    where withdrawal_id = v_aged;
  set local role service_role;
  if public.authorize_creator_wallet_live_payout_step(v_aged, v_lease, 'transfer') is distinct from false then
    raise exception 'An expired Stripe transfer idempotency key could authorize new provider money';
  end if;
  v_value := public.apply_verified_creator_wallet_live_payout_event('evt_LocalLivePayoutLaterContradiction', repeat('f', 64),
    v_paid, v_account, v_paid_object, 'failed', v_net, 'USD', v_paid_at + interval '2 seconds');
  if v_value->>'accepted' is distinct from 'true' or v_value->>'duplicate' is distinct from 'false'
    or public.claim_creator_wallet_live_payout_work() is not null then
    raise exception 'A contradictory paid event did not freeze that connected balance or allowed aged/failed work';
  end if;
  reset role;

  if (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_owner and currency_code = 'USD'
      and source_key = 'creator_withdrawal_paid:' || v_paid::text and amount_minor = -v_gross and entry_type = 'creator_withdrawal') <> 1
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries where owner_user_id = v_owner
      and currency_code = 'USD') is distinct from 3500::numeric
    or not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_paid
      and status = 'paid' and payout_state = 'paid' and paid_at is not null)
    or not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_failed
      and status = 'requested' and payout_state = 'failed' and provider_error_code = 'provider_rejected')
    or not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_sibling
      and status = 'requested' and payout_state = 'not_started')
    or not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_test
      and provider_mode = 'test' and status = 'requested' and payout_state = 'not_started')
    or not exists (select from cosign_private.creator_wallet_live_payout_execution where withdrawal_id = v_aged
      and state = 'processing' and needs_reconciliation and stripe_transfer_id is null)
    or not exists (select from cosign_private.creator_wallet_live_payout_execution where withdrawal_id = v_paid
      and state = 'paid' and needs_reconciliation)
    or (select count(*) from cosign_private.creator_wallet_live_payout_events) <> 4
    or array[(select count(*) from cosign_private.creator_wallet_ledger_entries) - 1,
      (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
      (select count(*) from cosign_private.creator_wallet_payout_provider_events),
      (select count(*) from cosign_private.notification_delivery_outbox)] is distinct from v_before_counts then
    raise exception 'Payout reconciliation did not debit gross once, preserve failed and sibling holds, or isolate Test and delivery';
  end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_value := public.get_my_creator_wallet_live_withdrawal_receipt(v_paid_request, null);
  if v_value->>'withdrawal_id' is distinct from v_paid::text or v_value->>'payout_state' is distinct from 'paid'
    or v_value->>'provider_mode' is distinct from 'live' or v_value->'requires_review' is distinct from 'true'::jsonb
    or v_value ? 'stripe_transfer_id' or v_value ? 'stripe_payout_id' or v_value ? 'connected_account_id'
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_failed_request, null)->>'payout_state' is distinct from 'failed'
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_failed_request, null)->'requires_review' is distinct from 'true'::jsonb
    or public.get_my_creator_wallet_withdrawal_receipt(v_paid_request, null) is not null then
    raise exception 'Owner public wallet history lost safe Live payout state or leaked provider pins to Test';
  end if;
  perform set_config('request.jwt.claim.sub', v_aged_owner::text, true);
  if public.get_my_creator_wallet_live_withdrawal_receipt(v_aged_request, null)->'requires_review' is distinct from 'true'::jsonb
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_paid_request, null) is not null
    or public.get_my_creator_wallet_live_withdrawal_receipt(null, v_failed) is not null then
    raise exception 'Expired replay lost its review state or exposed another owner’s payout';
  end if;
  reset role;
end;
$$;

rollback;
select 'stripe_live_creator_payout_execution PASS' as result;

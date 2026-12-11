-- Rollback-only signed payment and withdrawal facts. No payouts, deliveries,
-- live provider operations, or production settings are changed.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_live_withdrawal_denied(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Withdrawal unexpectedly passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

do $$
declare
  v_rpcs constant text[] := array[
    'public.quote_my_creator_wallet_live_withdrawal(bigint,text)',
    'public.request_my_creator_wallet_live_withdrawal(uuid,uuid)',
    'public.get_my_creator_wallet_live_withdrawal_receipt(uuid,uuid)',
    'public.get_my_creator_wallet_live_withdrawals()',
    'public.cancel_my_creator_wallet_live_withdrawal(uuid)'
  ];
  v_owner constant uuid := 'd9400000-0000-4000-8000-000000000001';
  v_other constant uuid := 'd9400000-0000-4000-8000-000000000002';
  v_incomplete constant uuid := 'd9400000-0000-4000-8000-000000000003';
  v_live_request_id constant uuid := 'd9410000-0000-4000-8000-000000000001';
  v_test_request_id constant uuid := 'd9410000-0000-4000-8000-000000000002';
  v_invalid_request_id constant uuid := 'd9410000-0000-4000-8000-000000000003';
  v_live_account constant text := 'acct_LocalLiveWithdrawal01';
  v_test_account constant text := 'acct_LocalTestWithdrawal01';
  v_other_account constant text := 'acct_LocalLiveWithdrawal02';
  v_policy constant text := 'installment-test-policy-v1';
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_rpc text;
  v_actor uuid;
  v_profile uuid;
  v_workspace uuid;
  v_brand uuid;
  v_deal record;
  v_checkout_quote uuid;
  v_capture_at timestamptz;
  v_result record;
  v_connect_id uuid;
  v_other_connect_id uuid;
  v_test_quote jsonb;
  v_initial_live_quote jsonb;
  v_live_quote jsonb;
  v_fresh_quote jsonb;
  v_test_request jsonb;
  v_live_request jsonb;
  v_live_withdrawal_id uuid;
  v_result_json jsonb;
  v_deletion_request_id uuid;
  v_freshness_deadline timestamptz;
  v_counters_before bigint[];
begin
  foreach v_rpc in array v_rpcs loop
    if not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('service_role', v_rpc, 'execute') then
      raise exception 'Live withdrawal RPC is not owner-authenticated only for %', v_rpc;
    end if;
  end loop;
  if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
      and tablename = 'creator_wallet_live_withdrawal_fee_schedules' and rowsecurity)
    or has_table_privilege('anon', 'cosign_private.creator_wallet_live_withdrawal_fee_schedules', 'select,insert,update,delete')
    or has_table_privilege('authenticated', 'cosign_private.creator_wallet_live_withdrawal_fee_schedules', 'select,insert,update,delete')
    or has_table_privilege('service_role', 'cosign_private.creator_wallet_live_withdrawal_fee_schedules', 'select,insert,update,delete')
    or exists (select from cosign_private.creator_wallet_live_withdrawal_fee_schedules)
    or exists (select from cosign_private.creator_wallet_withdrawal_quotes where provider_mode = 'live')
    or exists (select from cosign_private.creator_wallet_withdrawal_requests where provider_mode = 'live') then
    raise exception 'Live withdrawal migration leaked fee inputs or enabled or seeded Live reservations';
  end if;

  foreach v_actor in array array[v_owner, v_other, v_incomplete] loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_actor, 'payout-' || v_actor::text || '@example.test', now(), now(), now());
    insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
      values ('creator', 'payout_' || right(v_actor::text, 4), 'Disposable Live Withdrawal', v_actor,
        case when v_actor <> v_incomplete then now() end) returning id into strict v_profile;
    insert into public.creator_accounts (user_id, profile_id, onboarding_state)
      values (v_actor, v_profile, case when v_actor = v_incomplete then 'in_progress' else 'complete' end);
  end loop;
  insert into public.creator_social_connections (creator_user_id, platform, provider_account_id, display_handle,
    state, ownership_verified_at)
  values (v_owner, 'tiktok', 'local-live-withdrawal-tiktok', '@walletfixture', 'healthy', now()),
    (v_owner, 'instagram', 'local-live-withdrawal-ig', '@walletfixture', 'connected', now()),
    (v_other, 'tiktok', 'local-live-withdrawal-other-tiktok', '@otherwalletfixture', 'healthy', now()),
    (v_other, 'instagram', 'local-live-withdrawal-other-ig', '@otherwalletfixture', 'connected', now());
  insert into cosign_private.creator_stripe_test_connect_accounts (creator_user_id, stripe_account_id,
    creation_idempotency_key, details_submitted, payouts_enabled, transfers_active, last_checked_at)
  values (v_owner, v_test_account, 'cosign_test_connect_' || v_owner::text, true, true, true, clock_timestamp());
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_owner);
  if public.bind_creator_stripe_live_connect_account(v_owner, v_live_account, v_result.idempotency_key) is distinct from true
    or public.update_creator_stripe_live_connect_status(v_owner, v_live_account,
      true, true, true, 0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'The primary Creator did not obtain exact verified Live Connect';
  end if;
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_other);
  if public.bind_creator_stripe_live_connect_account(v_other, v_other_account, v_result.idempotency_key) is distinct from true
    or public.update_creator_stripe_live_connect_status(v_other, v_other_account,
      true, true, true, 0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'The second Creator did not obtain independent verified Live Connect';
  end if;
  reset role;
  select id into strict v_connect_id from cosign_private.creator_stripe_live_connect_accounts where creator_user_id = v_owner;
  select id into strict v_other_connect_id from cosign_private.creator_stripe_live_connect_accounts where creator_user_id = v_other;

  -- Credit five thousand minor units via real Brand/Creator signed evidence,
  -- the pinned Live checkout and its separate verified clearance.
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
  values ('USD', 290, 30, 'local-withdrawal-capture-fee', now() - interval '1 minute', now() + interval '1 day', true);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona_production', 'local-withdrawal-capture-verification', 'verified', now(), now())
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
    'pi_localWithdrawalCredit', 5206, 'USD', 'requires_payment_method', true, v_deal.obligation_id, 2, v_checkout_quote);
  v_capture_at := date_trunc('second', clock_timestamp());
  perform * from public.apply_verified_stripe_live_payment_succeeded_event(v_deal.obligation_id, v_checkout_quote,
    'pi_localWithdrawalCredit', 'ch_localWithdrawalCredit', 2, 'evt_localWithdrawalCredit', v_capture_at, 5206, 'USD', repeat('a', 64));
  select * into strict v_result from public.apply_verified_stripe_live_payment_clearance(v_checkout_quote,
    'ch_localWithdrawalCredit', 'txn_localWithdrawalCredit', 5206, 180, 5026, 'USD', v_capture_at, clock_timestamp(), repeat('b', 64));
  reset role;
  if v_result.funding_status is distinct from 'cleared' or v_result.duplicate
    or (select sum(amount_minor) from cosign_private.creator_wallet_ledger_entries
      where owner_user_id = v_owner and currency_code = 'USD') is distinct from 5000::numeric then
    raise exception 'The canonical signed payment did not credit the fixture wallet';
  end if;
  select array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
    (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
    (select count(*) from cosign_private.creator_wallet_payout_provider_events),
    (select count(*) from cosign_private.notification_delivery_outbox)] into v_counters_before;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', '', true);
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$, '28000');
  perform set_config('request.jwt.claim.sub', v_incomplete::text, true);
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$, '42501');
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'wallet_withdrawals_unavailable');
  reset role;
  insert into cosign_private.creator_wallet_live_withdrawal_fee_schedules (currency_code, minimum_amount_minor,
    stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until)
  values ('USD', 1500, 100, 30, 'local-live-withdrawal-fee', now() - interval '10 minutes', now() + interval '1 day');
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'wallet_withdrawals_unavailable');
  reset role;
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set quotes_enabled = true,
    valid_until = now() - interval '1 minute' where currency_code = 'USD';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'processor_fee_schedule_unverified');
  reset role;
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set valid_until = now() + interval '1 day' where currency_code = 'USD';
  update public.creator_social_connections set state = 'permission_limited' where creator_user_id = v_owner and platform = 'instagram';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'verified_social_accounts_required');
  reset role;
  update public.creator_social_connections set state = 'connected' where creator_user_id = v_owner and platform = 'instagram';
  update public.creator_social_connections set state = 'permission_limited' where creator_user_id = v_owner and platform = 'tiktok';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'verified_social_accounts_required');
  reset role;
  update public.creator_social_connections set state = 'healthy' where creator_user_id = v_owner and platform = 'tiktok';
  update cosign_private.creator_stripe_live_connect_accounts set review_pending = true where id = v_connect_id;
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'stripe_payout_account_not_verified');
  reset role;
  update cosign_private.creator_stripe_live_connect_accounts set review_pending = false, restricted = true where id = v_connect_id;
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'stripe_payout_account_not_verified');
  reset role;
  update cosign_private.creator_stripe_live_connect_accounts set restricted = false where id = v_connect_id;
  update cosign_private.creator_stripe_live_connect_accounts
    set last_checked_at = clock_timestamp() - interval '14 minutes' where id = v_connect_id
    returning last_checked_at + interval '15 minutes' into strict v_freshness_deadline;
  set local role authenticated;
  v_fresh_quote := public.quote_my_creator_wallet_live_withdrawal(2000, 'USD');
  if (v_fresh_quote->>'expires_at')::timestamptz > v_freshness_deadline then
    raise exception 'Live quote remained valid longer than its Connect verification';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  if public.update_creator_stripe_live_connect_status(v_owner, v_live_account,
    true, true, true, 0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'Could not refresh the expiry-bound fixture';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  update cosign_private.creator_wallet_withdrawal_policy set withdrawals_enabled = true where singleton;
  insert into cosign_private.creator_wallet_payout_fee_schedules
    (currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at)
  values ('USD', 100, 30, 'local-test-withdrawal-fee', now()) on conflict (currency_code) do update set
    stripe_fee_basis_points = excluded.stripe_fee_basis_points, stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor,
    schedule_reference = excluded.schedule_reference, verified_at = excluded.verified_at;

  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(1499,'USD')$q$,
    '22023', 'below_minimum_withdrawal');
  v_test_quote := public.quote_my_creator_wallet_withdrawal(3000, 'USD');
  v_initial_live_quote := public.quote_my_creator_wallet_live_withdrawal(3000, 'USD');
  if v_initial_live_quote->>'available_balance_minor' is distinct from '5000'
    or v_initial_live_quote->>'wallet_version' is distinct from v_test_quote->>'wallet_version' then
    raise exception 'Test and Live quote reads did not share the same cleared wallet and revision';
  end if;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_test_quote->>'quote_id', v_invalid_request_id), '22023', 'withdrawal_quote_unavailable');
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_withdrawal(%L,%L)',
    v_initial_live_quote->>'quote_id', v_invalid_request_id), '22023', 'withdrawal_quote_unavailable');
  v_test_request := public.request_my_creator_wallet_withdrawal((v_test_quote->>'quote_id')::uuid, v_test_request_id);
  if v_test_request->>'status' is distinct from 'requested' then
    raise exception 'The Test reservation could not claim its portion of the shared wallet';
  end if;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_initial_live_quote->>'quote_id', v_invalid_request_id), '40001', 'withdrawal_quote_stale');
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2001,'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  v_live_quote := public.quote_my_creator_wallet_live_withdrawal(2000, 'USD');
  if v_live_quote->>'provider_mode' is distinct from 'live' or v_live_quote->>'currency_code' is distinct from 'USD'
    or v_live_quote->>'amount_minor' is distinct from '2000' or v_live_quote->>'available_balance_minor' is distinct from '2000'
    or v_live_quote->>'minimum_amount_minor' is distinct from '1500' or v_live_quote->>'cosign_fee_minor' is distinct from '5'
    or v_live_quote->>'stripe_fee_minor' is distinct from '50' or v_live_quote->>'payout_amount_minor' is distinct from '1945'
    or v_live_quote ? 'stripe_account_id' or v_live_quote ? 'live_connect_account_id'
    or (v_live_quote->>'expires_at')::timestamptz <= clock_timestamp()
    or (v_live_quote->>'expires_at')::timestamptz > clock_timestamp() + interval '5 minutes' then
    raise exception 'Live quote returned wrong mode, wallet, fee split, privacy, or expiration';
  end if;
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_invalid_request_id), '22023', 'withdrawal_quote_unavailable');
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  reset role;
  if not exists (select from cosign_private.creator_wallet_withdrawal_quotes
    where quote_id = (v_live_quote->>'quote_id')::uuid and provider_mode = 'live' and live_connect_account_id = v_connect_id
      and live_stripe_fee_basis_points = 100 and live_stripe_fee_fixed_minor = 30 and consumed_at is null) then
    raise exception 'Live quote did not retain its exact private destination and fee-rate pins';
  end if;

  update public.creator_social_connections set state = 'permission_limited' where creator_user_id = v_owner and platform = 'tiktok';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_invalid_request_id), '55000', 'verified_social_accounts_required');
  reset role;
  update public.creator_social_connections set state = 'healthy' where creator_user_id = v_owner and platform = 'tiktok';
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set stripe_fee_basis_points = 120 where currency_code = 'USD';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_invalid_request_id), '40001', 'withdrawal_quote_stale');
  reset role;
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set stripe_fee_basis_points = 100,
    minimum_amount_minor = 2500 where currency_code = 'USD';
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_invalid_request_id), '40001', 'withdrawal_quote_stale');
  reset role;
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set minimum_amount_minor = 1500 where currency_code = 'USD';
  update cosign_private.creator_stripe_live_connect_accounts set last_checked_at = clock_timestamp() - interval '16 minutes'
    where id = v_connect_id;
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_invalid_request_id), '55000', 'stripe_payout_account_not_verified');
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  if public.update_creator_stripe_live_connect_status(v_owner, v_live_account,
    true, true, true, 0, false, false, clock_timestamp()) is distinct from true then
    raise exception 'Fresh verification could not restore the exact same Creator Connect identity';
  end if;
  reset role;
  if exists (select from cosign_private.creator_wallet_withdrawal_requests where request_id = v_invalid_request_id)
    or exists (select from cosign_private.creator_wallet_withdrawal_quotes where quote_id = (v_live_quote->>'quote_id')::uuid
      and consumed_at is not null) then
    raise exception 'Rejected withdrawal consumed its quote or reserved money';
  end if;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  v_live_request := public.request_my_creator_wallet_live_withdrawal((v_live_quote->>'quote_id')::uuid, v_live_request_id);
  v_live_withdrawal_id := (v_live_request->>'withdrawal_id')::uuid;
  if v_live_withdrawal_id is null or v_live_request->>'provider_mode' is distinct from 'live'
    or v_live_request->>'status' is distinct from 'requested' or v_live_request->>'payout_amount_minor' is distinct from '1945'
    or public.request_my_creator_wallet_live_withdrawal((v_live_quote->>'quote_id')::uuid, v_live_request_id)
      is distinct from v_live_request then
    raise exception 'Exact Live reservation and retry did not return the same requested payment';
  end if;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_initial_live_quote->>'quote_id', v_live_request_id), '23505', 'withdrawal_request_id_conflict');
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_live_request_id), '23505', 'withdrawal_request_id_conflict');
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_test_quote->>'quote_id', v_test_request_id), '23505', 'withdrawal_request_id_conflict');
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_withdrawal(1500,'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(1500,'USD')$q$,
    '22023', 'withdrawal_exceeds_available_balance');
  v_result_json := public.get_my_creator_wallet_live_withdrawal_receipt(v_live_request_id, null);
  if v_result_json->>'withdrawal_id' is distinct from v_live_withdrawal_id::text
    or v_result_json->>'provider_mode' is distinct from 'live'
    or v_result_json->>'payout_state' is distinct from 'not_started'
    or v_result_json ? 'stripe_account_id' or v_result_json ? 'live_connect_account_id'
    or public.get_my_creator_wallet_live_withdrawal_receipt(null, v_live_withdrawal_id) is distinct from v_result_json
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_test_request_id, null) is not null
    or public.get_my_creator_wallet_withdrawal_receipt(v_live_request_id, null) is not null
    or public.get_my_creator_wallet_live_withdrawals() is distinct from jsonb_build_array(v_result_json)
    or jsonb_array_length(public.get_my_creator_wallet_withdrawals()) <> 1
    or public.get_my_creator_wallet_withdrawals()->0->>'request_id' is distinct from v_test_request_id::text then
    raise exception 'Owner receipt and recent history leaked between Test and Live or exposed private Stripe data';
  end if;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.cancel_my_creator_wallet_withdrawal(%L)', v_live_request_id),
    '22023', 'withdrawal_request_unavailable');
  perform pg_temp.expect_live_withdrawal_denied(format('select public.cancel_my_creator_wallet_live_withdrawal(%L)', v_test_request_id),
    '22023', 'withdrawal_request_unavailable');
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  if public.get_my_creator_wallet_live_withdrawal_receipt(v_live_request_id, null) is not null
    or public.get_my_creator_wallet_live_withdrawal_receipt(null, v_live_withdrawal_id) is not null
    or public.get_my_creator_wallet_live_withdrawals() is distinct from '[]'::jsonb then
    raise exception 'Another verified Creator could read the first owner payout request';
  end if;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.cancel_my_creator_wallet_live_withdrawal(%L)', v_live_request_id),
    '22023', 'withdrawal_request_unavailable');
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_live_quote->>'quote_id', v_live_request_id), '23505', 'withdrawal_request_id_conflict');
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.begin_creator_wallet_withdrawal_payout(%L,%L,false)',
    v_owner, v_live_request_id), '55000', 'stripe_live_withdrawal_worker_required');
  reset role;
  if not exists (select from cosign_private.creator_wallet_withdrawal_requests where withdrawal_id = v_live_withdrawal_id
    and provider_mode = 'live' and payout_state = 'not_started' and payout_attempt = 0
    and stripe_transfer_id is null and stripe_payout_id is null) then
    raise exception 'The Test worker changed a Live withdrawal into a payout';
  end if;

  perform pg_temp.expect_live_withdrawal_denied(format($q$update cosign_private.creator_wallet_withdrawal_quotes
    set live_connect_account_id = %L where quote_id = %L$q$, v_other_connect_id, v_live_quote->>'quote_id'), '55000');
  perform pg_temp.expect_live_withdrawal_denied(format($q$update cosign_private.creator_wallet_withdrawal_requests
    set provider_mode = 'test' where withdrawal_id = %L$q$, v_live_withdrawal_id), '55000');
  update cosign_private.creator_stripe_live_connect_accounts set last_checked_at = clock_timestamp() - interval '16 minutes'
    where id = v_connect_id;
  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set quotes_enabled = false where currency_code = 'USD';
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  if public.request_my_creator_wallet_live_withdrawal((v_live_quote->>'quote_id')::uuid, v_live_request_id)
      is distinct from v_live_request
    or public.get_my_creator_wallet_live_withdrawal_receipt(v_live_request_id, null)->>'withdrawal_id'
      is distinct from v_live_withdrawal_id::text then
    raise exception 'Disabled policy or stale verification blocked readback of an exact existing reservation';
  end if;
  v_result_json := public.cancel_my_creator_wallet_live_withdrawal(v_live_request_id);
  if v_result_json->>'status' is distinct from 'cancelled' or v_result_json->>'provider_mode' is distinct from 'live'
    or v_result_json->>'withdrawal_id' is distinct from v_live_withdrawal_id::text
    or v_result_json->>'cancelled_at' is null
    or public.cancel_my_creator_wallet_live_withdrawal(v_live_request_id) is distinct from v_result_json then
    raise exception 'Existing Live reservation was not cancellable exactly once despite stale verification';
  end if;
  v_fresh_quote := public.quote_my_creator_wallet_withdrawal(2000, 'USD');
  if v_fresh_quote->>'available_balance_minor' is distinct from '2000' then
    raise exception 'Cancellation did not release only the held Live amount to the shared wallet';
  end if;
  reset role;

  update cosign_private.creator_wallet_live_withdrawal_fee_schedules set quotes_enabled = true where currency_code = 'USD';
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform public.update_creator_stripe_live_connect_status(v_owner, v_live_account,
    true, true, true, 0, false, false, clock_timestamp());
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  v_fresh_quote := public.quote_my_creator_wallet_live_withdrawal(2000, 'USD');
  reset role;
  insert into cosign_private.account_deletion_requests (request_id, owner_user_id, status)
    values (gen_random_uuid(), v_owner, 'requested') returning request_id into strict v_deletion_request_id;
  set local role authenticated;
  perform pg_temp.expect_live_withdrawal_denied(format('select public.request_my_creator_wallet_live_withdrawal(%L,%L)',
    v_fresh_quote->>'quote_id', v_invalid_request_id), '55000', 'account_deletion_in_progress');
  perform pg_temp.expect_live_withdrawal_denied($q$select public.quote_my_creator_wallet_live_withdrawal(2000,'USD')$q$,
    '55000', 'account_deletion_in_progress');
  reset role;

  if (select count(*) from cosign_private.creator_wallet_withdrawal_requests where owner_user_id = v_owner) <> 2
    or (select provider_mode from cosign_private.creator_wallet_withdrawal_requests where request_id = v_test_request_id)
      is distinct from 'test'
    or (select consumed_by_request_id from cosign_private.creator_wallet_withdrawal_quotes where quote_id = (v_live_quote->>'quote_id')::uuid)
      is distinct from v_live_request_id
    or exists (select from cosign_private.creator_wallet_withdrawal_quotes where quote_id = (v_fresh_quote->>'quote_id')::uuid
      and consumed_at is not null)
    or not exists (select from cosign_private.account_deletion_requests where request_id = v_deletion_request_id
      and owner_user_id = v_owner and status = 'requested')
    or array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
      (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
      (select count(*) from cosign_private.creator_wallet_payout_provider_events),
      (select count(*) from cosign_private.notification_delivery_outbox)] is distinct from v_counters_before then
    raise exception 'Live/Test reservations changed wallet ledger, provider movement, or outbound delivery';
  end if;
end;
$$;

rollback;
select 'stripe_live_withdrawal_reservation PASS' as result;

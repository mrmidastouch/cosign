-- Disposable, rollback-only setup and browser callbacks. No Stripe accounts,
-- payment operations, communications, or account deletions leave this database.
begin;

create function pg_temp.expect_connect_denied(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Connect operation passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

create function pg_temp.assert_connect_projection(p_projection jsonb, p_state text, p_due integer)
returns void language plpgsql as $$
begin
  if (select array_agg(key order by key) from jsonb_object_keys(p_projection) key)
      is distinct from array['currently_due_count','details_submitted','last_checked_at','payouts_enabled','state','transfers_active']
    or p_projection->>'state' is distinct from p_state
    or (p_projection->>'currently_due_count')::integer is distinct from p_due
    or jsonb_typeof(p_projection->'details_submitted') is distinct from 'boolean'
    or jsonb_typeof(p_projection->'payouts_enabled') is distinct from 'boolean'
    or jsonb_typeof(p_projection->'transfers_active') is distinct from 'boolean'
    or jsonb_typeof(p_projection->'last_checked_at') not in ('string', 'null') then
    raise exception 'Creator status lost its six coarse fields or wanted % with % due', p_state, p_due;
  end if;
end;
$$;

do $$
declare
  v_owner_rpc constant text := 'public.get_my_creator_stripe_live_connect_status()';
  v_service_rpcs constant text[] := array[
    'public.begin_creator_stripe_live_connect_setup(uuid)',
    'public.bind_creator_stripe_live_connect_account(uuid,text,text)',
    'public.get_creator_stripe_live_connect_material(uuid)',
    'public.update_creator_stripe_live_connect_status(uuid,text,boolean,boolean,boolean,integer,boolean,boolean,timestamptz)',
    'public.begin_creator_stripe_live_connect_handoff(uuid,text)',
    'public.consume_creator_stripe_live_connect_handoff(uuid,text)'
  ];
  v_first constant uuid := 'd9300000-0000-4000-8000-000000000001';
  v_second constant uuid := 'd9300000-0000-4000-8000-000000000002';
  v_aged constant uuid := 'd9300000-0000-4000-8000-000000000003';
  v_delayed constant uuid := 'd9300000-0000-4000-8000-000000000004';
  v_incomplete constant uuid := 'd9300000-0000-4000-8000-000000000005';
  v_outsider constant uuid := 'd9300000-0000-4000-8000-000000000006';
  v_first_account constant text := 'acct_LocalLiveCreator01';
  v_second_account constant text := 'acct_LocalLiveCreator02';
  v_aged_account constant text := 'acct_LocalLiveCreator03';
  v_delayed_account constant text := 'acct_LocalLiveCreator04';
  v_test_account constant text := 'acct_LocalTestCreator01';
  v_rpc text;
  v_table text;
  v_fixture record;
  v_profile uuid;
  v_first_start record;
  v_second_start record;
  v_aged_start record;
  v_delayed_start record;
  v_result record;
  v_case record;
  v_projection jsonb;
  v_first_handoff record;
  v_rotated record;
  v_replaced record;
  v_latest record;
  v_expired record;
  v_second_handoff record;
  v_check_at timestamptz;
  v_counters_before bigint[];
begin
  foreach v_rpc in array v_service_rpcs loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Connect service RPC privilege is not private for %', v_rpc;
    end if;
  end loop;
  if not has_function_privilege('authenticated', v_owner_rpc, 'execute')
    or has_function_privilege('anon', v_owner_rpc, 'execute')
    or has_function_privilege('service_role', v_owner_rpc, 'execute') then
    raise exception 'Creator Connect status is not owner-only';
  end if;
  foreach v_table in array array['creator_stripe_live_connect_accounts', 'creator_stripe_live_connect_handoffs',
    'stripe_connect_account_modes'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Connect provider data exposure in %', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.creator_stripe_live_connect_accounts)
    or exists (select from cosign_private.creator_stripe_live_connect_handoffs)
    or exists (select from cosign_private.stripe_connect_account_modes where mode = 'live')
    or exists (select from cosign_private.deal_payment_provider_adapters where provider_code = 'stripe_live') then
    raise exception 'Connect rollout prepopulated live accounts or payment configuration';
  end if;

  for v_fixture in select * from (values (v_first, 'one', 'complete'), (v_second, 'two', 'complete'),
    (v_aged, 'aged', 'complete'), (v_delayed, 'late', 'complete'), (v_incomplete, 'unfinished', 'in_progress'),
    (v_outsider, 'brand', null)) fixture(owner_id, suffix, onboarding) loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_fixture.owner_id, 'live-connect-' || v_fixture.suffix || '@example.test', now(), now(), now());
    if v_fixture.onboarding is null then
      insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
        values ('brand', 'live_connect_fixture_brand', 'Connect Test Brand', v_fixture.owner_id, now());
    else
      insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
        values ('creator', 'live_connect_fixture_' || v_fixture.suffix, 'Connect Test Creator ' || v_fixture.suffix,
          v_fixture.owner_id, case when v_fixture.onboarding = 'complete' then now() end)
        returning id into strict v_profile;
      insert into public.creator_accounts (user_id, profile_id, onboarding_state)
        values (v_fixture.owner_id, v_profile, v_fixture.onboarding);
    end if;
  end loop;
  insert into cosign_private.creator_stripe_test_connect_accounts (creator_user_id, stripe_account_id,
    creation_idempotency_key, details_submitted, payouts_enabled, transfers_active, last_checked_at)
  values (v_first, v_test_account, 'cosign_test_connect_' || v_first::text, true, true, true, now());
  select array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
    (select count(*) from cosign_private.creator_wallet_withdrawal_requests),
    (select count(*) from cosign_private.notification_delivery_outbox)] into v_counters_before;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_first::text, true);
  set local role authenticated;
  perform pg_temp.assert_connect_projection(public.get_my_creator_stripe_live_connect_status(), 'not_started', 0);
  if public.get_my_creator_stripe_test_connect_status()->>'state' is distinct from 'verified' then
    raise exception 'The separate Test provider account did not stay verified';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  perform pg_temp.expect_connect_denied('select public.get_my_creator_stripe_live_connect_status()', '28000');
  foreach v_profile in array array[v_incomplete, v_outsider] loop
    perform set_config('request.jwt.claim.sub', v_profile::text, true);
    perform pg_temp.expect_connect_denied('select public.get_my_creator_stripe_live_connect_status()', '42501');
  end loop;
  reset role;
  set local role service_role;
  -- SQL service membership without its trusted request claim is insufficient.
  perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_setup(%L)', v_first), '42501');
  perform set_config('request.jwt.claim.role', '', true);
  perform pg_temp.expect_connect_denied(format('select * from public.get_creator_stripe_live_connect_material(%L)', v_first), '42501');
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  foreach v_profile in array array[v_incomplete, v_outsider] loop
    perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_setup(%L)', v_profile), '42501');
  end loop;

  select * into strict v_first_start from public.begin_creator_stripe_live_connect_setup(v_first);
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_first);
  if v_result.stripe_account_id is not null or v_result.should_create is distinct from true
    or v_result.idempotency_key is distinct from v_first_start.idempotency_key
    or v_result.idempotency_key !~ '^cosign_live_connect_[0-9a-f-]{36}$'
    or v_result.creation_started_at is distinct from v_first_start.creation_started_at
    or exists (select from public.get_creator_stripe_live_connect_material(v_first)) then
    raise exception 'Unbound setup retry changed the reserved Stripe idempotency key or returned an account';
  end if;
  select * into strict v_second_start from public.begin_creator_stripe_live_connect_setup(v_second);
  select * into strict v_aged_start from public.begin_creator_stripe_live_connect_setup(v_aged);
  select * into strict v_delayed_start from public.begin_creator_stripe_live_connect_setup(v_delayed);
  if v_second_start.idempotency_key is not distinct from v_first_start.idempotency_key then
    raise exception 'Two owners share a Stripe creation key';
  end if;
  perform pg_temp.expect_connect_denied(format('select public.bind_creator_stripe_live_connect_account(%L,%L,%L)',
    v_first, v_first_account, v_second_start.idempotency_key), '23505');
  perform pg_temp.expect_connect_denied(format('select public.bind_creator_stripe_live_connect_account(%L,%L,%L)',
    v_first, v_test_account, v_first_start.idempotency_key), '23505');
  if public.bind_creator_stripe_live_connect_account(v_first, v_first_account, v_first_start.idempotency_key) is distinct from true
    or public.bind_creator_stripe_live_connect_account(v_first, v_first_account, v_first_start.idempotency_key) is distinct from true then
    raise exception 'Exact started provider binding was lost on retry';
  end if;
  perform pg_temp.expect_connect_denied(format('select public.bind_creator_stripe_live_connect_account(%L,%L,%L)',
    v_second, v_first_account, v_second_start.idempotency_key), '23505');
  perform pg_temp.expect_connect_denied(format('select public.bind_creator_stripe_live_connect_account(%L,%L,%L)',
    v_first, v_second_account, v_first_start.idempotency_key), '23505');
  if public.bind_creator_stripe_live_connect_account(v_second, v_second_account, v_second_start.idempotency_key) is distinct from true then
    raise exception 'Could not bind independent second Creator';
  end if;
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_first);
  if v_result.stripe_account_id is distinct from v_first_account or v_result.should_create is distinct from false
    or v_result.idempotency_key is distinct from v_first_start.idempotency_key
    or v_result.creation_started_at is distinct from v_first_start.creation_started_at then
    raise exception 'Existing Stripe Live binding allowed another provider account creation';
  end if;
  select material.* into strict v_result from public.get_creator_stripe_live_connect_material(v_second) material;
  if v_result.stripe_account_id is distinct from v_second_account
    or v_result.idempotency_key is distinct from v_second_start.idempotency_key then
    raise exception 'Material RPC crossed Creator/provider identities';
  end if;
  select * into strict v_result from public.begin_creator_stripe_test_connect_setup(v_second);
  perform pg_temp.expect_connect_denied(format('select public.bind_creator_stripe_test_connect_account(%L,%L,%L)',
    v_second, v_first_account, v_result.idempotency_key), '23505', 'stripe_connect_account_conflict');
  reset role;

  update cosign_private.creator_stripe_live_connect_accounts set creation_started_at = clock_timestamp() - interval '20 hours'
    where creator_user_id = v_aged;
  set local role service_role;
  perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_setup(%L)', v_aged),
    '55000', 'stripe_connect_needs_reconciliation');
  if public.bind_creator_stripe_live_connect_account(v_aged, v_aged_account, v_aged_start.idempotency_key) is distinct from true then
    raise exception 'The existing key did not admit a delayed known provider result after the creation cutoff';
  end if;
  select * into strict v_result from public.begin_creator_stripe_live_connect_setup(v_aged);
  if v_result.stripe_account_id is distinct from v_aged_account or v_result.should_create is distinct from false
    or v_result.idempotency_key is distinct from v_aged_start.idempotency_key then
    raise exception 'An aged, reconciled provider account permitted fresh creation';
  end if;
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_first::text, true);
  set local role authenticated;
  perform pg_temp.assert_connect_projection(public.get_my_creator_stripe_live_connect_status(), 'setup_started', 0);
  reset role;

  v_check_at := clock_timestamp() - interval '1 second';
  for v_case in select * from (values
    (1, false, false, false, 0, false, false, 'setup_started'),
    (2, true,  false, false, 3, false, false, 'action_required'),
    (3, true,  true,  true,  0, false, true,  'action_required'),
    (4, true,  true,  true,  0, true,  true,  'under_review'),
    (5, true,  true,  false, 0, false, false, 'under_review'),
    (6, true,  true,  true,  0, false, false, 'verified')
  ) fixture(step, details, payouts, transfers, due_count, pending, restricted, state) order by step loop
    perform set_config('request.jwt.claim.role', '', true);
    set local role service_role;
    if public.update_creator_stripe_live_connect_status(v_first, v_first_account, v_case.details,
      v_case.payouts, v_case.transfers, v_case.due_count, v_case.pending, v_case.restricted,
      v_check_at + interval '1 millisecond' * v_case.step) is distinct from true then
      raise exception 'A fresh exact status failed for %', v_case.state;
    end if;
    reset role;
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    perform set_config('request.jwt.claim.sub', v_first::text, true);
    set local role authenticated;
    v_projection := public.get_my_creator_stripe_live_connect_status();
    perform pg_temp.assert_connect_projection(v_projection, v_case.state, v_case.due_count);
    if (v_projection->>'details_submitted')::boolean is distinct from v_case.details
      or (v_projection->>'payouts_enabled')::boolean is distinct from v_case.payouts
      or (v_projection->>'transfers_active')::boolean is distinct from v_case.transfers
      or (v_projection->>'last_checked_at')::timestamptz is distinct from v_check_at + interval '1 millisecond' * v_case.step then
      raise exception 'Coarse verification did not reflect checked Stripe flags and timestamp';
    end if;
    reset role;
  end loop;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  if public.update_creator_stripe_live_connect_status(v_first, v_second_account, false, false,
      false, 0, false, false, clock_timestamp()) is distinct from false
    or public.update_creator_stripe_live_connect_status(v_second, v_first_account, false, false,
      false, 0, false, false, clock_timestamp()) is distinct from false
    or public.update_creator_stripe_live_connect_status(v_first, v_first_account, false, false,
      false, 0, false, false, v_check_at) is distinct from false
    or public.update_creator_stripe_live_connect_status(v_first, v_first_account, false, false,
      false, 0, false, false, v_check_at + interval '6 milliseconds') is distinct from false then
    raise exception 'An unrelated account or non-newer check overwrote exact verification';
  end if;
  for v_case in select * from (values
    (501, clock_timestamp()), (-1, clock_timestamp()), (0, clock_timestamp() - interval '6 minutes'),
    (0, clock_timestamp() + interval '11 seconds'), (0, 'infinity'::timestamptz)
  ) fixture(due_count, checked_at) loop
    perform pg_temp.expect_connect_denied(format('select public.update_creator_stripe_live_connect_status(%L,%L,true,true,true,%s,false,false,%L)',
      v_first, v_first_account, v_case.due_count, v_case.checked_at), '22023', 'invalid_stripe_connect_status');
  end loop;
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  if public.get_my_creator_stripe_live_connect_status() is distinct from v_projection then
    raise exception 'Invalid or stale verification changed the exact projected status';
  end if;
  perform set_config('request.jwt.claim.sub', v_second::text, true);
  perform pg_temp.assert_connect_projection(public.get_my_creator_stripe_live_connect_status(), 'setup_started', 0);
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_handoff(%L,%L)',
    v_first, v_second_account), '55000', 'stripe_connect_account_conflict');
  select * into strict v_first_handoff from public.begin_creator_stripe_live_connect_handoff(v_first, v_first_account);
  select * into strict v_second_handoff from public.begin_creator_stripe_live_connect_handoff(v_second, v_second_account);
  if v_first_handoff.handoff_id is null or v_first_handoff.refresh_token is null or v_first_handoff.return_token is null
    or v_first_handoff.refresh_token is not distinct from v_first_handoff.return_token
    or v_first_handoff.refresh_token is not distinct from v_second_handoff.refresh_token
    or v_first_handoff.expires_at not between clock_timestamp() + interval '29 minutes' and clock_timestamp() + interval '31 minutes'
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.refresh_token, 'return'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.return_token, 'refresh'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.refresh_token, 'anything'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(gen_random_uuid(), 'return')) then
    raise exception 'Fresh handoff had wrong identity, token purpose, or expiration';
  end if;
  reset role;
  if not exists (select from cosign_private.creator_stripe_live_connect_handoffs handoff
    join cosign_private.creator_stripe_live_connect_accounts account on account.id = handoff.connect_account_id
    where account.creator_user_id = v_first and handoff.handoff_id = v_first_handoff.handoff_id
      and handoff.refresh_token_sha256 = sha256(convert_to(v_first_handoff.refresh_token::text, 'UTF8'))
      and handoff.return_token_sha256 = sha256(convert_to(v_first_handoff.return_token::text, 'UTF8'))
      and position(v_first_handoff.refresh_token::text in to_jsonb(handoff)::text) = 0
      and position(v_first_handoff.return_token::text in to_jsonb(handoff)::text) = 0) then
    raise exception 'The private handoff did not persist only independently hashed states';
  end if;
  set local role service_role;
  select * into strict v_rotated from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.refresh_token, 'refresh');
  if v_rotated.creator_user_id is distinct from v_first or v_rotated.stripe_account_id is distinct from v_first_account
    or v_rotated.idempotency_key is distinct from v_first_start.idempotency_key
    or v_rotated.handoff_id is distinct from v_first_handoff.handoff_id
    or v_rotated.expires_at is distinct from v_first_handoff.expires_at
    or v_rotated.refresh_token is null or v_rotated.return_token is null
    or v_rotated.refresh_token is not distinct from v_first_handoff.refresh_token
    or v_rotated.return_token is not distinct from v_first_handoff.return_token
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.refresh_token, 'refresh'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_first_handoff.return_token, 'return')) then
    raise exception 'Refresh did not replace both single-use states within the original handoff lifetime';
  end if;
  select * into strict v_result from public.consume_creator_stripe_live_connect_handoff(v_rotated.return_token, 'return');
  if v_result.creator_user_id is distinct from v_first or v_result.stripe_account_id is distinct from v_first_account
    or v_result.handoff_id is distinct from v_rotated.handoff_id
    or v_result.refresh_token is not null or v_result.return_token is not null
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_rotated.return_token, 'return'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_rotated.refresh_token, 'refresh')) then
    raise exception 'Return did not terminate both states of the exact Creator handoff';
  end if;
  select * into strict v_replaced from public.begin_creator_stripe_live_connect_handoff(v_first, v_first_account);
  select * into strict v_latest from public.begin_creator_stripe_live_connect_handoff(v_first, v_first_account);
  if v_latest.handoff_id is not distinct from v_replaced.handoff_id
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_replaced.return_token, 'return'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_replaced.refresh_token, 'refresh')) then
    raise exception 'Fresh authorized handoff did not retire the previous browser session';
  end if;
  select * into strict v_result from public.consume_creator_stripe_live_connect_handoff(v_latest.return_token, 'return');
  if v_result.handoff_id is distinct from v_latest.handoff_id then
    raise exception 'Fresh browser completion did not match the replacement handoff';
  end if;
  select * into strict v_expired from public.begin_creator_stripe_live_connect_handoff(v_first, v_first_account);
  reset role;
  update cosign_private.creator_stripe_live_connect_handoffs set expires_at = clock_timestamp() - interval '1 second'
    where handoff_id = v_expired.handoff_id;
  set local role service_role;
  if exists (select from public.consume_creator_stripe_live_connect_handoff(v_expired.refresh_token, 'refresh'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_expired.return_token, 'return')) then
    raise exception 'Expired refresh or return claimed the browser handoff';
  end if;
  reset role;

  insert into cosign_private.account_deletion_requests (request_id, owner_user_id, status)
    values (gen_random_uuid(), v_delayed, 'requested');
  insert into cosign_private.account_deletion_requests (request_id, owner_user_id, status,
    requested_at, confirmed_at, scheduled_at, cancellation_deadline_at, cancellation_policy_version, cancellation_days)
    values (gen_random_uuid(), v_second, 'scheduled', now(), now(), now() + interval '1 day',
      now() + interval '1 day', 'local-connect-deletion-fixture', 1);
  set local role service_role;
  if public.bind_creator_stripe_live_connect_account(v_delayed, v_delayed_account, v_delayed_start.idempotency_key) is distinct from true then
    raise exception 'A pending deletion lost the provider reference of an already-started setup';
  end if;
  foreach v_profile in array array[v_delayed, v_second] loop
    perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_setup(%L)', v_profile), '42501');
    perform pg_temp.expect_connect_denied(format('select * from public.get_creator_stripe_live_connect_material(%L)', v_profile), '42501');
  end loop;
  perform pg_temp.expect_connect_denied(format('select * from public.begin_creator_stripe_live_connect_handoff(%L,%L)',
    v_delayed, v_delayed_account), '42501');
  perform pg_temp.expect_connect_denied(format('select public.update_creator_stripe_live_connect_status(%L,%L,true,true,true,0,false,false,%L)',
    v_second, v_second_account, clock_timestamp()), '42501');
  if exists (select from public.consume_creator_stripe_live_connect_handoff(v_second_handoff.refresh_token, 'refresh'))
    or exists (select from public.consume_creator_stripe_live_connect_handoff(v_second_handoff.return_token, 'return')) then
    raise exception 'A pending deletion did not disable a previously issued browser handoff';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_second::text, true);
  set local role authenticated;
  perform pg_temp.expect_connect_denied('select public.get_my_creator_stripe_live_connect_status()', '42501');
  reset role;
  if not exists (select from cosign_private.creator_stripe_live_connect_accounts
      where creator_user_id = v_delayed and stripe_account_id = v_delayed_account and last_checked_at is null)
    or (select count(*) from cosign_private.stripe_connect_account_modes
      where mode = 'live' and stripe_account_id in (v_first_account, v_second_account, v_aged_account, v_delayed_account)) <> 4
    or not exists (select from cosign_private.stripe_connect_account_modes
      where mode = 'test' and stripe_account_id = v_test_account)
    or exists (select from cosign_private.creator_stripe_live_connect_handoffs handoff
      where handoff.handoff_id in (v_second_handoff.handoff_id, v_expired.handoff_id) and handoff.completed_at is not null)
    or (select stripe_account_id from cosign_private.creator_stripe_test_connect_accounts where creator_user_id = v_first)
      is distinct from v_test_account
    or array[(select count(*) from cosign_private.creator_wallet_ledger_entries),
      (select count(*) from cosign_private.creator_wallet_withdrawal_requests),
      (select count(*) from cosign_private.notification_delivery_outbox)] is distinct from v_counters_before then
    raise exception 'Connect setup mutated payout ledger, Test binding, unclaimed handoffs, or delivery';
  end if;
end;
$$;

rollback;
select 'stripe_live_connect_onboarding PASS' as result;

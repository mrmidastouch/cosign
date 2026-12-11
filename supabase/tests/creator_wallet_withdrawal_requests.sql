-- Disposable-only withdrawal request regression. It uses synthetic accounts
-- and fee schedules and rolls everything back; it never calls Stripe.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_wallet_withdrawal_requests'::regclass)
      or has_table_privilege('authenticated',
        'cosign_private.creator_wallet_withdrawal_requests', 'select')
      or has_table_privilege('service_role',
        'cosign_private.creator_wallet_withdrawal_requests', 'select')
      or not has_function_privilege('authenticated',
        'public.quote_my_creator_wallet_withdrawal(bigint,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.request_my_creator_wallet_withdrawal(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.cancel_my_creator_wallet_withdrawal(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_creator_wallet_withdrawals()', 'execute')
      or has_function_privilege('anon',
        'public.quote_my_creator_wallet_withdrawal(bigint,text)', 'execute') then
    raise exception 'Creator withdrawal storage or RPC grants are not private';
  end if;
  if (select withdrawals_enabled from cosign_private.creator_wallet_withdrawal_policy
      where singleton) then
    raise exception 'Creator withdrawals must default off';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at)
values
  ('97000000-0000-4000-8000-000000000001', 'withdrawal-owner@example.test', now(), now()),
  ('97000000-0000-4000-8000-000000000002', 'withdrawal-other@example.test', now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values
  ('97100000-0000-4000-8000-000000000001', 'creator', 'withdrawal_owner', 'Withdrawal Owner',
    '97000000-0000-4000-8000-000000000001', now()),
  ('97100000-0000-4000-8000-000000000002', 'creator', 'withdrawal_other', 'Withdrawal Other',
    '97000000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('97000000-0000-4000-8000-000000000001', '97100000-0000-4000-8000-000000000001', 'complete'),
  ('97000000-0000-4000-8000-000000000002', '97100000-0000-4000-8000-000000000002', 'complete');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('97200000-0000-4000-8000-000000000001', '97000000-0000-4000-8000-000000000001',
    'tiktok', 'test-tiktok-owner', '@withdrawalowner', 'healthy', now()),
  ('97200000-0000-4000-8000-000000000002', '97000000-0000-4000-8000-000000000001',
    'instagram', 'test-instagram-owner', '@withdrawalowner', 'connected', now());
insert into cosign_private.creator_stripe_test_connect_accounts (
  creator_user_id, stripe_account_id, creation_idempotency_key,
  details_submitted, payouts_enabled, transfers_active, currently_due_count,
  last_checked_at
) values (
  '97000000-0000-4000-8000-000000000001', 'acct_TestWithdrawalOwner',
  'cosign_test_connect_97000000-0000-4000-8000-000000000001',
  true, true, true, 0, now()
);
insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key
) values (
  '97000000-0000-4000-8000-000000000001', 'USD', 25000,
  'adjustment', 'wallet_withdrawal_fixture_credit_001'
);

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '97000000-0000-4000-8000-000000000001', true);
set local role authenticated;

\if :{?web_withdrawal_preview_checks}
do $$
begin
  if public.get_my_creator_wallet_withdrawal_preview() is distinct from
    '{"blocker":"wallet_withdrawals_unavailable","currencies":[]}'::jsonb then
    raise exception 'paused wallet was exposed as ready';
  end if;
end;
$$;
\endif

do $$
begin
  begin
    perform public.quote_my_creator_wallet_withdrawal(10000, 'USD');
    raise exception 'default-off withdrawal policy returned a quote';
  exception when sqlstate '55000' then
    if sqlerrm <> 'wallet_withdrawals_unavailable' then raise; end if;
  end;
end;
$$;

reset role;
update cosign_private.creator_wallet_withdrawal_policy
  set withdrawals_enabled = true
  where singleton;
insert into cosign_private.creator_wallet_payout_fee_schedules (
  currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor,
  schedule_reference, verified_at
) values ('USD', 100, 30, 'disposable-test-fee-schedule', now())
on conflict (currency_code) do update set stripe_fee_basis_points=excluded.stripe_fee_basis_points,
  stripe_fee_fixed_minor=excluded.stripe_fee_fixed_minor, schedule_reference=excluded.schedule_reference,
  verified_at=excluded.verified_at;
set local role authenticated;

do $$
declare
  v_quote jsonb;
  v_request jsonb;
  v_retry jsonb;
  v_stale_quote jsonb;
begin
  v_quote := public.quote_my_creator_wallet_withdrawal(10000, 'USD');
  if (v_quote ->> 'amount_minor')::bigint <> 10000
      or (v_quote ->> 'cosign_fee_minor')::bigint <> 25
      or (v_quote ->> 'stripe_fee_minor')::bigint <> 130
      or (v_quote ->> 'payout_amount_minor')::bigint <> 9845
      or (v_quote ->> 'available_balance_minor')::bigint <> 25000
      or (v_quote ->> 'wallet_version')::bigint <> 1 then
    raise exception 'server quote did not preserve the configured fee snapshot';
  end if;
  v_request := public.request_my_creator_wallet_withdrawal(
    (v_quote ->> 'quote_id')::uuid,
    '97300000-0000-4000-8000-000000000001'
  );
  v_retry := public.request_my_creator_wallet_withdrawal(
    (v_quote ->> 'quote_id')::uuid,
    '97300000-0000-4000-8000-000000000001'
  );
  if v_request ->> 'status' <> 'requested'
      or v_request ->> 'withdrawal_id' <> v_retry ->> 'withdrawal_id'
      or v_request ->> 'payout_amount_minor' <> '9845'
      or jsonb_array_length(public.get_my_creator_wallet_withdrawals()) <> 1 then
    raise exception 'withdrawal request was not reserved and idempotently retrievable';
  end if;
  perform pg_catalog.set_config(
    'cosign.test.withdrawal_original_quote_id', v_quote ->> 'quote_id', true
  );
  begin
    perform public.request_my_creator_wallet_withdrawal(
      '97300000-0000-4000-8000-000000000099',
      '97300000-0000-4000-8000-000000000001'
    );
    raise exception 'an existing request ID was rebound to another quote';
  exception when unique_violation then
    if sqlerrm <> 'withdrawal_request_id_conflict' then raise; end if;
  end;
  begin
    perform public.quote_my_creator_wallet_withdrawal(16000, 'USD');
    raise exception 'quote exceeded unreserved wallet balance';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_exceeds_available_balance' then raise; end if;
  end;
  v_stale_quote := public.quote_my_creator_wallet_withdrawal(5000, 'USD');
  perform pg_catalog.set_config(
    'cosign.test.withdrawal_stale_quote_id', v_stale_quote ->> 'quote_id', true
  );
end;
$$;

reset role;
insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key
) values (
  '97000000-0000-4000-8000-000000000001', 'USD', 100,
  'adjustment', 'wallet_withdrawal_fixture_credit_002'
);
set local role authenticated;

do $$
declare
  v_quote jsonb;
  v_cancelled jsonb;
  v_new_request jsonb;
begin
  begin
    perform public.request_my_creator_wallet_withdrawal(
      current_setting('cosign.test.withdrawal_stale_quote_id')::uuid,
      '97300000-0000-4000-8000-000000000002'
    );
    raise exception 'wallet changed after quote but stale quote was accepted';
  exception when sqlstate '40001' then
    if sqlerrm <> 'withdrawal_quote_stale' then raise; end if;
  end;

  v_cancelled := public.cancel_my_creator_wallet_withdrawal(
    '97300000-0000-4000-8000-000000000001'
  );
  if v_cancelled ->> 'status' <> 'cancelled'
      or v_cancelled ->> 'cancelled_at' is null then
    raise exception 'Creator could not cancel a request before processing began';
  end if;

  v_quote := public.quote_my_creator_wallet_withdrawal(24000, 'USD');
  v_new_request := public.request_my_creator_wallet_withdrawal(
    (v_quote ->> 'quote_id')::uuid,
    '97300000-0000-4000-8000-000000000003'
  );
  if v_new_request ->> 'status' <> 'requested'
      or (v_quote ->> 'available_balance_minor')::bigint <> 25100 then
    raise exception 'cancelled reservation did not release the wallet amount';
  end if;
end;
$$;

\if :{?wallet_receipt_v2_checks}
reset role;

do $$
begin
  if not has_function_privilege('authenticated',
        'public.get_my_creator_wallet_withdrawal_receipt(uuid,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.get_my_creator_wallet_withdrawal_receipt(uuid,uuid)', 'execute')
      or has_function_privilege('service_role',
        'public.get_my_creator_wallet_withdrawal_receipt(uuid,uuid)', 'execute') then
    raise exception 'Creator withdrawal receipt grants are not owner-authenticated only';
  end if;
end;
$$;

-- Synthetic recent history forces the paid receipt beyond the list's 20-row
-- window. The provider identifiers below are disposable fixture values only.
create function pg_temp.withdrawal_receipt_fixture_counts()
returns jsonb language sql stable security definer set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'quotes', (select count(*) from cosign_private.creator_wallet_withdrawal_quotes),
    'requests', (select count(*) from cosign_private.creator_wallet_withdrawal_requests),
    'attempts', (select count(*) from cosign_private.creator_wallet_withdrawal_payout_attempts),
    'provider_events', (select count(*) from cosign_private.creator_wallet_payout_provider_events)
  );
$$;
grant execute on function pg_temp.withdrawal_receipt_fixture_counts() to authenticated;

with fixtures as (
  select sample.i,
    ('97410000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid as quote_id,
    wallet.wallet_id, wallet.owner_user_id, wallet.revision,
    pg_catalog.clock_timestamp() + sample.i * interval '1 minute' as quoted_at
  from pg_catalog.generate_series(1, 21) as sample(i)
  join cosign_private.creator_wallet_accounts wallet
    on wallet.owner_user_id = '97000000-0000-4000-8000-000000000001'
   and wallet.currency_code = 'USD'
)
insert into cosign_private.creator_wallet_withdrawal_quotes (
  quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, wallet_revision,
  minimum_amount_minor, fee_schedule_reference, quoted_at, expires_at
)
select fixture.quote_id, fixture.wallet_id, fixture.owner_user_id, 'USD',
  10000, 25, 130, 9845, fixture.revision, 1500,
  'synthetic-receipt-v2', fixture.quoted_at, fixture.quoted_at + interval '5 minutes'
from fixtures fixture;

with fixtures as (
  select sample.i,
    ('97210000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid as withdrawal_id,
    ('97310000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid as request_id,
    ('97410000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid as quote_id,
    wallet.wallet_id, wallet.owner_user_id,
    pg_catalog.clock_timestamp() + sample.i * interval '1 minute' as requested_at
  from pg_catalog.generate_series(1, 21) as sample(i)
  join cosign_private.creator_wallet_accounts wallet
    on wallet.owner_user_id = '97000000-0000-4000-8000-000000000001'
   and wallet.currency_code = 'USD'
)
insert into cosign_private.creator_wallet_withdrawal_requests (
  withdrawal_id, request_id, quote_id, wallet_id, owner_user_id,
  currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor,
  payout_amount_minor, fee_schedule_reference, status, requested_at,
  cancelled_at, payout_state, payout_attempt, stripe_transfer_id,
  stripe_payout_id, provider_error_code, paid_at
)
select fixture.withdrawal_id, fixture.request_id, fixture.quote_id,
  fixture.wallet_id, fixture.owner_user_id, 'USD', 10000, 25, 130, 9845,
  'synthetic-receipt-v2',
  case when fixture.i = 1 then 'paid'
       when fixture.i >= 3 then 'cancelled' else 'requested' end,
  fixture.requested_at,
  case when fixture.i >= 3 then fixture.requested_at + interval '1 second' end,
  case when fixture.i = 1 then 'paid'
       when fixture.i = 2 then 'failed' else 'cancelled' end,
  case when fixture.i <= 2 then 1 else 0 end,
  case when fixture.i = 1 then 'tr_SyntheticReceipt' end,
  case when fixture.i = 1 then 'po_SyntheticReceipt' end,
  case when fixture.i = 2 then 'provider_unavailable' end,
  case when fixture.i = 1 then fixture.requested_at + interval '1 second' end
from fixtures fixture;

with wallet as (
  select wallet_id, owner_user_id, revision
  from cosign_private.creator_wallet_accounts
  where owner_user_id = '97000000-0000-4000-8000-000000000001'
    and currency_code = 'USD'
)
insert into cosign_private.creator_wallet_withdrawal_quotes (
  quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, wallet_revision,
  minimum_amount_minor, fee_schedule_reference, quoted_at, expires_at
)
select fixture.quote_id, wallet.wallet_id, wallet.owner_user_id, 'USD',
  10000, 25, 130, 9845,
  case when fixture.quote_id = '97420000-0000-4000-8000-000000000002'::uuid
    then wallet.revision - 1 else wallet.revision end,
  1500, 'synthetic-receipt-error-paths', fixture.quoted_at, fixture.expires_at
from wallet
cross join (values
  ('97420000-0000-4000-8000-000000000001'::uuid,
   pg_catalog.clock_timestamp() - interval '10 minutes',
   pg_catalog.clock_timestamp() - interval '5 minutes'),
  ('97420000-0000-4000-8000-000000000002'::uuid,
   pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp() + interval '5 minutes'),
  ('97420000-0000-4000-8000-000000000003'::uuid,
   pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp() + interval '5 minutes')
) as fixture(quote_id, quoted_at, expires_at);

set local role authenticated;
do $$
declare
  v_history jsonb;
  v_paid jsonb;
  v_paid_by_withdrawal jsonb;
  v_failed jsonb;
  v_failed_from_history jsonb;
  v_cancelled jsonb;
  v_retry jsonb;
  v_counts jsonb;
  v_other_owner_record jsonb;
begin
  v_counts := pg_temp.withdrawal_receipt_fixture_counts();
  v_retry := public.request_my_creator_wallet_withdrawal(
    current_setting('cosign.test.withdrawal_original_quote_id')::uuid,
    '97300000-0000-4000-8000-000000000001'
  );
  if v_retry ->> 'status' <> 'cancelled'
      or v_retry ->> 'request_id' <> '97300000-0000-4000-8000-000000000001' then
    raise exception 'serialized exact retry did not return the already-used cancelled request';
  end if;

  begin
    perform public.request_my_creator_wallet_withdrawal(
      '97420000-0000-4000-8000-000000000099',
      '97320000-0000-4000-8000-000000000001'
    );
    raise exception 'missing quote was accepted';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_quote_unavailable' then raise; end if;
  end;
  begin
    perform public.request_my_creator_wallet_withdrawal(
      '97420000-0000-4000-8000-000000000001',
      '97320000-0000-4000-8000-000000000002'
    );
    raise exception 'expired quote was accepted';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_quote_expired' then raise; end if;
  end;
  begin
    perform public.request_my_creator_wallet_withdrawal(
      current_setting('cosign.test.withdrawal_original_quote_id')::uuid,
      '97320000-0000-4000-8000-000000000003'
    );
    raise exception 'consumed quote with a new request ID was accepted';
  exception when unique_violation then
    if sqlerrm <> 'withdrawal_quote_already_used' then raise; end if;
  end;
  begin
    perform public.request_my_creator_wallet_withdrawal(
      '97420000-0000-4000-8000-000000000002',
      '97320000-0000-4000-8000-000000000004'
    );
    raise exception 'stale quote was accepted';
  exception when sqlstate '40001' then
    if sqlerrm <> 'withdrawal_quote_stale' then raise; end if;
  end;
  begin
    perform public.request_my_creator_wallet_withdrawal(
      '97420000-0000-4000-8000-000000000003',
      '97320000-0000-4000-8000-000000000005'
    );
    raise exception 'quote exceeding available balance was accepted';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_exceeds_available_balance' then raise; end if;
  end;

  v_history := public.get_my_creator_wallet_withdrawals();
  if pg_catalog.jsonb_array_length(v_history) <> 20
      or exists (
        select 1 from pg_catalog.jsonb_array_elements(v_history) item
        where item ->> 'request_id' = '97310000-0000-4000-8000-000000000001'
      ) then
    raise exception 'paid receipt fixture did not fall outside the recent 20-row history';
  end if;

  v_paid := public.get_my_creator_wallet_withdrawal_receipt(
    p_request_id => '97310000-0000-4000-8000-000000000001'
  );
  v_paid_by_withdrawal := public.get_my_creator_wallet_withdrawal_receipt(
    p_withdrawal_id => '97210000-0000-4000-8000-000000000001'
  );
  if v_paid is null
      or v_paid is distinct from v_paid_by_withdrawal
      or v_paid ->> 'quote_id' <> '97410000-0000-4000-8000-000000000001'
      or v_paid ->> 'status' <> 'paid'
      or v_paid ->> 'payout_state' <> 'paid'
      or v_paid ->> 'paid_at' is null
      or v_paid -> 'cancelled_at' is distinct from 'null'::jsonb
      or v_paid ->> 'amount_minor' <> '10000'
      or v_paid ->> 'cosign_fee_minor' <> '25'
      or v_paid ->> 'stripe_fee_minor' <> '130'
      or v_paid ->> 'payout_amount_minor' <> '9845'
      or (select count(*) from pg_catalog.jsonb_object_keys(v_paid)) <> 14
      or not (v_paid ?& array[
        'amount_minor', 'cancelled_at', 'cosign_fee_minor', 'currency_code',
        'paid_at', 'payout_amount_minor', 'payout_state', 'provider_error_code',
        'quote_id', 'requested_at', 'request_id', 'status', 'stripe_fee_minor',
        'withdrawal_id'
      ])
      or v_paid ?| array[
        'stripe_transfer_id', 'stripe_payout_id', 'connected_account_id',
        'provider_account_id'
      ] then
    raise exception 'exact older paid receipt did not match the safe settled DTO: record=%, by_withdrawal=%',
      v_paid, v_paid_by_withdrawal;
  end if;

  v_failed := public.get_my_creator_wallet_withdrawal_receipt(
    p_request_id => '97310000-0000-4000-8000-000000000002'
  );
  select item into v_failed_from_history
  from pg_catalog.jsonb_array_elements(v_history) item
  where item ->> 'request_id' = '97310000-0000-4000-8000-000000000002';
  if v_failed is null or v_failed is distinct from v_failed_from_history
      or v_failed ->> 'payout_state' <> 'failed'
      or v_failed ->> 'provider_error_code' <> 'provider_unavailable' then
    raise exception 'receipt projection did not match history for a failed payout state';
  end if;

  v_cancelled := public.get_my_creator_wallet_withdrawal_receipt(
    p_request_id => '97300000-0000-4000-8000-000000000001'
  );
  if v_cancelled ->> 'status' <> 'cancelled'
      or v_cancelled ->> 'payout_state' <> 'cancelled'
      or v_cancelled ->> 'cancelled_at' is null
      or v_cancelled -> 'paid_at' is distinct from 'null'::jsonb then
    raise exception 'receipt omitted the cancellation timestamp or coarse state';
  end if;

  if public.get_my_creator_wallet_withdrawal_receipt(
      p_request_id => '97310000-0000-4000-8000-000000000099'
    ) is not null
      or public.get_my_creator_wallet_withdrawal_receipt(
        p_withdrawal_id => '97210000-0000-4000-8000-000000000099'
      ) is not null then
    raise exception 'receipt returned a missing request or withdrawal ID';
  end if;

  perform pg_catalog.set_config(
    'request.jwt.claim.sub', '97000000-0000-4000-8000-000000000002', true
  );
  v_other_owner_record := public.get_my_creator_wallet_withdrawal_receipt(
    p_request_id => '97310000-0000-4000-8000-000000000001'
  );
  if v_other_owner_record is not null then
    raise exception 'another Creator read an owner withdrawal receipt';
  end if;

  if pg_temp.withdrawal_receipt_fixture_counts() is distinct from v_counts then
    raise exception 'withdrawal receipt read changed quote/request/provider history';
  end if;
end;
$$;
reset role;
\endif

set local role authenticated;

\if :{?web_withdrawal_preview_checks}
do $$
declare
  v_receipt jsonb;
  v_cancelled jsonb;
  v_readiness jsonb := public.get_my_creator_wallet_withdrawal_preview();
begin
  if v_readiness -> 'blocker' is distinct from 'null'::jsonb
      or not (v_readiness -> 'currencies' @> '[{"currency_code":"USD","minimum_amount_minor":1500}]'::jsonb) then
    raise exception 'withdrawal readiness did not expose the verified USD minimum';
  end if;
  v_receipt := public.get_my_creator_wallet_withdrawal_receipt(p_request_id=>'97300000-0000-4000-8000-000000000003');
  v_cancelled := public.get_my_creator_wallet_withdrawal_receipt(p_request_id=>'97300000-0000-4000-8000-000000000001');
  if v_receipt ->> 'payout_state' is distinct from 'not_started'
    or v_cancelled ->> 'payout_state' is distinct from 'cancelled'
    or v_cancelled ->> 'payout_amount_minor' is distinct from '9845'
    or v_receipt is distinct from public.get_my_creator_wallet_withdrawal_receipt(
      p_withdrawal_id=>(v_receipt ->> 'withdrawal_id')::uuid) then
    raise exception 'withdrawal receipt omitted exact states, fees, or row IDs';
  end if;
  perform set_config('cosign.test.withdrawal_receipt_id',v_receipt ->> 'withdrawal_id',true);
end;
$$;
\endif

reset role;
select set_config('request.jwt.claim.sub', '97000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
begin
  if jsonb_array_length(public.get_my_creator_wallet_withdrawals()) <> 0 then
    raise exception 'another Creator can read withdrawal history';
  end if;
  begin
    perform public.request_my_creator_wallet_withdrawal(
      current_setting('cosign.test.withdrawal_original_quote_id')::uuid,
      '97300000-0000-4000-8000-000000000001'
    );
    raise exception 'another Creator replayed an owner withdrawal request';
  exception when unique_violation then
    if sqlerrm <> 'withdrawal_request_id_conflict' then raise; end if;
  end;
  begin
    perform public.cancel_my_creator_wallet_withdrawal(
      '97300000-0000-4000-8000-000000000003'
    );
    raise exception 'another Creator cancelled an owner withdrawal';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_request_unavailable' then raise; end if;
  end;
end;
$$;

\if :{?web_withdrawal_preview_checks}
do $$
begin
  if public.get_my_creator_wallet_withdrawal_preview() ->> 'blocker' is distinct from 'stripe_payout_account_not_verified'
    or public.get_my_creator_wallet_withdrawal_receipt(p_request_id=>'97300000-0000-4000-8000-000000000003') is not null
    or public.get_my_creator_wallet_withdrawal_receipt(p_withdrawal_id=>current_setting('cosign.test.withdrawal_receipt_id')::uuid) is not null then
    raise exception 'withdrawal readiness or an exact receipt crossed owners';
  end if;
end;
$$;

-- Synthetic retained evidence shares the same null-owner shape as erasure.
reset role;
insert into cosign_private.creator_wallet_withdrawal_quotes(quote_id,wallet_id,owner_user_id,currency_code,
  amount_minor,cosign_fee_minor,stripe_fee_minor,payout_amount_minor,wallet_revision,minimum_amount_minor,
  fee_schedule_reference,expires_at)
select '97400000-0000-4000-8000-000000000099',wallet_id,null,'USD',10000,25,130,9845,revision,1500,
  'synthetic retained withdrawal',now()+interval '5 minutes'
from cosign_private.creator_wallet_accounts where owner_user_id='97000000-0000-4000-8000-000000000001';
insert into cosign_private.creator_wallet_withdrawal_requests(request_id,quote_id,wallet_id,owner_user_id,currency_code,
  amount_minor,cosign_fee_minor,stripe_fee_minor,payout_amount_minor,fee_schedule_reference)
select '97300000-0000-4000-8000-000000000099',quote_id,wallet_id,null,'USD',10000,25,130,9845,'synthetic retained withdrawal'
from cosign_private.creator_wallet_withdrawal_quotes where quote_id='97400000-0000-4000-8000-000000000099';
set local role authenticated;
do $$
begin
  if public.get_my_creator_wallet_withdrawal_receipt(p_request_id=>'97300000-0000-4000-8000-000000000099') is not null then
    raise exception 'an unrelated Creator could read an erased owner receipt';
  end if;
  begin
    perform public.request_my_creator_wallet_withdrawal('97400000-0000-4000-8000-000000000099',
      '97300000-0000-4000-8000-000000000099');
    raise exception 'reservation retry returned an erased owner receipt';
  exception when unique_violation then
    if sqlerrm <> 'withdrawal_request_id_conflict' then raise; end if;
  end;
end;
$$;
select 'web_wallet_withdrawal_preview_and_owner_receipts PASS' as result;
\endif

rollback;

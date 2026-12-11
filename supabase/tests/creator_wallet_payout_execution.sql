-- Disposable-only payout lifecycle regression. Synthetic Creator/account data
-- is rolled back. No Stripe request, live key, or real money movement occurs.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_wallet_withdrawal_payout_attempts'::regclass)
      or has_table_privilege('authenticated',
        'cosign_private.creator_wallet_withdrawal_payout_attempts', 'select')
      or has_table_privilege('service_role',
        'cosign_private.creator_wallet_withdrawal_payout_attempts', 'select')
      or has_function_privilege('authenticated',
        'public.begin_creator_wallet_withdrawal_payout(uuid,uuid,boolean)', 'execute')
      or not has_function_privilege('service_role',
        'public.begin_creator_wallet_withdrawal_payout(uuid,uuid,boolean)', 'execute')
      or not has_function_privilege('service_role',
        'public.apply_creator_wallet_withdrawal_payout_event(text,text,uuid,text,integer,text,text,bigint,text,timestamptz)', 'execute') then
    raise exception 'payout state or RPC access is not private';
  end if;
  if (select withdrawals_enabled from cosign_private.creator_wallet_withdrawal_policy
      where singleton) then
    raise exception 'Creator withdrawals must remain default-off';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('97400000-0000-4000-8000-000000000001', 'payout-owner@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('97500000-0000-4000-8000-000000000001', 'creator', 'payout_owner', 'Payout Owner',
  '97400000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('97400000-0000-4000-8000-000000000001',
  '97500000-0000-4000-8000-000000000001', 'complete');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('97600000-0000-4000-8000-000000000001', '97400000-0000-4000-8000-000000000001',
    'tiktok', 'payout-test-tiktok', '@payoutowner', 'healthy', now()),
  ('97600000-0000-4000-8000-000000000002', '97400000-0000-4000-8000-000000000001',
    'instagram', 'payout-test-instagram', '@payoutowner', 'connected', now());
insert into cosign_private.creator_stripe_test_connect_accounts (
  creator_user_id, stripe_account_id, creation_idempotency_key,
  details_submitted, payouts_enabled, transfers_active, currently_due_count,
  last_checked_at
) values (
  '97400000-0000-4000-8000-000000000001', 'acct_TestPayoutOwner',
  'cosign_test_connect_97400000-0000-4000-8000-000000000001',
  true, true, true, 0, now()
);
insert into cosign_private.creator_wallet_accounts (wallet_id, owner_user_id, currency_code)
values ('97700000-0000-4000-8000-000000000001',
  '97400000-0000-4000-8000-000000000001', 'USD');
insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key
) values (
  '97400000-0000-4000-8000-000000000001', 'USD', 25000,
  'adjustment', 'wallet_payout_execution_fixture_credit'
);
insert into cosign_private.creator_wallet_withdrawal_quotes (
  quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, wallet_revision,
  minimum_amount_minor, fee_schedule_reference, expires_at
) values
  ('97800000-0000-4000-8000-000000000001', '97700000-0000-4000-8000-000000000001',
    '97400000-0000-4000-8000-000000000001', 'USD', 10000, 25, 130, 9845, 0,
    1500, 'disposable-payout-test-fees', now() + interval '5 minutes'),
  ('97800000-0000-4000-8000-000000000002', '97700000-0000-4000-8000-000000000001',
    '97400000-0000-4000-8000-000000000001', 'USD', 10000, 25, 130, 9845, 0,
    1500, 'disposable-payout-test-fees', now() + interval '5 minutes');
insert into cosign_private.creator_wallet_withdrawal_requests (
  request_id, quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, fee_schedule_reference
) values
  ('97900000-0000-4000-8000-000000000001', '97800000-0000-4000-8000-000000000001',
    '97700000-0000-4000-8000-000000000001', '97400000-0000-4000-8000-000000000001',
    'USD', 10000, 25, 130, 9845, 'disposable-payout-test-fees'),
  ('97900000-0000-4000-8000-000000000002', '97800000-0000-4000-8000-000000000002',
    '97700000-0000-4000-8000-000000000001', '97400000-0000-4000-8000-000000000001',
    'USD', 10000, 25, 130, 9845, 'disposable-payout-test-fees');

update cosign_private.creator_wallet_withdrawal_policy
  set withdrawals_enabled = true where singleton;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;

do $$
declare
  v_claim jsonb;
  v_retryable jsonb;
  v_result jsonb;
  v_owner uuid := '97400000-0000-4000-8000-000000000001';
  v_account text := 'acct_TestPayoutOwner';
  v_request uuid;
  v_withdrawal uuid;
begin
  -- A payout must be bound to the request owner and a freshly verified account.
  begin
    perform public.begin_creator_wallet_withdrawal_payout(
      '97400000-0000-4000-8000-000000000099',
      '97900000-0000-4000-8000-000000000001', false
    );
    raise exception 'payout claim accepted the wrong owner';
  exception when sqlstate '22023' then
    if sqlerrm <> 'withdrawal_request_unavailable' then raise; end if;
  end;

  v_request := '97900000-0000-4000-8000-000000000001';
  v_claim := public.begin_creator_wallet_withdrawal_payout(v_owner, v_request, false);
  if v_claim ->> 'payout_state' <> 'processing'
      or v_claim ->> 'owner_user_id' <> v_owner::text
      or v_claim ->> 'stripe_account_id' <> v_account
      or (v_claim ->> 'payout_attempt')::integer <> 1 then
    raise exception 'initial payout claim was not owner-bound and processing';
  end if;
  v_withdrawal := (v_claim ->> 'withdrawal_id')::uuid;

  if not public.record_creator_wallet_withdrawal_transfer(
      v_owner, v_request, v_account, 'tr_TestPayoutOne') then
    raise exception 'verified transfer was not saved';
  end if;
  v_result := public.record_creator_wallet_withdrawal_payout_created(
    v_owner, v_request, v_account, 1, 'po_TestPayoutOne', 9845, 'USD'
  );
  if v_result ->> 'payout_state' <> 'pending' then
    raise exception 'created payout was not recorded pending';
  end if;

  v_result := public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestPayoutPaidOne', repeat('a', 64), v_withdrawal, v_account, 1,
    'po_TestPayoutOne', 'paid', 9845, 'USD', now()
  );
  if v_result ->> 'status' <> 'paid' or v_result ->> 'payout_state' <> 'paid' then
    raise exception 'verified payout.paid did not complete the withdrawal';
  end if;
  perform public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestPayoutPaidTwo', repeat('b', 64), v_withdrawal, v_account, 1,
    'po_TestPayoutOne', 'paid', 9845, 'USD', now()
  );
  perform pg_catalog.set_config('cosign.test.paid_withdrawal_id', v_withdrawal::text, true);
end;
$$;

reset role;
do $$
declare
  v_paid_debits integer;
  v_withdrawal_id uuid := current_setting('cosign.test.paid_withdrawal_id')::uuid;
begin
  select count(*) into v_paid_debits
  from cosign_private.creator_wallet_ledger_entries entry
  where entry.source_key = 'creator_withdrawal_paid:' || v_withdrawal_id::text
    and entry.amount_minor = -10000 and entry.entry_type = 'creator_withdrawal';
  if v_paid_debits <> 1 then
    raise exception 'duplicate payout.paid caused a duplicate wallet debit';
  end if;
end;
$$;

set local role service_role;
do $$
declare
  v_owner uuid := '97400000-0000-4000-8000-000000000001';
  v_account text := 'acct_TestPayoutOwner';
  v_request uuid;
  v_claim jsonb;
  v_retryable jsonb;
  v_result jsonb;
  v_withdrawal uuid;
begin

  -- A provider failure keeps the reservation, returns retry metadata to the
  -- owner, and permits exactly one new idempotent attempt.
  v_request := '97900000-0000-4000-8000-000000000002';
  v_claim := public.begin_creator_wallet_withdrawal_payout(v_owner, v_request, false);
  v_withdrawal := (v_claim ->> 'withdrawal_id')::uuid;
  perform public.record_creator_wallet_withdrawal_transfer(
    v_owner, v_request, v_account, 'tr_TestPayoutTwo'
  );
  perform public.record_creator_wallet_withdrawal_payout_created(
    v_owner, v_request, v_account, 1, 'po_TestPayoutTwo', 9845, 'USD'
  );
  perform public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestPayoutFailed', repeat('c', 64), v_withdrawal, v_account, 1,
    'po_TestPayoutTwo', 'failed', 9845, 'USD', now()
  );
  v_retryable := public.begin_creator_wallet_withdrawal_payout(v_owner, v_request, false);
  if v_retryable ->> 'payout_state' <> 'failed'
      or v_retryable ->> 'owner_user_id' <> v_owner::text
      or v_retryable ->> 'stripe_account_id' <> v_account
      or v_retryable ->> 'stripe_transfer_id' <> 'tr_TestPayoutTwo'
      or v_retryable ->> 'stripe_payout_id' <> 'po_TestPayoutTwo'
      or (v_retryable ->> 'payout_attempt')::integer <> 1 then
    raise exception 'failed payout response omitted fields needed for safe retry';
  end if;
  v_retryable := public.begin_creator_wallet_withdrawal_payout(v_owner, v_request, true);
  if v_retryable ->> 'payout_state' <> 'processing'
      or (v_retryable ->> 'payout_attempt')::integer <> 2
      or v_retryable ->> 'stripe_transfer_id' <> 'tr_TestPayoutTwo'
      or v_retryable ->> 'stripe_payout_id' is not null then
    raise exception 'failed payout retry did not advance safely to attempt two';
  end if;

  v_result := public.record_creator_wallet_withdrawal_payout_created(
    v_owner, v_request, v_account, 2, 'po_TestPayoutTwoRetry', 9845, 'USD'
  );
  if v_result ->> 'payout_state' <> 'pending' then
    raise exception 'retry payout was not recorded pending';
  end if;
  v_withdrawal := (v_retryable ->> 'withdrawal_id')::uuid;
  perform public.apply_creator_wallet_withdrawal_payout_event(
    'evt_TestPayoutRetryPaid', repeat('d', 64), v_withdrawal, v_account, 2,
    'po_TestPayoutTwoRetry', 'paid', 9845, 'USD', now()
  );
  perform pg_catalog.set_config('cosign.test.retried_withdrawal_id', v_withdrawal::text, true);
end;
$$;

reset role;
do $$
declare
  v_paid uuid := current_setting('cosign.test.paid_withdrawal_id')::uuid;
  v_retried uuid := current_setting('cosign.test.retried_withdrawal_id')::uuid;
  v_owner uuid := '97400000-0000-4000-8000-000000000001';
  v_notification public.in_app_notifications%rowtype;
begin
  if (select count(*) from public.in_app_notifications notification
      where notification.source_message_id = v_paid
        and notification.recipient_user_id = v_owner
        and notification.recipient_role = 'creator'
        and notification.event_type = 'creator_payout_paid'
        and notification.source_kind = 'wallet_paid'
        and notification.target_path = '/app/creator/office/wallet'
        and notification.campaign_id is null and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.email_state = 'not_configured'
        and notification.push_state = 'not_configured') <> 1 then
    raise exception 'paid payout should create exactly one in-app-only Creator notice';
  end if;
  if (select count(*) from public.in_app_notifications notification
      where notification.source_message_id = v_retried
        and notification.recipient_user_id = v_owner
        and notification.event_type in ('creator_payout_failed', 'creator_payout_paid')
        and notification.source_kind in ('wallet_failed', 'wallet_paid')) <> 2 then
    raise exception 'failed then retried payout should retain one notice per terminal state';
  end if;
  if exists (
      select 1 from public.in_app_notifications notification
      join cosign_private.notification_delivery_outbox job
        on job.notification_id = notification.id
      where notification.source_message_id in (v_paid, v_retried)
  ) then
    raise exception 'payout in-app notices must not queue email or push';
  end if;
  select * into v_notification from public.in_app_notifications notification
    where notification.source_message_id = v_retried
      and notification.event_type = 'creator_payout_failed';
  if v_notification.id is null
      or not cosign_private.can_read_in_app_notification(v_notification.id, v_owner)
      or cosign_private.can_read_in_app_notification(
        v_notification.id, '97400000-0000-4000-8000-000000000099'
      ) then
    raise exception 'payout notification read access must remain bound to its Creator';
  end if;
end;
$$;

rollback;

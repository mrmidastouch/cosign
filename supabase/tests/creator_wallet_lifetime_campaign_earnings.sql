-- Disposable-only test for the all-time campaign earnings aggregate. All
-- synthetic users and ledger rows are rolled back; no provider is called.
begin;

do $$
begin
  if not has_function_privilege('authenticated',
        'public.get_my_creator_wallet_snapshot()', 'execute')
      or has_function_privilege('anon',
        'public.get_my_creator_wallet_snapshot()', 'execute')
      or pg_catalog.pg_get_function_result(
        'public.get_my_creator_wallet_snapshot()'::regprocedure
      ) <> 'jsonb' then
    raise exception 'wallet snapshot access or return type is invalid';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at)
values
  ('97600000-0000-4000-8000-000000000001', 'wallet-lifetime@example.test', now(), now()),
  ('97600000-0000-4000-8000-000000000002', 'wallet-lifetime-other@example.test', now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values
  ('97700000-0000-4000-8000-000000000001', 'creator', 'wallet_lifetime', 'Wallet Lifetime',
    '97600000-0000-4000-8000-000000000001', now()),
  ('97700000-0000-4000-8000-000000000002', 'creator', 'wallet_lifetime_other', 'Wallet Lifetime Other',
    '97600000-0000-4000-8000-000000000002', now());

-- Five older payments intentionally fall outside the recent-40 activity
-- window; the lifetime total must still include them.
insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key, created_at
)
select '97600000-0000-4000-8000-000000000001', 'USD', 10000,
  'creator_payment', 'wallet-lifetime-old-' || payment.number,
  now() - interval '90 days'
from generate_series(1, 5) as payment(number);

insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key
)
select '97600000-0000-4000-8000-000000000001', 'USD', 10000,
  'creator_payment', 'wallet-lifetime-current-' || payment.number
from generate_series(1, 40) as payment(number);

insert into cosign_private.creator_wallet_ledger_entries (
  owner_user_id, currency_code, amount_minor, entry_type, source_key
) values
  ('97600000-0000-4000-8000-000000000001', 'EUR', 2500,
    'creator_payment', 'wallet-lifetime-eur-001'),
  ('97600000-0000-4000-8000-000000000001', 'EUR', 2500,
    'creator_payment', 'wallet-lifetime-eur-002'),
  ('97600000-0000-4000-8000-000000000001', 'USD', -1000,
    'creator_payment_reversal', 'wallet-lifetime-reversal-001'),
  ('97600000-0000-4000-8000-000000000001', 'USD', -30000,
    'creator_withdrawal', 'wallet-lifetime-withdrawal-001'),
  ('97600000-0000-4000-8000-000000000001', 'USD', 500,
    'adjustment', 'wallet-lifetime-adjustment-001');

\if :{?web_wallet_circle_checks}
insert into auth.users (id) values ('97600000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('97700000-0000-4000-8000-000000000003', 'creator', 'wallet_lifetime_erasure',
  'Wallet Lifetime Erasure', '97600000-0000-4000-8000-000000000003', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('97600000-0000-4000-8000-000000000001', '97700000-0000-4000-8000-000000000001', 'complete'),
  ('97600000-0000-4000-8000-000000000002', '97700000-0000-4000-8000-000000000002', 'complete'),
  ('97600000-0000-4000-8000-000000000003', '97700000-0000-4000-8000-000000000003', 'complete');
insert into cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, amount_minor, entry_type, source_key)
values ('97600000-0000-4000-8000-000000000003', 'USD', 4000, 'adjustment', 'wallet-lifetime-erasure');

insert into cosign_private.creator_wallet_withdrawal_quotes (quote_id, wallet_id, owner_user_id,
  currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor,
  wallet_revision, minimum_amount_minor, fee_schedule_reference, expires_at)
select seed.quote_id, account.wallet_id, account.owner_user_id, 'USD', seed.amount_minor,
  seed.cosign_fee, seed.stripe_fee, seed.amount_minor - seed.cosign_fee - seed.stripe_fee,
  account.revision, 1500, 'synthetic-web-fee', now() + interval '1 hour'
from (values
  ('97800000-0000-4000-8000-000000000001'::uuid,'97600000-0000-4000-8000-000000000001'::uuid,2000,5,45),
  ('97800000-0000-4000-8000-000000000002','97600000-0000-4000-8000-000000000001',30000,25,125),
  ('97800000-0000-4000-8000-000000000003','97600000-0000-4000-8000-000000000001',1500,5,45),
  ('97800000-0000-4000-8000-000000000004','97600000-0000-4000-8000-000000000003',1600,5,45)
) seed(quote_id,owner_id,amount_minor,cosign_fee,stripe_fee)
join cosign_private.creator_wallet_accounts account on account.owner_user_id = seed.owner_id and account.currency_code = 'USD';
insert into cosign_private.creator_wallet_withdrawal_requests (withdrawal_id, request_id, quote_id,
  wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor,
  payout_amount_minor, fee_schedule_reference, status, payout_state, payout_attempt, provider_error_code,
  requested_at, cancelled_at, paid_at)
select seed.withdrawal_id, gen_random_uuid(), quote.quote_id, quote.wallet_id, quote.owner_user_id,
  quote.currency_code, quote.amount_minor, quote.cosign_fee_minor, quote.stripe_fee_minor, quote.payout_amount_minor,
  quote.fee_schedule_reference, seed.status, seed.payout_state, seed.payout_attempt, seed.error_code, now() - interval '1 hour',
  case when seed.status = 'cancelled' then now() - interval '20 minutes' end,
  case when seed.status = 'paid' then now() - interval '10 minutes' end
from (values
  ('97900000-0000-4000-8000-000000000001'::uuid,'97800000-0000-4000-8000-000000000001'::uuid,'requested','failed',1,'provider_unavailable'),
  ('97900000-0000-4000-8000-000000000003','97800000-0000-4000-8000-000000000002','paid','paid',1,null),
  ('97900000-0000-4000-8000-000000000004','97800000-0000-4000-8000-000000000003','cancelled','cancelled',0,null),
  ('97900000-0000-4000-8000-000000000005','97800000-0000-4000-8000-000000000004','requested','not_started',0,null)
) seed(withdrawal_id,quote_id,status,payout_state,payout_attempt,error_code)
join cosign_private.creator_wallet_withdrawal_quotes quote on quote.quote_id = seed.quote_id;
insert into cosign_private.creator_wallet_withdrawal_payout_attempts (
  withdrawal_id, attempt_number, connected_account_id, amount_minor, currency_code, state, provider_error_code, created_at, resolved_at
) values ('97900000-0000-4000-8000-000000000001', 1, 'acct_WalletLifetimeFixture', 1950, 'USD', 'failed',
  'provider_unavailable', now() - interval '5 minutes', now() - interval '3 minutes');
\endif

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '97600000-0000-4000-8000-000000000001', true);
set local role authenticated;

do $$
declare
  v_snapshot jsonb := public.get_my_creator_wallet_snapshot();
  v_usd bigint;
  v_eur bigint;
begin
  select (earning.value ->> 'amount_minor')::bigint into v_usd
  from pg_catalog.jsonb_array_elements(v_snapshot -> 'lifetime_campaign_earnings') earning(value)
  where earning.value ->> 'currency_code' = 'USD';
  select (earning.value ->> 'amount_minor')::bigint into v_eur
  from pg_catalog.jsonb_array_elements(v_snapshot -> 'lifetime_campaign_earnings') earning(value)
  where earning.value ->> 'currency_code' = 'EUR';

  if v_usd <> 450000 or v_eur <> 5000 then
    raise exception 'lifetime earnings omitted old credits or mixed currencies: USD %, EUR %',
      v_usd, v_eur;
  end if;
  if pg_catalog.jsonb_array_length(v_snapshot -> 'entries') <> 40 then
    raise exception 'recent wallet activity is not bounded to 40 rows';
  end if;
end;
$$;

\if :{?web_wallet_circle_checks}
reset role;
do $$
declare
  v_owner constant uuid := '97600000-0000-4000-8000-000000000001';
  v_profile constant uuid := '97700000-0000-4000-8000-000000000001';
  v_campaign constant uuid := '97a00000-0000-4000-8000-000000000001';
  v_usd_deal constant uuid := '97c00000-0000-4000-8000-000000000001';
  v_gbp_deal constant uuid := '97c00000-0000-4000-8000-000000000002';
  v_workspace uuid;
  v_brand uuid;
begin
  select campaign.brand_workspace_id, campaign.created_by_user_id into strict v_workspace, v_brand
  from public.campaigns campaign where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
  perform set_config('request.jwt.claim.sub',v_brand::text,true);
  insert into public.campaigns (id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id)
  values (v_campaign, v_workspace, 'ugc', 'invite_only', 2, v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title) values
    (v_campaign, 1, 'ugc', 'Original wallet campaign title'),
    (v_campaign, 2, 'ugc', 'Current wallet campaign title');
  insert into public.campaign_ugc_details (campaign_id, version, creator_account_setup) values
    (v_campaign, 1, 'new_account'), (v_campaign, 2, 'new_account');
  update public.campaigns set state = 'published', published_version = 2, published_at = now() where id = v_campaign;
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state) values
    ('97b00000-0000-4000-8000-000000000001', v_campaign, 1, v_owner, v_profile, 'accepted'),
    ('97b00000-0000-4000-8000-000000000002', v_campaign, 2, v_owner, v_profile, 'accepted');
  insert into public.deals (
    id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
  ) values
    (v_usd_deal, '97b00000-0000-4000-8000-000000000001', v_campaign, 1, v_workspace, v_owner, v_profile, 'in_progress', 1, v_brand),
    (v_gbp_deal, '97b00000-0000-4000-8000-000000000002', v_campaign, 2, v_workspace, v_owner, v_profile, 'in_progress', 1, v_brand);
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
  ) values
    (v_usd_deal, 1, 'signed', '{"flat_pay_minor":16800,"currency_code":"USD"}', 'wallet-fixture', v_brand, now(), now()),
    (v_gbp_deal, 1, 'signed', '{"flat_pay_minor":7650,"currency_code":"GBP"}', 'wallet-fixture', v_brand, now(), now());
  insert into public.deal_payment_obligations (
    deal_id, contract_version, installment_sequence, payment_cycle_schedule, installment_due_on,
    amount_minor, currency_code, funding_status, processor_funds_received_at, created_by_user_id
  ) values
    (v_usd_deal, 1, 1, 'weekly', current_date, 12300, 'USD', 'not_received', null, v_brand),
    (v_usd_deal, 1, 2, 'weekly', current_date + 7, 4500, 'USD', 'received', now(), v_brand),
    (v_gbp_deal, 1, 1, 'on_completion', null, 7650, 'GBP', 'received', now(), v_brand);
  insert into cosign_private.creator_wallet_ledger_entries (
    id, owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
  ) values ('97d00000-0000-4000-8000-000000000001', v_owner, 'USD', 1000, 'creator_payment', 'wallet-lifetime-pinned-deal', v_usd_deal);
  perform set_config('cosign.test.wallet_ledger_order', (
    select array_agg(entry.id order by entry.created_at desc, entry.id desc)::text
    from cosign_private.creator_wallet_ledger_entries entry where entry.owner_user_id = v_owner
  ), true);
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
end;
$$;
set local role authenticated;
do $$
declare
  v_expected uuid[] := current_setting('cosign.test.wallet_ledger_order')::uuid[];
  v_first_page uuid[];
  v_second_page uuid[];
  v_last_page uuid[];
  v_withdrawal_cut record;
  v_failed uuid := '97900000-0000-4000-8000-000000000001';
  v_paid uuid := '97900000-0000-4000-8000-000000000003';
  v_cancelled uuid := '97900000-0000-4000-8000-000000000004';
begin
  if has_function_privilege('anon','public.get_my_creator_wallet_overview()','execute')
    or has_function_privilege('anon','public.list_my_creator_wallet_activity(text,timestamptz,uuid,integer)','execute') then
    raise exception 'anonymous callers can invoke paged wallet reads';
  end if;
  if (select count(*) from public.get_my_creator_wallet_overview()) <> 3
    or not exists (select 1 from public.get_my_creator_wallet_overview()
    where currency_code='USD' and balance_minor=420500 and reserved_minor=2000
      and available_minor=418500 and lifetime_campaign_minor=451000
      and awaiting_funding_minor=12300 and clearing_minor=4500)
    or not exists (select 1 from public.get_my_creator_wallet_overview()
    where currency_code='EUR' and balance_minor=5000 and reserved_minor=0 and available_minor=5000
      and lifetime_campaign_minor=5000 and awaiting_funding_minor=0 and clearing_minor=0)
    or not exists (select 1 from public.get_my_creator_wallet_overview()
    where currency_code='GBP' and balance_minor=0 and reserved_minor=0 and available_minor=0
      and lifetime_campaign_minor=0 and awaiting_funding_minor=0 and clearing_minor=7650) then
    raise exception 'Wallet overview combined unavailable amounts with ledger balance or mixed currencies';
  end if;

  select array_agg(page.entry_id order by page.ordinality) into v_first_page
  from public.list_my_creator_wallet_activity('transactions',null,null,21) with ordinality page;
  select array_agg(page.entry_id order by page.ordinality) into v_second_page
  from public.list_my_creator_wallet_activity('transactions',now(),v_first_page[20],21) with ordinality page;
  select array_agg(page.entry_id order by page.ordinality) into v_last_page
  from public.list_my_creator_wallet_activity('transactions',now(),v_second_page[20],21) with ordinality page;
  if cardinality(v_expected) is distinct from 51 or v_first_page is distinct from v_expected[1:21]
    or v_second_page is distinct from v_expected[21:41] or v_last_page is distinct from v_expected[41:51] then
    raise exception 'Wallet transaction cursor skipped, duplicated, or reordered entries sharing timestamps';
  end if;
  if not exists (select 1 from public.list_my_creator_wallet_activity('transactions',null,null,51)
    where entry_id = '97d00000-0000-4000-8000-000000000001' and deal_id = '97c00000-0000-4000-8000-000000000001'
      and campaign_title = 'Original wallet campaign title' and entry_type = 'creator_payment' and amount_minor = 1000) then
    raise exception 'Wallet activity lost the title pinned to the deal before the campaign update';
  end if;

  select * into strict v_withdrawal_cut from public.list_my_creator_wallet_activity('withdrawals',null,null,1);
  if v_withdrawal_cut.entry_id is distinct from v_cancelled or v_withdrawal_cut.payout_state is distinct from 'cancelled'
    or v_withdrawal_cut.status_at is distinct from (now() - interval '20 minutes')
    or (select array_agg(page.entry_id order by page.ordinality)
      from public.list_my_creator_wallet_activity('withdrawals',v_withdrawal_cut.occurred_at,v_withdrawal_cut.entry_id,21)
        with ordinality page) is distinct from array[v_paid,v_failed] then
    raise exception 'Wallet withdrawal paging did not retain the exact order for tied requests';
  end if;
  if not exists (select 1 from public.list_my_creator_wallet_activity('withdrawals')
    where entry_id=v_failed and payout_state='failed' and amount_minor=2000 and payout_amount_minor=1950
      and cosign_fee_minor=5 and stripe_fee_minor=45 and provider_error_code='provider_unavailable'
      and status_at=now() - interval '3 minutes')
    or not exists (select 1 from public.list_my_creator_wallet_activity('withdrawals')
    where entry_id=v_paid and payout_state='paid' and status_at=now() - interval '10 minutes') then
    raise exception 'Wallet withdrawal history omitted the exact funding result, fees, or status timestamp';
  end if;
end;
$$;
\endif

reset role;
select pg_catalog.set_config('request.jwt.claim.sub',
  '97600000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
begin
  if public.get_my_creator_wallet_snapshot() -> 'lifetime_campaign_earnings' <> '[]'::jsonb then
    raise exception 'wallet earnings crossed Creator account boundaries';
  end if;
end;
$$;

\if :{?web_wallet_circle_checks}
do $$
begin
  if exists (select 1 from public.get_my_creator_wallet_overview())
    or exists (select 1 from public.list_my_creator_wallet_activity('transactions'))
    or exists (select 1 from public.list_my_creator_wallet_activity('withdrawals')) then
    raise exception 'Wallet overview or histories crossed the Creator boundary';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','97600000-0000-4000-8000-000000000003',true);
do $$
begin
  if not exists (select 1 from public.get_my_creator_wallet_overview()
      where currency_code = 'USD' and balance_minor = 4000 and reserved_minor = 1600 and available_minor = 2400)
    or not exists (select 1 from public.list_my_creator_wallet_activity('withdrawals')
      where entry_id = '97900000-0000-4000-8000-000000000005' and payout_state = 'not_started') then
    raise exception 'the synthetic owner lacked wallet data before erasure';
  end if;
end;
$$;
reset role;
-- Simulate the final Auth deletion for a synthetic account with no open work.
-- The wallet foreign keys preserve the private evidence and detach ownership.
delete from public.creator_accounts where user_id = '97600000-0000-4000-8000-000000000003';
delete from auth.users where id = '97600000-0000-4000-8000-000000000003';
do $$
begin
  if not exists (select 1 from cosign_private.creator_wallet_withdrawal_requests
      where withdrawal_id = '97900000-0000-4000-8000-000000000005' and owner_user_id is null)
    or not exists (select 1 from cosign_private.creator_wallet_ledger_entries
      where source_key = 'wallet-lifetime-erasure' and owner_user_id is null) then
    raise exception 'wallet evidence did not detach from the erased account';
  end if;
end;
$$;
set local role authenticated;
do $$
declare v_history text;
begin
  begin
    perform * from public.get_my_creator_wallet_overview();
    raise exception 'an erased owner could read a wallet overview';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_account_unavailable' then raise; end if;
  end;
  foreach v_history in array array['transactions','withdrawals'] loop
    begin
      perform * from public.list_my_creator_wallet_activity(v_history);
      raise exception 'an erased owner could read wallet %',v_history;
    exception when insufficient_privilege then
      if sqlerrm <> 'creator_account_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
select 'web_creator_wallet_overview_and_history PASS' as result;
\endif

rollback;

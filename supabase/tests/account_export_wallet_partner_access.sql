-- Disposable regression for owner-scoped Creator withdrawal and Partner
-- assignment exports. Provider identifiers and operator identities stay out.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('c7300000-0000-4000-8000-000000000001', 'wallet-export-creator@example.test', now(), now(), now()),
  ('c7300000-0000-4000-8000-000000000002', 'wallet-export-partner@example.test', now(), now(), now()),
  ('c7300000-0000-4000-8000-000000000003', 'wallet-export-brand@example.test', now(), now(), now()),
  ('c7300000-0000-4000-8000-000000000004', 'wallet-export-unrelated@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('c7310000-0000-4000-8000-000000000001', 'creator', 'wallet_export_creator', 'Wallet Export Creator',
    'c7300000-0000-4000-8000-000000000001'),
  ('c7310000-0000-4000-8000-000000000003', 'brand', 'wallet_export_brand', 'Wallet Export Brand',
    'c7300000-0000-4000-8000-000000000003');

insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('c7320000-0000-4000-8000-000000000003',
  'c7310000-0000-4000-8000-000000000003',
  'c7300000-0000-4000-8000-000000000003');

insert into cosign_private.partner_accounts (user_id, granted_by_user_id, granted_at)
values ('c7300000-0000-4000-8000-000000000002',
  'c7300000-0000-4000-8000-000000000003', '2026-11-01T12:00:00Z');

insert into cosign_private.partner_brand_assignments (
  id, partner_user_id, brand_workspace_id, relationship_kind, assigned_by_user_id,
  assigned_at
) values (
  'c7330000-0000-4000-8000-000000000001',
  'c7300000-0000-4000-8000-000000000002',
  'c7320000-0000-4000-8000-000000000003',
  'referred',
  'c7300000-0000-4000-8000-000000000003',
  '2026-11-02T12:00:00Z'
);

insert into cosign_private.creator_wallet_accounts (wallet_id, owner_user_id, currency_code)
values ('c7340000-0000-4000-8000-000000000001',
  'c7300000-0000-4000-8000-000000000001', 'USD');

insert into cosign_private.creator_wallet_withdrawal_quotes (
  quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, wallet_revision,
  minimum_amount_minor, fee_schedule_reference, quoted_at, expires_at
) values (
  'c7350000-0000-4000-8000-000000000001',
  'c7340000-0000-4000-8000-000000000001',
  'c7300000-0000-4000-8000-000000000001',
  'USD', 10000, 25, 320, 9655, 0, 1500,
  'private-fee-schedule-marker', '2026-11-03T12:00:00Z', '2026-11-03T12:05:00Z'
);

insert into cosign_private.creator_wallet_withdrawal_requests (
  withdrawal_id, request_id, quote_id, wallet_id, owner_user_id, currency_code,
  amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor,
  fee_schedule_reference, status, requested_at, payout_state, payout_attempt,
  stripe_transfer_id, stripe_payout_id, provider_error_code
) values (
  'c7360000-0000-4000-8000-000000000001',
  'c7370000-0000-4000-8000-000000000001',
  'c7350000-0000-4000-8000-000000000001',
  'c7340000-0000-4000-8000-000000000001',
  'c7300000-0000-4000-8000-000000000001',
  'USD', 10000, 25, 320, 9655,
  'private-fee-schedule-marker', 'requested', '2026-11-03T12:01:00Z',
  'failed', 1, 'tr_ExportSecretX', 'po_ExportSecretX', 'provider_unavailable'
);

update cosign_private.creator_wallet_withdrawal_quotes
set consumed_by_request_id = 'c7370000-0000-4000-8000-000000000001',
    consumed_at = '2026-11-03T12:01:00Z'
where quote_id = 'c7350000-0000-4000-8000-000000000001';

insert into cosign_private.creator_wallet_withdrawal_payout_attempts (
  withdrawal_id, attempt_number, connected_account_id, stripe_payout_id,
  amount_minor, currency_code, state, provider_error_code, created_at, resolved_at
) values (
  'c7360000-0000-4000-8000-000000000001', 1, 'acct_ExportSecretX',
  'po_ExportSecretX', 9655, 'USD', 'failed', 'provider_unavailable',
  '2026-11-03T12:02:00Z', '2026-11-03T12:03:00Z'
);

select pg_catalog.set_config('request.jwt.claim.sub',
  'c7300000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
  v_quote jsonb;
  v_withdrawal jsonb;
begin
  v_export := public.export_my_account_data(
    'c7380000-0000-4000-8000-000000000001');
  select item.value into v_quote
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,creator_wallet_withdrawal_quotes}'
  ) item(value)
  where item.value ->> 'quote_id' = 'c7350000-0000-4000-8000-000000000001';
  select item.value into v_withdrawal
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,creator_wallet_withdrawals}'
  ) item(value)
  where item.value ->> 'withdrawal_id' = 'c7360000-0000-4000-8000-000000000001';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-12.v7'
      or v_quote ->> 'consumed' <> 'true'
      or v_quote ->> 'amount_minor' <> '10000'
      or v_quote ->> 'payout_amount_minor' <> '9655'
      or v_withdrawal ->> 'payout_state' <> 'failed'
      or v_withdrawal ->> 'provider_error_code' <> 'provider_unavailable'
      or v_withdrawal ->> 'stripe_fee_minor' <> '320'
      or pg_catalog.jsonb_array_length(
        v_export #> '{data,creator_wallet_withdrawal_quotes}') <> 1
      or pg_catalog.jsonb_array_length(
        v_export #> '{data,creator_wallet_withdrawals}') <> 1
      or not ((v_export -> 'exclusions') @> pg_catalog.jsonb_build_array(
        'Stripe connected-account and transfer/payout identifiers, raw provider events, and internal payout fee-schedule references are excluded.'
      )) then
    raise exception 'Creator export omitted owned withdrawal history or fee quote data';
  end if;

  if v_export::text like '%private-fee-schedule-marker%'
      or v_export::text like '%acct_ExportSecretX%'
      or v_export::text like '%tr_ExportSecretX%'
      or v_export::text like '%po_ExportSecretX%'
      or (v_quote ? 'wallet_id')
      or (v_quote ? 'wallet_revision')
      or (v_quote ? 'fee_schedule_reference')
      or (v_withdrawal ? 'wallet_id')
      or (v_withdrawal ? 'fee_schedule_reference') then
    raise exception 'Creator export exposed provider identifiers or wallet internals';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'c7300000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
  v_access jsonb;
  v_assignment jsonb;
begin
  v_export := public.export_my_account_data(
    'c7380000-0000-4000-8000-000000000002');
  v_access := v_export #> '{data,my_partner_access}';
  select item.value into v_assignment
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,my_partner_brand_assignments}'
  ) item(value)
  where item.value ->> 'workspace_id' = 'c7320000-0000-4000-8000-000000000003';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-12.v7'
      or v_access ->> 'active' <> 'true'
      or (v_access ->> 'granted_at')::timestamptz
        <> timestamptz '2026-11-01 12:00:00+00'
      or v_assignment ->> 'relationship_kind' <> 'referred'
      or v_assignment ->> 'active' <> 'true'
      or (v_assignment ->> 'assigned_at')::timestamptz
        <> timestamptz '2026-11-02 12:00:00+00'
      or (v_access ? 'granted_by_user_id')
      or (v_access ? 'revoked_by_user_id')
      or (v_assignment ? 'assigned_by_user_id')
      or (v_assignment ? 'revoked_by_user_id')
      or not ((v_export -> 'exclusions') @> pg_catalog.jsonb_build_array(
        'Partner access exports omit the identities of people who provisioned or changed assignments.'
      ))
      or pg_catalog.jsonb_array_length(
        v_export #> '{data,my_partner_brand_assignments}') <> 1 then
    raise exception 'Partner export omitted its own access or assignment, or included operator identities';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'c7300000-0000-4000-8000-000000000004', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
begin
  v_export := public.export_my_account_data(
    'c7380000-0000-4000-8000-000000000004');
  if pg_catalog.jsonb_array_length(
        v_export #> '{data,creator_wallet_withdrawal_quotes}') <> 0
      or pg_catalog.jsonb_array_length(
        v_export #> '{data,creator_wallet_withdrawals}') <> 0
      or v_export #> '{data,my_partner_access}' <> '{}'::jsonb
      or pg_catalog.jsonb_array_length(
        v_export #> '{data,my_partner_brand_assignments}') <> 0
      or v_export::text like '%wallet-export-creator@example.test%'
      or v_export::text like '%wallet-export-partner@example.test%' then
    raise exception 'Unrelated account received Creator wallet or Partner export data';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_wallet_partner_access PASS' as result;

-- Disposable-only refund/chargeback accounting regression. The fixture uses
-- the synthetic cleared Creator payment from deal_payment_obligations.sql.
-- All changes are rolled back; it never calls a provider or moves money.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_payment_adjustment_allocations'::regclass)
      or has_table_privilege('authenticated',
        'cosign_private.creator_payment_adjustment_allocations', 'select,insert,update,delete')
      or has_table_privilege('service_role',
        'cosign_private.creator_payment_adjustment_allocations', 'select,insert,update,delete')
      or pg_catalog.pg_get_function_result(
        'public.list_deal_payment_event_history(uuid,bigint,integer)'::regprocedure
      ) ~* '(provider_code|provider_event_id|payload_sha256|amount_minor|currency_code)' then
    raise exception 'adjustment data is not private or participant history leaks provider fields';
  end if;
end;
$$;

do $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_brand_user_id uuid;
  v_before numeric;
  v_delta bigint;
  v_recovered bigint;
  v_absorbed bigint;
  v_count integer;
  v_result record;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  join cosign_private.deal_payment_events event
    on event.obligation_id = obligation.id
  where event.provider_code = 'local_test'
    and event.provider_event_id = 'funding-cleared-1'
  limit 1;
  select * into v_deal from public.deals deal where deal.id = v_obligation.deal_id;
  select membership.user_id into v_brand_user_id
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.role = 'owner'
    and membership.revoked_at is null
  order by membership.created_at
  limit 1;
  if v_obligation.id is null or v_deal.id is null
      or v_obligation.funding_status <> 'cleared'
      or v_obligation.amount_minor <= 1000
      or v_brand_user_id is null then
    raise exception 'cleared synthetic payment fixture is missing';
  end if;

  insert into cosign_private.creator_wallet_accounts(owner_user_id, currency_code)
  values (v_deal.creator_user_id, v_obligation.currency_code)
  on conflict (owner_user_id, currency_code) do nothing;
  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
  ) values (
    v_deal.creator_user_id, v_obligation.currency_code, v_obligation.amount_minor,
    'creator_payment', 'creator_payment_cleared:' || v_obligation.id::text, v_deal.id
  ) on conflict (source_key) do nothing;
  if not exists (
      select 1 from cosign_private.creator_wallet_ledger_entries entry
      where entry.source_key = 'creator_payment_cleared:' || v_obligation.id::text
        and entry.owner_user_id = v_deal.creator_user_id
        and entry.amount_minor = v_obligation.amount_minor
        and entry.entry_type = 'creator_payment') then
    raise exception 'test payment credit fixture conflicts with the cleared obligation';
  end if;

  -- Simulate most of the already-paid balance having left the wallet, leaving
  -- exactly 500 minor units of unreserved funds for the first refund.
  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key
  ) values (
    v_deal.creator_user_id, v_obligation.currency_code, -12000,
    'creator_withdrawal', 'creator-payment-refund-test-withdrawal'
  ) on conflict (source_key) do nothing;
  select coalesce(sum(entry.amount_minor), 0)::numeric into v_before
  from cosign_private.creator_wallet_ledger_entries entry
  where entry.owner_user_id = v_deal.creator_user_id
    and entry.currency_code = v_obligation.currency_code;
  v_delta := (500 - v_before)::bigint;
  if v_delta <> 0 then
    insert into cosign_private.creator_wallet_ledger_entries (
      owner_user_id, currency_code, amount_minor, entry_type, source_key
    ) values (
      v_deal.creator_user_id, v_obligation.currency_code, v_delta,
      'adjustment', 'creator-payment-refund-test-balance'
    );
  end if;

  insert into cosign_private.deal_payment_provider_adapters(provider_code, verified_events_enabled)
  values ('local_test', true)
  on conflict (provider_code) do update set verified_events_enabled = true;
  perform pg_catalog.set_config('cosign.test.adjustment_obligation', v_obligation.id::text, true);
  perform pg_catalog.set_config('cosign.test.adjustment_deal', v_deal.id::text, true);
  perform pg_catalog.set_config('cosign.test.adjustment_creator', v_deal.creator_user_id::text, true);
  perform pg_catalog.set_config('cosign.test.adjustment_brand', v_brand_user_id::text, true);
  perform pg_catalog.set_config('cosign.test.adjustment_currency', v_obligation.currency_code, true);
  perform pg_catalog.set_config('cosign.test.adjustment_amount', v_obligation.amount_minor::text, true);
end;
$$;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_obligation_id uuid := current_setting('cosign.test.adjustment_obligation')::uuid;
  v_currency_code text := current_setting('cosign.test.adjustment_currency');
  v_amount_minor bigint := current_setting('cosign.test.adjustment_amount')::bigint;
  v_result record;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  select * into v_result from public.apply_verified_deal_payment_adjustment_provider_event(
    v_obligation_id, 'local_test', 'refund-reconcile-event-1', 'refund',
    v_now, 1000, v_currency_code, repeat('a', 64)
  );
  if v_result.duplicate or v_result.total_adjusted_minor <> 1000 then
    raise exception 'first refund was not applied';
  end if;
  perform pg_catalog.set_config('cosign.test.adjustment_event_one',
    v_result.adjustment_event_id::text, true);

  select * into v_result from public.apply_verified_deal_payment_adjustment_provider_event(
    v_obligation_id, 'local_test', 'refund-reconcile-event-1', 'refund',
    v_now, 1000, v_currency_code, repeat('a', 64)
  );
  if not v_result.duplicate then
    raise exception 'duplicate provider refund produced another wallet allocation';
  end if;

  select * into v_result from public.apply_verified_deal_payment_adjustment_provider_event(
    v_obligation_id, 'local_test', 'chargeback-reconcile-event-2', 'chargeback',
    v_now + interval '1 second', v_amount_minor - 1000,
    v_currency_code, repeat('b', 64)
  );
  if v_result.duplicate or v_result.total_adjusted_minor <> v_amount_minor then
    raise exception 'empty Creator wallet did not assign the remaining loss to Cosign';
  end if;
  perform pg_catalog.set_config('cosign.test.adjustment_event_two',
    v_result.adjustment_event_id::text, true);
end;
$$;

reset role;
do $$
declare
  v_obligation_id uuid := current_setting('cosign.test.adjustment_obligation')::uuid;
  v_deal_id uuid := current_setting('cosign.test.adjustment_deal')::uuid;
  v_creator_id uuid := current_setting('cosign.test.adjustment_creator')::uuid;
  v_event_one bigint := current_setting('cosign.test.adjustment_event_one')::bigint;
  v_event_two bigint := current_setting('cosign.test.adjustment_event_two')::bigint;
  v_recovered bigint;
  v_absorbed bigint;
begin
  select allocation.wallet_recovered_minor, allocation.cosign_absorbed_minor
    into v_recovered, v_absorbed
  from cosign_private.creator_payment_adjustment_allocations allocation
  where allocation.adjustment_event_id = v_event_one;
  if v_recovered <> 500 or v_absorbed <> 500 then
    raise exception 'refund did not split unreserved balance recovery from Cosign shortfall';
  end if;
  if not exists (
      select 1 from cosign_private.creator_wallet_ledger_entries entry
      where entry.source_key = 'creator-payment-adjustment:' || v_event_one::text
        and entry.owner_user_id = v_creator_id
        and entry.amount_minor = -500
        and entry.entry_type = 'creator_payment_reversal'
        and entry.deal_id = v_deal_id) then
    raise exception 'refund did not write the immutable Creator wallet debit';
  end if;
  select allocation.wallet_recovered_minor, allocation.cosign_absorbed_minor
    into v_recovered, v_absorbed
  from cosign_private.creator_payment_adjustment_allocations allocation
  where allocation.adjustment_event_id = v_event_two;
  if v_recovered <> 0 or v_absorbed <> (
      select obligation.amount_minor - 1000
      from public.deal_payment_obligations obligation where obligation.id = v_obligation_id
    ) then
    raise exception 'empty Creator wallet did not assign the remaining loss to Cosign';
  end if;
  if (select count(*) from cosign_private.deal_payment_events event
      where event.obligation_id = v_obligation_id
        and event.event_type in ('funding_refund_recorded', 'funding_chargeback_recorded')) <> 2 then
    raise exception 'provider adjustment did not appear in the append-only deal timeline';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub',
  current_setting('cosign.test.adjustment_creator'), true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.adjustment_deal')::uuid;
begin
  if (select count(*) from public.list_deal_payment_event_history(v_deal_id, null, 50) event
      where event.event_type in ('funding_refund_recorded', 'funding_chargeback_recorded')) <> 2 then
    raise exception 'deal participants cannot read the safe refund/chargeback history';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.sub',
  current_setting('cosign.test.adjustment_brand'), true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.adjustment_deal')::uuid;
begin
  if (select count(*) from public.list_deal_payment_event_history(v_deal_id, null, 50) event
      where event.event_type in ('funding_refund_recorded', 'funding_chargeback_recorded')) <> 2 then
    raise exception 'active Brand owner cannot read the safe refund/chargeback history';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.sub',
  'f9500000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.adjustment_deal')::uuid;
begin
  begin
    perform * from public.list_deal_payment_event_history(v_deal_id, null, 50);
    raise exception 'non-party read a payment adjustment timeline';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;

rollback;
select 'creator_payment_adjustment_reconciliation PASS' as result;

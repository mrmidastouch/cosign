-- Stripe Test receipts fund only simulated withdrawals. The real Wallet
-- retains its combined campaign/referral balance and all original receipts.
begin;

create index creator_wallet_test_withdrawal_source_idx
  on cosign_private.creator_wallet_withdrawal_requests
    (('creator_withdrawal_paid:' || withdrawal_id::text))
  where provider_mode = 'test';

create view cosign_private.creator_wallet_live_ledger_entries as
  select entry.* from cosign_private.creator_wallet_ledger_entries entry
  where entry.entry_type <> 'creator_withdrawal' or not exists (
    select 1 from cosign_private.creator_wallet_withdrawal_requests request
    where request.provider_mode = 'test'
      and 'creator_withdrawal_paid:' || request.withdrawal_id::text = entry.source_key
      and request.owner_user_id is not distinct from entry.owner_user_id
      and request.currency_code = entry.currency_code and -request.amount_minor = entry.amount_minor
  );
revoke all on cosign_private.creator_wallet_live_ledger_entries from public, anon, authenticated, service_role;

-- The exact signed provider event and fee-bound receipt form one simulated
-- credit per obligation. Historical unbound Test events carry no balance.
create view cosign_private.stripe_test_wallet_credits as
  select distinct on (deal.creator_user_id, receipt.currency_code, receipt.obligation_id)
    receipt.provider_event_id, receipt.obligation_id, receipt.payment_intent_id,
    receipt.creator_amount_minor, receipt.amount_minor, receipt.currency_code, receipt.occurred_at,
    deal.creator_user_id, deal.id as deal_id
  from cosign_private.stripe_test_payment_charge_receipts receipt
  join cosign_private.stripe_test_payment_fee_quotes quote
    on quote.quote_id = receipt.quote_id and quote.obligation_id = receipt.obligation_id
      and quote.currency_code = receipt.currency_code and quote.brand_total_minor = receipt.amount_minor
      and quote.creator_amount_minor = receipt.creator_amount_minor
      and quote.cosign_fee_minor = receipt.cosign_fee_minor
      and quote.stripe_processing_fee_minor = receipt.stripe_processing_fee_minor
  join cosign_private.stripe_test_payment_intents intent
    on intent.obligation_id = receipt.obligation_id and intent.payment_intent_id = receipt.payment_intent_id
  join cosign_private.deal_payment_events event
    on event.obligation_id = receipt.obligation_id and event.provider_event_id = receipt.provider_event_id
      and event.provider_code = 'stripe_test' and event.event_type = 'funds_received'
      and event.provider_object_id = receipt.payment_intent_id
      and event.amount_minor = receipt.creator_amount_minor and event.currency_code = receipt.currency_code
      and event.payload_sha256 = receipt.payload_sha256 and event.occurred_at = receipt.occurred_at
  join public.deal_payment_obligations obligation
    on obligation.id = receipt.obligation_id
      and obligation.amount_minor = receipt.creator_amount_minor and obligation.currency_code = receipt.currency_code
  join public.deals deal on deal.id = obligation.deal_id
  order by deal.creator_user_id, receipt.currency_code, receipt.obligation_id,
    receipt.recorded_at, receipt.provider_event_id;
revoke all on cosign_private.stripe_test_wallet_credits from public, anon, authenticated, service_role;

create table cosign_private.stripe_test_wallet_adjustments (
  adjustment_event_id bigint generated always as identity primary key,
  provider_event_id text not null unique check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  charge_event_id text not null references cosign_private.stripe_test_payment_charge_receipts(provider_event_id),
  event_type text not null check (event_type in ('refund', 'chargeback')),
  provider_adjustment_id text not null,
  amount_minor bigint not null check (amount_minor between 1 and 99999999),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (event_type, provider_adjustment_id)
);
create index stripe_test_wallet_adjustments_charge_idx
  on cosign_private.stripe_test_wallet_adjustments(charge_event_id);
alter table cosign_private.stripe_test_wallet_adjustments enable row level security;
revoke all on cosign_private.stripe_test_wallet_adjustments from public, anon, authenticated, service_role;
create trigger stripe_test_wallet_adjustments_immutable
  before update or delete on cosign_private.stripe_test_wallet_adjustments
  for each row execute function cosign_private.reject_stripe_test_payment_fee_quote_mutation();

create function cosign_private.creator_wallet_test_balance(p_owner uuid, p_currency_code text)
returns numeric language sql stable set search_path = '' as $$
  select coalesce((
    select sum(greatest(credit.creator_amount_minor - coalesce(adjustment.amount_minor, 0), 0))
    from cosign_private.stripe_test_wallet_credits credit
    left join lateral (
      select sum(event.amount_minor) as amount_minor
      from cosign_private.stripe_test_wallet_adjustments event
      where event.charge_event_id = credit.provider_event_id
    ) adjustment on true
    where credit.creator_user_id = p_owner and credit.currency_code = p_currency_code
  ), 0) - coalesce((
    select sum(request.amount_minor)
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = p_owner and request.currency_code = p_currency_code
      and request.provider_mode = 'test' and request.status = 'paid'
  ), 0);
$$;

create function cosign_private.creator_wallet_test_unreserved_balance(p_owner uuid, p_currency_code text)
returns numeric language sql stable set search_path = '' as $$
  select cosign_private.creator_wallet_test_balance(p_owner, p_currency_code) - coalesce((
    select sum(request.amount_minor)
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = p_owner and request.currency_code = p_currency_code
      and request.provider_mode = 'test' and request.status = 'requested'
  ), 0);
$$;

create or replace function cosign_private.creator_wallet_unreserved_withdrawal_balance(
  p_owner uuid, p_currency_code text
)
returns numeric language sql stable set search_path = '' as $$
  select (select coalesce(sum(entry.amount_minor), 0)
    from cosign_private.creator_wallet_live_ledger_entries entry
    where entry.owner_user_id = p_owner and entry.currency_code = p_currency_code)
    - (select coalesce(sum(request.amount_minor), 0) from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = p_owner and request.currency_code = p_currency_code
      and request.provider_mode = 'live' and request.status = 'requested');
$$;

create function public.get_my_creator_wallet_test_balances()
returns table (currency_code text, amount_minor bigint)
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_owner);
  if auth.role() is distinct from 'authenticated' then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  if not exists (select 1 from cosign_private.creator_wallet_withdrawal_policy policy
      where policy.singleton and policy.withdrawals_enabled and policy.provider_mode = 'test') then
    return;
  end if;
  return query
    select balances.currency_code, least(9007199254740991, greatest(
      cosign_private.creator_wallet_test_unreserved_balance(v_owner, balances.currency_code), 0
    ))::bigint
    from (select distinct credit.currency_code from cosign_private.stripe_test_wallet_credits credit
      where credit.creator_user_id = v_owner) balances
    order by balances.currency_code;
end;
$$;
revoke all on function public.get_my_creator_wallet_test_balances() from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_test_balances() to authenticated;

-- Keep the existing signed Test webhook contract. Test adjustments require
-- an exact captured Test charge and never enter the real reversal reducers.
create or replace function public.apply_verified_stripe_test_payment_adjustment_provider_event(
  p_provider_event_id text, p_event_type text, p_occurred_at timestamptz,
  p_amount_minor bigint, p_currency_code text, p_payload_sha256 text,
  p_provider_object_id text, p_provider_adjustment_id text
)
returns table (adjustment_event_id bigint, duplicate boolean, total_adjusted_minor bigint)
language plpgsql security definer set search_path = '' as $$
declare
  v_charge cosign_private.stripe_test_wallet_credits%rowtype;
  v_existing cosign_private.stripe_test_wallet_adjustments%rowtype;
  v_duplicate boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'verified_payment_adjustment_service_role_required' using errcode = '42501';
  end if;
  if p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or coalesce(p_event_type, '') not in ('refund', 'chargeback')
      or p_occurred_at is null or not pg_catalog.isfinite(p_occurred_at)
      or p_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
      or p_amount_minor is null or p_amount_minor not between 1 and 99999999
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$'
      or p_provider_object_id is null or p_provider_object_id !~ '^pi_[A-Za-z0-9]+$'
      or p_provider_adjustment_id is null
      or (p_event_type = 'refund' and p_provider_adjustment_id !~ '^re_[A-Za-z0-9]+$')
      or (p_event_type = 'chargeback' and p_provider_adjustment_id !~ '^dp_[A-Za-z0-9]+$') then
    raise exception 'invalid_verified_payment_adjustment' using errcode = '22023';
  end if;
  select * into v_charge from cosign_private.stripe_test_wallet_credits credit
    where credit.payment_intent_id = p_provider_object_id;
  if not found and not exists (select 1 from cosign_private.stripe_test_payment_intents intent
      where intent.payment_intent_id = p_provider_object_id) then
    return;
  end if;
  if v_charge.obligation_id is null or p_currency_code <> v_charge.currency_code or p_amount_minor > v_charge.amount_minor
      or p_occurred_at < v_charge.occurred_at then
    raise exception 'verified_stripe_test_adjustment_charge_mismatch' using errcode = '55000';
  end if;

  -- Serialize adjustments with Test quotes, reservations and payout claims.
  if v_charge.creator_user_id is not null then
    insert into cosign_private.creator_wallet_accounts (owner_user_id, currency_code)
      values (v_charge.creator_user_id, v_charge.currency_code) on conflict do nothing;
    perform 1 from cosign_private.creator_wallet_accounts wallet
      where wallet.owner_user_id = v_charge.creator_user_id and wallet.currency_code = v_charge.currency_code
      for update;
  end if;
  insert into cosign_private.stripe_test_wallet_adjustments (
    provider_event_id, charge_event_id, event_type, provider_adjustment_id,
    amount_minor, payload_sha256, occurred_at
  ) values (
    p_provider_event_id, v_charge.provider_event_id, p_event_type, p_provider_adjustment_id,
    p_amount_minor, p_payload_sha256, p_occurred_at
  ) on conflict do nothing returning * into v_existing;
  v_duplicate := not found;
  if v_duplicate then
    select * into v_existing from cosign_private.stripe_test_wallet_adjustments adjustment
      where adjustment.provider_event_id = p_provider_event_id
      or (adjustment.event_type = p_event_type and adjustment.provider_adjustment_id = p_provider_adjustment_id)
      order by (adjustment.provider_event_id = p_provider_event_id) desc limit 1;
    if v_existing.charge_event_id <> v_charge.provider_event_id or v_existing.event_type <> p_event_type
        or v_existing.provider_adjustment_id <> p_provider_adjustment_id
        or v_existing.amount_minor <> p_amount_minor
        or (v_existing.provider_event_id = p_provider_event_id
          and (v_existing.occurred_at <> p_occurred_at or v_existing.payload_sha256 <> p_payload_sha256)) then
      raise exception 'verified_stripe_test_adjustment_conflict' using errcode = '23505';
    end if;
  else
    insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      values (null, 'stripe_test_wallet_adjustment_applied', 'deal_payment_obligation', v_charge.obligation_id,
        pg_catalog.jsonb_build_object('event_type', p_event_type, 'amount_minor', p_amount_minor));
  end if;
  return query select v_existing.adjustment_event_id, v_duplicate,
    least(v_charge.creator_amount_minor, sum(adjustment.amount_minor))::bigint
    from cosign_private.stripe_test_wallet_adjustments adjustment
    where adjustment.charge_event_id = v_charge.provider_event_id;
end;
$$;

-- Reuse the fee calculations, immutable quote links, and worker retries
-- from the current definitions. Replace their balance selectors explicitly.
do $$
declare
  v_definition text;
  v_old text;
  v_new text;
  v_function regprocedure;
begin
  v_function := 'public.quote_my_creator_wallet_withdrawal(bigint,text)'::regprocedure;
  v_definition := pg_catalog.pg_get_functiondef(v_function);
  v_old := $body$  select coalesce(sum(entry.amount_minor), 0)::numeric into v_balance
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_owner_user_id
      and entry.currency_code = p_currency_code;
  select coalesce(sum(request.amount_minor), 0)::numeric into v_reserved
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner_user_id
      and request.currency_code = p_currency_code
      and request.status = 'requested';$body$;
  v_new := $body$  v_balance := cosign_private.creator_wallet_test_unreserved_balance(v_owner_user_id, p_currency_code);
  v_reserved := 0;$body$;
  if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_test_withdrawal_quote'; end if;
  execute pg_catalog.replace(v_definition, v_old, v_new);

  v_function := 'cosign_private.reserve_creator_wallet_withdrawal(uuid,uuid,text)'::regprocedure;
  v_definition := pg_catalog.pg_get_functiondef(v_function);
  v_old := 'if v_quote.amount_minor > cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, v_quote.currency_code) then';
  v_new := $body$if v_quote.amount_minor > (case when p_mode = 'test'
      then cosign_private.creator_wallet_test_unreserved_balance(v_owner, v_quote.currency_code)
      else cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, v_quote.currency_code)
      end) then$body$;
  if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_wallet_reservation'; end if;
  execute pg_catalog.replace(v_definition, v_old, v_new);

  v_function := 'public.begin_creator_wallet_withdrawal_payout(uuid,uuid,boolean)'::regprocedure;
  v_definition := pg_catalog.pg_get_functiondef(v_function);
  v_old := '  if v_request.payout_state = ''not_started'' then';
  v_new := $body$  if v_request.stripe_transfer_id is null
      and (v_request.payout_state in ('not_started', 'processing')
        or (v_request.payout_state = 'failed' and p_retry_failed)) then
    perform 1 from cosign_private.creator_wallet_accounts wallet
      where wallet.wallet_id = v_request.wallet_id and wallet.owner_user_id = p_owner_user_id for update;
    if not found or cosign_private.creator_wallet_test_unreserved_balance(p_owner_user_id, v_request.currency_code) < 0 then
      raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023';
    end if;
  end if;

$body$ || v_old;
  if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_test_payout_claim'; end if;
  execute pg_catalog.replace(v_definition, v_old, v_new);

  v_function := 'public.apply_verified_deal_payment_adjustment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text,text,text)'::regprocedure;
  v_definition := pg_catalog.pg_get_functiondef(v_function);
  v_old := '  select * into v_obligation from public.deal_payment_obligations obligation';
  v_new := $body$  if p_provider_code = 'stripe_test' then
    raise exception 'stripe_test_adjustment_requires_test_wallet' using errcode = '55000';
  end if;
  $body$ || v_old;
  if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_payment_adjustment_writer'; end if;
  execute pg_catalog.replace(v_definition, v_old, v_new);

  foreach v_function in array array[
    'public.get_my_creator_wallet_snapshot()'::regprocedure,
    'public.get_my_creator_wallet_overview()'::regprocedure,
    'public.list_my_creator_wallet_activity(text,timestamptz,uuid,integer)'::regprocedure,
    'public.get_referral_dashboard()'::regprocedure,
    'cosign_private.referral_reversal_available_balance(uuid,text)'::regprocedure,
    'cosign_private.reconcile_creator_payment_adjustment()'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_function);
    v_old := 'from cosign_private.creator_wallet_ledger_entries';
    if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_live_wallet_reader: %', v_function; end if;
    v_definition := pg_catalog.replace(v_definition, v_old, 'from cosign_private.creator_wallet_live_ledger_entries');
    if v_function in ('public.get_my_creator_wallet_overview()'::regprocedure,
        'cosign_private.reconcile_creator_payment_adjustment()'::regprocedure) then
      v_old := 'request.status = ''requested''';
      if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_live_wallet_holds: %', v_function; end if;
      v_definition := pg_catalog.replace(v_definition, v_old, 'request.provider_mode = ''live'' and ' || v_old);
    elsif v_function = 'cosign_private.referral_reversal_available_balance(uuid,text)'::regprocedure then
      v_old := 'withdrawal.status = ''requested''';
      if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_referral_wallet_holds'; end if;
      v_definition := pg_catalog.replace(v_definition, v_old, 'withdrawal.provider_mode = ''live'' and ' || v_old);
    end if;
    if v_function = 'public.get_my_creator_wallet_overview()'::regprocedure then
      v_old := 'where deal.creator_user_id = v_owner and obligation.funding_status in (''not_received'', ''received'')';
      if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_wallet_clearing_selector'; end if;
      v_definition := pg_catalog.replace(v_definition, v_old, v_old ||
        chr(10) || '      and not cosign_private.deal_payment_has_stripe_test_receipt(obligation.id)');
    elsif v_function = 'public.list_my_creator_wallet_activity(text,timestamptz,uuid,integer)'::regprocedure then
      v_old := 'where request.owner_user_id = v_owner';
      if pg_catalog.strpos(v_definition, v_old) = 0 then raise exception 'unexpected_live_withdrawal_activity_selector'; end if;
      v_definition := pg_catalog.replace(v_definition, v_old, v_old || ' and request.provider_mode = ''live''');
    end if;
    execute v_definition;
  end loop;
end;
$$;

revoke all on function cosign_private.creator_wallet_test_balance(uuid,text),
  cosign_private.creator_wallet_test_unreserved_balance(uuid,text)
  from public, anon, authenticated, service_role;

commit;

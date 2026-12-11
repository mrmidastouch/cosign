-- Resolve a partial card refund before clearance using signed refund evidence,
-- processor balance proof, and an expressly enabled signed agreement policy.
begin;

create table cosign_private.stripe_live_partial_refund_policies (
  policy_version text primary key references cosign_private.stripe_live_signing_policies(policy_version),
  enabled boolean not null default false
);

create table cosign_private.stripe_live_partial_refund_checks (
  quote_id uuid primary key references cosign_private.stripe_live_payment_charge_receipts(quote_id),
  next_check_at timestamptz not null
);

create table cosign_private.stripe_live_partial_refund_clearance_receipts (
  quote_id uuid primary key references cosign_private.stripe_live_payment_charge_receipts(quote_id),
  policy_version text not null references cosign_private.stripe_live_partial_refund_policies(policy_version),
  balance_transaction_id text not null unique check (balance_transaction_id ~ '^txn_[A-Za-z0-9]+$'),
  refunds jsonb not null check (jsonb_typeof(refunds) = 'array'),
  refunded_gross_minor bigint not null check (refunded_gross_minor > 0),
  refunded_principal_minor bigint not null check (refunded_principal_minor >= 0),
  refund_debit_minor bigint not null check (refund_debit_minor > 0),
  remaining_balance_minor bigint not null check (remaining_balance_minor > 0),
  remaining_principal_minor bigint not null check (
    remaining_principal_minor > 0 and remaining_principal_minor <= remaining_balance_minor
  ),
  checked_at timestamptz not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$')
);

alter table cosign_private.stripe_live_partial_refund_policies enable row level security;
alter table cosign_private.stripe_live_partial_refund_checks enable row level security;
alter table cosign_private.stripe_live_partial_refund_clearance_receipts enable row level security;
revoke all on cosign_private.stripe_live_partial_refund_policies, cosign_private.stripe_live_partial_refund_checks,
  cosign_private.stripe_live_partial_refund_clearance_receipts from public, anon, authenticated, service_role;
create trigger stripe_live_partial_refund_clearance_immutable
  before update or delete on cosign_private.stripe_live_partial_refund_clearance_receipts
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();

create function cosign_private.is_reconciled_stripe_live_prerelease_refund(p_quote_id uuid, p_provider_event_id text)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from cosign_private.stripe_live_partial_refund_clearance_receipts proof
    join cosign_private.stripe_live_payment_reversal_receipts receipt on receipt.quote_id = proof.quote_id
    where proof.quote_id = p_quote_id and receipt.event_type = 'refund' and not receipt.was_cleared
      and receipt.canonical_event_id = p_provider_event_id
      and proof.refunds @> pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'refund_id', receipt.provider_adjustment_id
      ))
  );
$$;
revoke all on function cosign_private.is_reconciled_stripe_live_prerelease_refund(uuid,text)
  from public, anon, authenticated, service_role;

create function public.claim_stripe_live_partial_refund_clearance(p_limit integer)
returns table (
  obligation_id uuid, quote_id uuid, payment_intent_id text, charge_id text,
  brand_total_minor bigint, creator_amount_minor bigint, currency_code text, refunded_gross_minor bigint
)
language plpgsql security definer set search_path = '' as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_clearance_service_role_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit not between 1 and 5 then
    raise exception 'invalid_stripe_live_payment_clearance_limit' using errcode = '22023';
  end if;
  if not exists (select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled for share) then
    return;
  end if;

  return query with candidates as materialized (
    select quote.quote_id, refunds.total_gross
    from cosign_private.stripe_live_payment_quotes quote
    join public.deal_payment_obligations obligation on obligation.id = quote.obligation_id
    join public.contract_versions contract on contract.deal_id = obligation.deal_id
      and contract.version = obligation.contract_version
    join cosign_private.stripe_live_partial_refund_policies policy
      on policy.policy_version = contract.signing_policy_version and policy.enabled
    left join cosign_private.stripe_live_partial_refund_checks checked on checked.quote_id = quote.quote_id
    cross join lateral (
      select sum(receipt.gross_minor)::bigint as total_gross, count(*) as refund_count,
        bool_and(receipt.event_type = 'refund' and not receipt.was_cleared) as refunds_only
      from cosign_private.stripe_live_payment_reversal_receipts receipt where receipt.quote_id = quote.quote_id
    ) refunds
    where obligation.funding_status = 'received' and refunds.refunds_only
      and refunds.refund_count between 1 and 25
      and refunds.total_gross < quote.brand_total_minor
      and (checked.next_check_at is null or checked.next_check_at <= v_now)
      and cosign_private.stripe_live_payment_capture_matches(quote.quote_id, obligation.processor_funds_received_at)
    order by checked.next_check_at nulls first, quote.quote_id
    limit p_limit for update of obligation skip locked
  ), claimed as (
    insert into cosign_private.stripe_live_partial_refund_checks as checked (quote_id, next_check_at)
    select candidate.quote_id, v_now + interval '15 minutes' from candidates candidate
    on conflict on constraint stripe_live_partial_refund_checks_pkey do update set next_check_at = excluded.next_check_at
      where checked.next_check_at <= v_now
    returning checked.quote_id
  )
  select quote.obligation_id, quote.quote_id, binding.payment_intent_id, captured.charge_id,
    quote.brand_total_minor, quote.amount_minor, quote.currency_code, candidate.total_gross
  from claimed
  join candidates candidate on candidate.quote_id = claimed.quote_id
  join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = claimed.quote_id
  join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = claimed.quote_id
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = claimed.quote_id;
end;
$$;

-- Reuse established clearance and Wallet accounting. The transition permits
-- a partial case only with its separate proved reconciliation snapshot, and
-- the original visible refund event keeps its place in the deal timeline.
do $$
declare
  v_body text;
  v_clause text;
begin
  v_body := pg_catalog.pg_get_functiondef('cosign_private.require_stripe_live_payment_funding_evidence()'::regprocedure);
  v_clause := $match$and not exists (select 1 from cosign_private.stripe_live_payment_reversal_receipts reversal
        where reversal.quote_id = v_quote.quote_id) then$match$;
  if pg_catalog.strpos(v_body, v_clause) = 0 then raise exception 'unexpected_live_funding_guard'; end if;
  execute replace(v_body, v_clause, $replacement$and (not exists (
        select 1 from cosign_private.stripe_live_payment_reversal_receipts reversal where reversal.quote_id = v_quote.quote_id
      ) or exists (
        select 1 from cosign_private.stripe_live_partial_refund_clearance_receipts proof
        join cosign_private.stripe_live_payment_clearance_receipts clearing on clearing.quote_id = proof.quote_id
          and clearing.balance_transaction_id = proof.balance_transaction_id and clearing.checked_at = proof.checked_at
        where proof.quote_id = v_quote.quote_id and proof.checked_at = new.processor_funds_cleared_at
      )) then$replacement$);

  v_body := pg_catalog.pg_get_functiondef('cosign_private.require_stripe_live_adjustment_evidence()'::regprocedure);
  v_clause := 'where receipt.quote_id = v_quote_id and receipt.was_cleared';
  if pg_catalog.strpos(v_body, v_clause) = 0 then raise exception 'unexpected_live_adjustment_guard'; end if;
  execute replace(v_body, v_clause, $replacement$where receipt.quote_id = v_quote_id
      and (receipt.was_cleared or cosign_private.is_reconciled_stripe_live_prerelease_refund(
        v_quote_id, receipt.canonical_event_id
      ))$replacement$);

  v_body := pg_catalog.pg_get_functiondef('cosign_private.reconcile_creator_payment_adjustment()'::regprocedure);
  v_clause := $match$  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, provider_code, provider_event_id,
    amount_minor, currency_code, payload_sha256, occurred_at, recorded_at
  ) values (
    new.obligation_id,
    case new.event_type when 'refund' then 'funding_refund_recorded'
      else 'funding_chargeback_recorded' end,
    new.provider_code, new.provider_event_id, new.amount_minor,
    new.currency_code, new.payload_sha256, new.occurred_at, new.recorded_at
  );$match$;
  if pg_catalog.strpos(v_body, v_clause) = 0 then raise exception 'unexpected_payment_adjustment_timeline'; end if;
  execute replace(v_body, v_clause, $replacement$  if not (new.provider_code = 'stripe_live' and exists (
    select 1 from cosign_private.stripe_live_payment_quotes quote
    where quote.obligation_id = new.obligation_id and cosign_private.is_reconciled_stripe_live_prerelease_refund(
      quote.quote_id, new.provider_event_id
    )
  )) then
    insert into cosign_private.deal_payment_events (
      obligation_id, event_type, provider_code, provider_event_id,
      amount_minor, currency_code, payload_sha256, occurred_at, recorded_at
    ) values (
      new.obligation_id,
      case new.event_type when 'refund' then 'funding_refund_recorded'
        else 'funding_chargeback_recorded' end,
      new.provider_code, new.provider_event_id, new.amount_minor,
      new.currency_code, new.payload_sha256, new.occurred_at, new.recorded_at
    );
  end if;$replacement$);

  v_body := pg_catalog.pg_get_functiondef('public.get_my_stripe_live_checkout_status(uuid,uuid,uuid,text)'::regprocedure);
  v_clause := 'and receipt.was_cleared = (v_obligation.funding_status = ''cleared''))';
  if pg_catalog.strpos(v_body, v_clause) = 0 then raise exception 'unexpected_live_checkout_reversal_proof'; end if;
  execute replace(v_body, v_clause, $replacement$and (
            receipt.was_cleared = (v_obligation.funding_status = 'cleared')
            or (v_obligation.funding_status = 'cleared' and cosign_private.is_reconciled_stripe_live_prerelease_refund(
              p_quote_id, receipt.canonical_event_id
            ))
          ))$replacement$);
end;
$$;

create function public.apply_verified_stripe_live_partial_refund_clearance(
  p_quote_id uuid, p_charge_id text, p_balance_transaction_id text,
  p_gross_minor bigint, p_fee_minor bigint, p_net_minor bigint, p_currency_code text,
  p_available_at timestamptz, p_checked_at timestamptz, p_payload_sha256 text, p_refunds jsonb
)
returns table (obligation_id uuid, funding_status text, payment_version integer, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_prior cosign_private.stripe_live_partial_refund_clearance_receipts%rowtype;
  v_receipt cosign_private.stripe_live_payment_reversal_receipts%rowtype;
  v_policy text;
  v_refunds jsonb;
  v_refund_count integer;
  v_matches integer;
  v_refunded_gross bigint;
  v_refunded_principal bigint;
  v_refund_debit bigint;
  v_adjustment_id bigint;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_clearance_service_role_required' using errcode = '42501';
  end if;
  if p_refunds is null or pg_catalog.jsonb_typeof(p_refunds) <> 'array' then
    raise exception 'invalid_stripe_live_partial_refund_clearance' using errcode = '22023';
  end if;
  v_refund_count := pg_catalog.jsonb_array_length(p_refunds);
  if v_refund_count not between 1 and 25 or p_net_minor is null or p_checked_at is null
      or exists (select 1 from pg_catalog.jsonb_array_elements(p_refunds) refund
        where pg_catalog.jsonb_typeof(refund) <> 'object'
          or not (refund ?& array['refund_id','balance_transaction_id','gross_minor','net_debit_minor','available_at'])
          or refund - array['refund_id','balance_transaction_id','gross_minor','net_debit_minor','available_at'] <> '{}'::jsonb
          or coalesce(refund->>'refund_id','') !~ '^re_[A-Za-z0-9]+$'
          or coalesce(refund->>'balance_transaction_id','') !~ '^txn_[A-Za-z0-9]+$'
          or pg_catalog.jsonb_typeof(refund->'gross_minor') <> 'number'
          or coalesce(refund->>'gross_minor','') !~ '^[1-9][0-9]{0,7}$'
          or pg_catalog.jsonb_typeof(refund->'net_debit_minor') <> 'number'
          or coalesce(refund->>'net_debit_minor','') !~ '^[1-9][0-9]{0,7}$'
          or coalesce(refund->>'available_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T') then
    raise exception 'invalid_stripe_live_partial_refund_clearance' using errcode = '22023';
  end if;
  select pg_catalog.jsonb_agg(refund order by refund->>'refund_id') into v_refunds
    from pg_catalog.jsonb_array_elements(p_refunds) refund;

  select quote.* into v_quote from cosign_private.stripe_live_payment_quotes quote
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = quote.quote_id
  where quote.quote_id = p_quote_id and captured.charge_id = p_charge_id;
  if not found or v_quote.brand_total_minor is distinct from p_gross_minor
      or v_quote.currency_code is distinct from p_currency_code then
    raise exception 'stripe_live_partial_refund_mismatch' using errcode = '55000';
  end if;
  select deal.* into strict v_deal from public.deals deal
    join public.deal_payment_obligations obligation on obligation.deal_id = deal.id
    where obligation.id = v_quote.obligation_id for update of deal;
  select obligation.* into strict v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_quote.obligation_id for update;
  select proof.* into v_prior from cosign_private.stripe_live_partial_refund_clearance_receipts proof
    where proof.quote_id = p_quote_id;
  if found then
    if v_prior.refunds <> v_refunds or v_prior.balance_transaction_id is distinct from p_balance_transaction_id
        or p_net_minor - v_prior.refund_debit_minor <> v_prior.remaining_balance_minor then
      raise exception 'stripe_live_partial_refund_clearance_conflict' using errcode = '23505';
    end if;
    -- The ordinary reducer also checks the immutable gross, fee, net and available timestamp.
    return query select * from public.apply_verified_stripe_live_payment_clearance(
      p_quote_id, p_charge_id, p_balance_transaction_id, p_gross_minor, p_fee_minor, p_net_minor,
      p_currency_code, p_available_at, p_checked_at, p_payload_sha256
    );
    return;
  end if;
  if v_obligation.funding_status <> 'received' then
    raise exception 'stripe_live_partial_refund_mismatch' using errcode = '55000';
  end if;
  select policy.policy_version into v_policy from public.contract_versions contract
  join cosign_private.stripe_live_partial_refund_policies policy on policy.policy_version = contract.signing_policy_version
  where contract.deal_id = v_deal.id and contract.version = v_obligation.contract_version
    and contract.state = 'signed' and contract.signed_at is not null and policy.enabled for share of policy;
  if not found then
    raise exception 'stripe_live_partial_refund_not_configured' using errcode = '55000';
  end if;

  select count(*), sum(receipt.gross_minor), sum(receipt.principal_minor), sum(provider.net_debit_minor)
  into v_matches, v_refunded_gross, v_refunded_principal, v_refund_debit
  from pg_catalog.jsonb_to_recordset(v_refunds) as provider (
    refund_id text, balance_transaction_id text, gross_minor bigint, net_debit_minor bigint, available_at timestamptz
  )
  join cosign_private.stripe_live_payment_reversal_receipts receipt
    on receipt.provider_adjustment_id = provider.refund_id and receipt.quote_id = p_quote_id
      and receipt.event_type = 'refund' and not receipt.was_cleared and receipt.gross_minor = provider.gross_minor
  join cosign_private.stripe_live_payment_reversal_deliveries delivery
    on delivery.provider_event_id = receipt.canonical_event_id
      and delivery.provider_adjustment_id = receipt.provider_adjustment_id
      and delivery.occurred_at = receipt.occurred_at and delivery.payload_sha256 = receipt.payload_sha256
  join cosign_private.deal_payment_events event
    on event.provider_event_id = receipt.canonical_event_id and event.provider_code = 'stripe_live'
      and event.obligation_id = v_obligation.id and event.event_type = 'funding_refund_recorded'
      and event.amount_minor = receipt.gross_minor and event.currency_code = v_quote.currency_code
      and event.occurred_at = receipt.occurred_at and event.payload_sha256 = receipt.payload_sha256
  where pg_catalog.isfinite(provider.available_at) and provider.available_at <= p_checked_at
    and provider.balance_transaction_id <> p_balance_transaction_id and receipt.occurred_at <= p_checked_at;
  if v_matches <> v_refund_count or v_matches <> (
      select count(*) from cosign_private.stripe_live_payment_reversal_receipts receipt where receipt.quote_id = p_quote_id
    ) or v_refund_count <> (select count(distinct refund->>'refund_id') from pg_catalog.jsonb_array_elements(v_refunds) refund)
      or v_refund_count <> (select count(distinct refund->>'balance_transaction_id')
        from pg_catalog.jsonb_array_elements(v_refunds) refund)
      or v_refunded_gross >= v_quote.brand_total_minor
      or v_refunded_principal <> v_quote.amount_minor * v_refunded_gross / v_quote.brand_total_minor then
    raise exception 'stripe_live_partial_refund_mismatch' using errcode = '55000';
  end if;
  if p_net_minor - v_refund_debit < v_quote.amount_minor - v_refunded_principal then
    raise exception 'stripe_live_partial_refund_net_insufficient' using errcode = '55000';
  end if;

  -- Lock in the order used by the adjustment allocator before the normal
  -- credit trigger takes the Wallet lock. No outside transaction sees the
  -- gross credit without the matching debits committed in this transaction.
  perform request.withdrawal_id from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_deal.creator_user_id and request.currency_code = v_quote.currency_code
      and request.status = 'requested' order by request.withdrawal_id for update;

  insert into cosign_private.stripe_live_partial_refund_clearance_receipts (
    quote_id, policy_version, balance_transaction_id, refunds, refunded_gross_minor, refunded_principal_minor,
    refund_debit_minor, remaining_balance_minor, remaining_principal_minor, checked_at, payload_sha256
  ) values (
    p_quote_id, v_policy, p_balance_transaction_id, v_refunds, v_refunded_gross, v_refunded_principal,
    v_refund_debit, p_net_minor - v_refund_debit, v_quote.amount_minor - v_refunded_principal,
    p_checked_at, p_payload_sha256
  );

  perform * from public.apply_verified_stripe_live_payment_clearance(
    p_quote_id, p_charge_id, p_balance_transaction_id, p_gross_minor, p_fee_minor, p_net_minor,
    p_currency_code, p_available_at, p_checked_at, p_payload_sha256
  );
  for v_receipt in select receipt.* from cosign_private.stripe_live_payment_reversal_receipts receipt
    where receipt.quote_id = p_quote_id and receipt.principal_minor > 0
    order by receipt.occurred_at, receipt.provider_adjustment_id loop
    insert into cosign_private.deal_payment_adjustment_events (
      obligation_id, event_type, provider_code, provider_event_id, amount_minor, currency_code, payload_sha256, occurred_at
    ) values (
      v_obligation.id, 'refund', 'stripe_live', v_receipt.canonical_event_id, v_receipt.principal_minor,
      v_quote.currency_code, v_receipt.payload_sha256, v_receipt.occurred_at
    ) returning event_id into v_adjustment_id;
    if not exists (select 1 from cosign_private.creator_payment_adjustment_allocations allocation
      where allocation.adjustment_event_id = v_adjustment_id and allocation.wallet_recovered_minor = v_receipt.principal_minor
        and allocation.cosign_absorbed_minor = 0) then
      raise exception 'stripe_live_partial_refund_allocation_unavailable' using errcode = '55000';
    end if;
    perform cosign_private.reconcile_referral_rewards_for_deal(v_deal.id, v_adjustment_id);
  end loop;
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
    values (null, 'stripe_live_partial_refund_clearance_applied', 'deal_payment_obligation', v_obligation.id,
      pg_catalog.jsonb_build_object('policy_version', v_policy, 'refunded_gross_minor', v_refunded_gross,
        'refunded_principal_minor', v_refunded_principal, 'remaining_principal_minor',
        v_quote.amount_minor - v_refunded_principal));
  delete from cosign_private.stripe_live_partial_refund_checks checked where checked.quote_id = p_quote_id;
  return query select obligation.id, obligation.funding_status, obligation.version, false
    from public.deal_payment_obligations obligation where obligation.id = v_obligation.id;
end;
$$;

revoke all on function public.claim_stripe_live_partial_refund_clearance(integer),
  public.apply_verified_stripe_live_partial_refund_clearance(
    uuid,text,text,bigint,bigint,bigint,text,timestamptz,timestamptz,text,jsonb
  ) from public, anon, authenticated;
grant execute on function public.claim_stripe_live_partial_refund_clearance(integer),
  public.apply_verified_stripe_live_partial_refund_clearance(
    uuid,text,text,bigint,bigint,bigint,text,timestamptz,timestamptz,text,jsonb
  ) to service_role;

commit;

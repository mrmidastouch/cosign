-- Reconcile signed live refunds and final lost disputes against the exact
-- captured charge. Provider gross and Creator principal are recorded separately.

begin;

create table cosign_private.stripe_live_payment_reversal_receipts (
  provider_adjustment_id text primary key,
  quote_id uuid not null references cosign_private.stripe_live_payment_charge_receipts(quote_id) on delete restrict,
  event_type text not null check (
    (event_type = 'refund' and provider_adjustment_id ~ '^re_[A-Za-z0-9]+$')
    or (event_type = 'chargeback' and provider_adjustment_id ~ '^(dp|du)_[A-Za-z0-9]+$')
  ),
  canonical_event_id text not null unique check (canonical_event_id ~ '^evt_[A-Za-z0-9]+$'),
  occurred_at timestamptz not null check (pg_catalog.isfinite(occurred_at)),
  gross_minor bigint not null check (gross_minor between 1 and 99999999),
  principal_minor bigint not null check (principal_minor between 0 and gross_minor),
  was_cleared boolean not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$')
);
create index stripe_live_payment_reversal_quote_idx
  on cosign_private.stripe_live_payment_reversal_receipts(quote_id);

create table cosign_private.stripe_live_payment_reversal_deliveries (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  provider_adjustment_id text not null references cosign_private.stripe_live_payment_reversal_receipts(provider_adjustment_id)
    on delete restrict,
  occurred_at timestamptz not null check (pg_catalog.isfinite(occurred_at)),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$')
);

alter table cosign_private.stripe_live_payment_reversal_receipts enable row level security;
alter table cosign_private.stripe_live_payment_reversal_deliveries enable row level security;
revoke all on cosign_private.stripe_live_payment_reversal_receipts,
  cosign_private.stripe_live_payment_reversal_deliveries from public, anon, authenticated, service_role;
create trigger stripe_live_payment_reversal_receipts_immutable
  before update or delete on cosign_private.stripe_live_payment_reversal_receipts
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();
create trigger stripe_live_payment_reversal_deliveries_immutable
  before update or delete on cosign_private.stripe_live_payment_reversal_deliveries
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();

alter table cosign_private.deal_payment_events
  drop constraint deal_payment_event_stripe_live_reference,
  add constraint deal_payment_event_stripe_live_reference check (
    provider_code is distinct from 'stripe_live'
    or (event_type in ('funds_received', 'funds_cleared', 'funding_returned_to_brand')
      and provider_object_id is not null and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
    or (event_type in ('funding_refund_recorded', 'funding_chargeback_recorded') and provider_object_id is null)
  );

-- The generic adjustment path must not apply an unrelated processor event to
-- a Stripe Live charge, or book a Live event without its exact private proof.
create function cosign_private.require_stripe_live_adjustment_evidence()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_quote_id uuid;
begin
  select quote.quote_id into v_quote_id from cosign_private.stripe_live_payment_quotes quote
    where quote.obligation_id = new.obligation_id;
  if v_quote_id is null and new.provider_code <> 'stripe_live' then return new; end if;
  if new.provider_code = 'stripe_live' and exists (
    select 1 from cosign_private.stripe_live_payment_reversal_receipts receipt
    join cosign_private.stripe_live_payment_reversal_deliveries delivery
      on delivery.provider_event_id = receipt.canonical_event_id
      and delivery.provider_adjustment_id = receipt.provider_adjustment_id
      and delivery.occurred_at = receipt.occurred_at and delivery.payload_sha256 = receipt.payload_sha256
    join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = receipt.quote_id
    where receipt.quote_id = v_quote_id and receipt.was_cleared
      and receipt.canonical_event_id = new.provider_event_id and receipt.event_type = new.event_type
      and receipt.principal_minor = new.amount_minor and quote.currency_code = new.currency_code
      and receipt.occurred_at = new.occurred_at and receipt.payload_sha256 = new.payload_sha256
  ) then return new; end if;
  raise exception 'stripe_live_payment_adjustment_evidence_required' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.require_stripe_live_adjustment_evidence()
  from public, anon, authenticated, service_role;
create trigger deal_payment_adjustment_stripe_live_guard
  before insert on cosign_private.deal_payment_adjustment_events
  for each row execute function cosign_private.require_stripe_live_adjustment_evidence();

create function cosign_private.referral_reversal_available_balance(p_owner_id uuid, p_currency_code text)
returns bigint language plpgsql set search_path = '' as $$
declare
  v_balance numeric;
  v_reserved numeric;
begin
  -- Match the Creator adjustment reducer's lock order against payout execution.
  perform 1 from cosign_private.creator_wallet_withdrawal_requests withdrawal
  where withdrawal.owner_user_id = p_owner_id and withdrawal.currency_code = p_currency_code
    and withdrawal.status = 'requested'
  order by withdrawal.withdrawal_id for update;
  perform 1 from cosign_private.creator_wallet_accounts wallet
  where wallet.owner_user_id = p_owner_id and wallet.currency_code = p_currency_code for update;

  select coalesce(sum(entry.amount_minor), 0) into v_balance
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = p_owner_id and entry.currency_code = p_currency_code;
  select coalesce(sum(withdrawal.amount_minor), 0) into v_reserved
    from cosign_private.creator_wallet_withdrawal_requests withdrawal
    where withdrawal.owner_user_id = p_owner_id and withdrawal.currency_code = p_currency_code
      and withdrawal.status = 'requested';
  return least(greatest(v_balance - v_reserved, 0), 9007199254740991)::bigint;
end;
$$;
revoke all on function cosign_private.referral_reversal_available_balance(uuid, text)
  from public, anon, authenticated, service_role;

-- Preserve the existing referral adjustment calculations and recipient locks.
-- Replace only the historical total-balance recovery calculation.
do $$
declare
  v_old constant text := $fragment$select coalesce(sum(entry.amount_minor), 0)::bigint into v_wallet_balance
        from cosign_private.creator_wallet_ledger_entries entry
        where entry.owner_user_id = v_reward.receiver_user_id
          and entry.currency_code = v_reward.currency_code;$fragment$;
  v_new constant text := $fragment$v_wallet_balance := cosign_private.referral_reversal_available_balance(
          v_reward.receiver_user_id, v_reward.currency_code
        );$fragment$;
  v_definition text := pg_catalog.pg_get_functiondef(
    'cosign_private.reconcile_referral_rewards_for_deal(uuid,bigint)'::regprocedure
  );
begin
  if (pg_catalog.length(v_definition) - pg_catalog.length(pg_catalog.replace(v_definition, v_old, '')))
      <> pg_catalog.length(v_old) then
    raise exception 'referral_reversal_balance_definition_mismatch';
  end if;
  execute pg_catalog.replace(v_definition, v_old, v_new);
end;
$$;

create or replace function cosign_private.require_stripe_live_payment_funding_evidence()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
begin
  select * into v_quote from cosign_private.stripe_live_payment_quotes quote
    where quote.obligation_id = new.id;
  if v_quote.quote_id is null then return new; end if;

  if old.funding_status = 'not_received' and new.funding_status = 'received'
      and cosign_private.stripe_live_payment_capture_matches(v_quote.quote_id, new.processor_funds_received_at) then
    return new;
  end if;
  if old.funding_status = 'received' and new.funding_status = 'cleared'
      and cosign_private.stripe_live_payment_clearance_matches(v_quote.quote_id, new.processor_funds_cleared_at)
      and not exists (select 1 from cosign_private.stripe_live_payment_reversal_receipts reversal
        where reversal.quote_id = v_quote.quote_id) then
    return new;
  end if;
  if old.funding_status = 'received' and new.funding_status = 'returned'
      and (select coalesce(sum(reversal.gross_minor), 0)
        from cosign_private.stripe_live_payment_reversal_receipts reversal
        where reversal.quote_id = v_quote.quote_id and not reversal.was_cleared) >= v_quote.brand_total_minor
      and exists (
        select 1 from cosign_private.deal_payment_events event
        join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = v_quote.quote_id
        where event.obligation_id = new.id and event.event_type = 'funding_returned_to_brand'
          and event.provider_code = 'stripe_live' and event.provider_object_id = binding.payment_intent_id
          and event.occurred_at = new.processor_funds_returned_at
          and event.amount_minor = new.amount_minor and event.currency_code = new.currency_code
      ) then return new; end if;
  raise exception 'stripe_live_payment_funding_evidence_required' using errcode = '55000';
end;
$$;

create function public.apply_verified_stripe_live_payment_reversal(
  p_charge_id text, p_payment_intent_id text, p_provider_adjustment_id text, p_event_type text,
  p_provider_event_id text, p_occurred_at timestamptz, p_gross_minor bigint, p_currency_code text, p_payload_sha256 text
)
returns table (obligation_id uuid, funding_status text, ignored boolean, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_binding cosign_private.stripe_live_payment_intent_bindings%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_receipt cosign_private.stripe_live_payment_reversal_receipts%rowtype;
  v_delivery cosign_private.stripe_live_payment_reversal_deliveries%rowtype;
  v_previous_gross bigint;
  v_adjusted_gross bigint;
  v_principal bigint;
  v_latest_at timestamptz;
  v_adjustment_id bigint;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_reversal_service_role_required' using errcode = '42501';
  end if;
  if p_charge_id is null or p_charge_id !~ '^ch_[A-Za-z0-9]+$'
      or (p_payment_intent_id is not null and p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$')
      or p_event_type is null or p_event_type not in ('refund', 'chargeback')
      or p_provider_adjustment_id is null
      or (p_event_type = 'refund' and p_provider_adjustment_id !~ '^re_[A-Za-z0-9]+$')
      or (p_event_type = 'chargeback' and p_provider_adjustment_id !~ '^(dp|du)_[A-Za-z0-9]+$')
      or p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or p_occurred_at is null or not pg_catalog.isfinite(p_occurred_at)
      or p_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
      or p_gross_minor is null or p_gross_minor not between 1 and 99999999
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_stripe_live_payment_reversal' using errcode = '22023';
  end if;

  select quote.* into v_quote from cosign_private.stripe_live_payment_quotes quote
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = quote.quote_id
  where captured.charge_id = p_charge_id;
  if not found then
    if exists (select 1 from cosign_private.stripe_live_payment_reversal_deliveries delivery
        where delivery.provider_event_id = p_provider_event_id)
        or exists (select 1 from cosign_private.stripe_live_payment_reversal_receipts receipt
          where receipt.provider_adjustment_id = p_provider_adjustment_id) then
      raise exception 'stripe_live_payment_reversal_conflict' using errcode = '23505';
    end if;
    if exists (select 1 from cosign_private.stripe_live_payment_intent_bindings binding
        join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = binding.quote_id
        where binding.payment_intent_id = p_payment_intent_id) then
      raise exception 'stripe_live_payment_reversal_mismatch' using errcode = '55000';
    end if;
    if p_payment_intent_id is null or exists (
      select 1 from cosign_private.stripe_live_payment_intent_bindings binding
      where binding.payment_intent_id = p_payment_intent_id
    ) then
      -- Retry when Stripe has notified us before delivering the capture for a
      -- known intent, or when a missing intent cannot identify a foreign charge.
      raise exception 'stripe_live_payment_reversal_capture_unavailable' using errcode = '55000';
    end if;
    return query select null::uuid, null::text, true, false;
    return;
  end if;

  select * into strict v_binding from cosign_private.stripe_live_payment_intent_bindings binding
    where binding.quote_id = v_quote.quote_id;
  perform 1 from public.deals deal
    join public.deal_payment_obligations obligation on obligation.deal_id = deal.id
    where obligation.id = v_quote.obligation_id for update of deal;
  select * into strict v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_quote.obligation_id for update;
  if (p_payment_intent_id is not null and p_payment_intent_id <> v_binding.payment_intent_id)
      or p_currency_code <> v_quote.currency_code or p_gross_minor > v_quote.brand_total_minor
      or v_obligation.contract_version <> v_quote.contract_version
      or v_obligation.amount_minor <> v_quote.amount_minor or v_obligation.currency_code <> v_quote.currency_code
      or v_obligation.funding_status not in ('received', 'cleared', 'returned')
      or not cosign_private.stripe_live_payment_capture_matches(v_quote.quote_id, v_obligation.processor_funds_received_at)
      or (v_obligation.funding_status = 'cleared' and not cosign_private.stripe_live_payment_clearance_matches(
        v_quote.quote_id, v_obligation.processor_funds_cleared_at))
      or p_occurred_at < pg_catalog.date_trunc('second', v_obligation.processor_funds_received_at) then
    raise exception 'stripe_live_payment_reversal_mismatch' using errcode = '55000';
  end if;

  select * into v_receipt from cosign_private.stripe_live_payment_reversal_receipts receipt
    where receipt.provider_adjustment_id = p_provider_adjustment_id;
  if found and (v_receipt.quote_id <> v_quote.quote_id or v_receipt.event_type <> p_event_type
      or v_receipt.gross_minor <> p_gross_minor) then
    raise exception 'stripe_live_payment_reversal_conflict' using errcode = '23505';
  end if;
  select * into v_delivery from cosign_private.stripe_live_payment_reversal_deliveries delivery
    where delivery.provider_event_id = p_provider_event_id;
  if found then
    if v_delivery.provider_adjustment_id <> p_provider_adjustment_id or v_delivery.occurred_at <> p_occurred_at
        or v_delivery.payload_sha256 <> p_payload_sha256 then
      raise exception 'stripe_live_payment_reversal_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status, false, true;
    return;
  end if;

  if not exists (select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled for share) then
    raise exception 'stripe_live_payment_reversal_not_configured' using errcode = '55000';
  end if;

  if v_receipt.provider_adjustment_id is null then
    select least(v_quote.brand_total_minor, coalesce(sum(receipt.gross_minor), 0))::bigint,
      greatest(p_occurred_at, max(receipt.occurred_at))
    into v_previous_gross, v_latest_at from cosign_private.stripe_live_payment_reversal_receipts receipt
      where receipt.quote_id = v_quote.quote_id;
    v_adjusted_gross := least(v_quote.brand_total_minor, v_previous_gross + p_gross_minor);
    -- Calculate from cumulative gross to keep partial refunds from over- or
    -- under-reversing principal due to rounding. Overlapping debits cannot
    -- reverse more principal than the signed obligation.
    v_principal := v_quote.amount_minor * v_adjusted_gross / v_quote.brand_total_minor
      - v_quote.amount_minor * v_previous_gross / v_quote.brand_total_minor;
    insert into cosign_private.stripe_live_payment_reversal_receipts (
      provider_adjustment_id, quote_id, event_type, canonical_event_id, occurred_at,
      gross_minor, principal_minor, was_cleared, payload_sha256
    ) values (
      p_provider_adjustment_id, v_quote.quote_id, p_event_type, p_provider_event_id, p_occurred_at,
      p_gross_minor, v_principal, v_obligation.funding_status = 'cleared', p_payload_sha256
    );
  end if;
  insert into cosign_private.stripe_live_payment_reversal_deliveries (
    provider_event_id, provider_adjustment_id, occurred_at, payload_sha256
  ) values (p_provider_event_id, p_provider_adjustment_id, p_occurred_at, p_payload_sha256);
  if v_receipt.provider_adjustment_id is not null then
    return query select v_obligation.id, v_obligation.funding_status, false, true;
    return;
  end if;

  if v_obligation.funding_status = 'cleared' and v_principal > 0 then
    -- The existing allocator debits only unreserved balance and records the
    -- remainder as Cosign's shortfall in the same transaction.
    insert into cosign_private.deal_payment_adjustment_events (
      obligation_id, event_type, provider_code, provider_event_id,
      amount_minor, currency_code, payload_sha256, occurred_at
    ) values (
      v_obligation.id, p_event_type, 'stripe_live', p_provider_event_id,
      v_principal, p_currency_code, p_payload_sha256, p_occurred_at
    ) returning event_id into v_adjustment_id;
    perform cosign_private.reconcile_referral_rewards_for_deal(v_obligation.deal_id, v_adjustment_id);
  else
    insert into cosign_private.deal_payment_events (
      obligation_id, event_type, provider_code, provider_event_id, amount_minor, currency_code, payload_sha256, occurred_at
    ) values (
      v_obligation.id, case p_event_type when 'refund' then 'funding_refund_recorded' else 'funding_chargeback_recorded' end,
      'stripe_live', p_provider_event_id, p_gross_minor, p_currency_code, p_payload_sha256, p_occurred_at
    );
  end if;

  if v_obligation.funding_status = 'received' then
    delete from cosign_private.stripe_live_payment_clearance_queue queued where queued.quote_id = v_quote.quote_id;
    if v_adjusted_gross = v_quote.brand_total_minor then
      insert into cosign_private.deal_payment_events (
        obligation_id, event_type, provider_code, provider_event_id, provider_object_id,
        amount_minor, currency_code, payload_sha256, occurred_at
      ) values (
        v_obligation.id, 'funding_returned_to_brand', 'stripe_live', 'return:' || p_provider_event_id,
        v_binding.payment_intent_id, v_quote.amount_minor, p_currency_code, p_payload_sha256, v_latest_at
      );
      update public.deal_payment_obligations obligation set
        funding_status = 'returned', processor_funds_returned_at = v_latest_at, version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
    end if;
  end if;

  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
  values (null, 'stripe_live_payment_reversal_applied', 'deal_payment_obligation', v_obligation.id,
    pg_catalog.jsonb_build_object('event_type', p_event_type, 'gross_minor', p_gross_minor,
      'principal_minor', v_principal, 'funding_status', v_obligation.funding_status));
  return query select v_obligation.id, v_obligation.funding_status, false, false;
end;
$$;
revoke all on function public.apply_verified_stripe_live_payment_reversal(
  text, text, text, text, text, timestamptz, bigint, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_live_payment_reversal(
  text, text, text, text, text, timestamptz, bigint, text, text
) to service_role;

create function cosign_private.stripe_live_reversed_gross(p_quote_id uuid)
returns numeric language sql stable set search_path = '' as $$
  select coalesce(sum(receipt.gross_minor), 0)
  from cosign_private.stripe_live_payment_reversal_receipts receipt where receipt.quote_id = p_quote_id;
$$;
revoke all on function cosign_private.stripe_live_reversed_gross(uuid)
  from public, anon, authenticated, service_role;

create or replace function public.list_deal_payment_cycle_records(p_deal_id uuid)
returns setof jsonb language sql stable security definer set search_path = '' as $$
  select pg_catalog.to_jsonb(cycle) || pg_catalog.jsonb_build_object(
    'test_receipt_verified', coalesce(cycle.funding_status = 'received'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        where event.obligation_id = cycle.obligation_id and event.event_type = 'funds_received'
          and cosign_private.deal_payment_event_has_stripe_test_charge(event.event_id)
      ), false),
    'live_reversal_state', case
      when reversal.gross_minor >= quote.brand_total_minor and cycle.funding_status in ('cleared', 'returned')
        then 'reversed'
      when reversal.gross_minor > 0 and cycle.funding_status = 'cleared' then 'adjusted'
      when reversal.gross_minor > 0 and cycle.funding_status = 'received' then 'held_for_reconciliation'
    end
  )
  from public.list_deal_payment_cycles(p_deal_id) cycle
  left join cosign_private.stripe_live_payment_quotes quote on quote.obligation_id = cycle.obligation_id
    and quote.contract_version = cycle.contract_version and quote.amount_minor = cycle.amount_minor
    and quote.currency_code = cycle.currency_code
  left join lateral (select cosign_private.stripe_live_reversed_gross(quote.quote_id) as gross_minor) reversal
    on quote.quote_id is not null
  order by cycle.installment_sequence;
$$;

create or replace function public.get_my_stripe_live_checkout_status(
  p_deal_id uuid, p_obligation_id uuid, p_quote_id uuid, p_payment_intent_id text
)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_obligation record;
  v_reversed_gross numeric;
begin
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  if not exists (
    select 1 from public.deals deal where deal.id = p_deal_id
      and cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
      )
  ) then
    raise exception 'stripe_live_payment_checkout_unavailable' using errcode = '42501';
  end if;

  select obligation.*, quote.brand_total_minor into v_obligation
  from public.deal_payment_obligations obligation
  join cosign_private.stripe_live_payment_quotes quote
    on quote.obligation_id = obligation.id and quote.quote_id = p_quote_id
    and quote.contract_version = obligation.contract_version
    and quote.amount_minor = obligation.amount_minor and quote.currency_code = obligation.currency_code
  join cosign_private.stripe_live_payment_intent_bindings binding
    on binding.quote_id = quote.quote_id and binding.payment_intent_id = p_payment_intent_id
  where obligation.deal_id = p_deal_id and obligation.id = p_obligation_id;

  if not found then return 'unverified'; end if;
  if v_obligation.funding_status = 'not_received' then return 'pending'; end if;
  if not cosign_private.stripe_live_payment_capture_matches(p_quote_id, v_obligation.processor_funds_received_at) then
    return 'closed';
  end if;
  v_reversed_gross := cosign_private.stripe_live_reversed_gross(p_quote_id);
  if v_reversed_gross >= v_obligation.brand_total_minor then return 'reversed'; end if;
  if v_reversed_gross > 0 then return 'adjusted'; end if;
  if v_obligation.funding_status = 'received' then return 'processing'; end if;
  if v_obligation.funding_status = 'cleared' and cosign_private.stripe_live_payment_clearance_matches(
    p_quote_id, v_obligation.processor_funds_cleared_at
  ) then return 'cleared'; end if;
  return 'closed';
end;
$$;

commit;

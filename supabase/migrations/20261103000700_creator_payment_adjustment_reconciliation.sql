-- Reconcile verified post-clear refunds and final lost chargebacks with the
-- Creator's internal payment ledger and the participant-safe deal timeline.
-- This records accounting effects only. It never calls Stripe or moves money.

alter table cosign_private.creator_wallet_ledger_entries
  drop constraint creator_wallet_ledger_entries_entry_type_check;
alter table cosign_private.creator_wallet_ledger_entries
  add constraint creator_wallet_ledger_entries_entry_type_check
    check (entry_type in (
      'referral_claim', 'referral_reversal', 'creator_payment',
      'creator_payment_reversal', 'creator_withdrawal', 'adjustment'
    ));

alter table cosign_private.deal_payment_events
  drop constraint deal_payment_events_event_type_check,
  drop constraint deal_payment_event_actor_source_check;
alter table cosign_private.deal_payment_events
  add constraint deal_payment_events_event_type_check check (event_type in (
    'obligation_created', 'brand_submission_reported',
    'brand_submission_cancellation_reported', 'funds_received',
    'funds_cleared', 'funding_returned_to_brand',
    'funding_refund_recorded', 'funding_chargeback_recorded'
  )),
  add constraint deal_payment_event_actor_source_check check (
    (event_type in (
      'obligation_created', 'brand_submission_reported',
      'brand_submission_cancellation_reported'
    ) and actor_user_id is not null and request_id is not null
      and provider_code is null and provider_event_id is null
      and amount_minor is null and currency_code is null
      and payload_sha256 is null)
    or (event_type in (
      'funds_received', 'funds_cleared', 'funding_returned_to_brand',
      'funding_refund_recorded', 'funding_chargeback_recorded'
    ) and actor_user_id is null and request_id is null
      and provider_code is not null and provider_event_id is not null
      and amount_minor is not null and currency_code is not null
      and amount_minor > 0 and amount_minor <= 9007199254740991
      and currency_code ~ '^[A-Z]{3}$'
      and payload_sha256 is not null
      and payload_sha256 ~ '^[0-9a-f]{64}$')
  );

create table cosign_private.creator_payment_adjustment_allocations (
  adjustment_event_id bigint primary key
    references cosign_private.deal_payment_adjustment_events(event_id) on delete restrict,
  deal_id uuid not null references public.deals(id) on delete restrict,
  creator_user_id uuid references auth.users(id) on delete set null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  wallet_recovered_minor bigint not null check (
    wallet_recovered_minor >= 0 and wallet_recovered_minor <= amount_minor
  ),
  cosign_absorbed_minor bigint not null check (
    cosign_absorbed_minor >= 0 and cosign_absorbed_minor <= amount_minor
  ),
  wallet_ledger_entry_id uuid unique references
    cosign_private.creator_wallet_ledger_entries(id) on delete restrict,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  check (wallet_recovered_minor + cosign_absorbed_minor = amount_minor),
  check ((wallet_recovered_minor = 0) = (wallet_ledger_entry_id is null))
);
alter table cosign_private.creator_payment_adjustment_allocations enable row level security;
revoke all on cosign_private.creator_payment_adjustment_allocations
  from public, anon, authenticated, service_role;

create function cosign_private.reject_creator_payment_adjustment_mutation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- Preserve audit evidence while allowing the existing account-erasure FK
  -- action to detach the former Creator after Auth deletion.
  if old.creator_user_id is not null and new.creator_user_id is null
      and not exists (select 1 from auth.users account where account.id = old.creator_user_id)
      and (pg_catalog.to_jsonb(new) - 'creator_user_id')
        = (pg_catalog.to_jsonb(old) - 'creator_user_id') then
    return new;
  end if;
  raise exception 'creator_payment_adjustment_history_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.reject_creator_payment_adjustment_mutation()
  from public, anon, authenticated, service_role;
create trigger creator_payment_adjustment_allocations_immutable
  before update or delete on cosign_private.creator_payment_adjustment_allocations
  for each row execute function cosign_private.reject_creator_payment_adjustment_mutation();

create function cosign_private.reconcile_creator_payment_adjustment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_payment_entry cosign_private.creator_wallet_ledger_entries%rowtype;
  v_wallet cosign_private.creator_wallet_accounts%rowtype;
  v_balance numeric := 0;
  v_reserved numeric := 0;
  v_recovered bigint := 0;
  v_absorbed bigint;
  v_ledger_entry_id uuid;
  v_source_key text;
begin
  select * into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.id = new.obligation_id;
  select * into v_deal
  from public.deals deal
  where deal.id = v_obligation.deal_id;
  if v_obligation.id is null or v_deal.id is null then
    raise exception 'payment_adjustment_deal_unavailable' using errcode = '55000';
  end if;

  -- Serialize with pending withdrawals before measuring unreserved balance.
  -- Payout execution holds the same request rows while reconciling provider
  -- events, so a refund cannot race a payout that is already in flight.
  perform request.withdrawal_id
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.owner_user_id = v_deal.creator_user_id
    and request.currency_code = v_obligation.currency_code
    and request.status = 'requested'
  order by request.withdrawal_id
  for update;

  insert into cosign_private.creator_wallet_accounts(owner_user_id, currency_code)
  values (v_deal.creator_user_id, v_obligation.currency_code)
  on conflict (owner_user_id, currency_code) do nothing;
  select * into v_wallet
  from cosign_private.creator_wallet_accounts wallet
  where wallet.owner_user_id = v_deal.creator_user_id
    and wallet.currency_code = v_obligation.currency_code
  for update;

  select * into v_payment_entry
  from cosign_private.creator_wallet_ledger_entries entry
  where entry.source_key = 'creator_payment_cleared:' || v_obligation.id::text;

  if v_payment_entry.id is not null then
    if v_payment_entry.owner_user_id is distinct from v_deal.creator_user_id
        or v_payment_entry.currency_code <> v_obligation.currency_code
        or v_payment_entry.amount_minor <> v_obligation.amount_minor
        or v_payment_entry.entry_type <> 'creator_payment'
        or v_payment_entry.deal_id is distinct from v_deal.id then
      raise exception 'creator_payment_adjustment_credit_conflict' using errcode = '23505';
    end if;

    select coalesce(sum(entry.amount_minor), 0)::numeric into v_balance
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_deal.creator_user_id
      and entry.currency_code = v_obligation.currency_code;
    select coalesce(sum(request.amount_minor), 0)::numeric into v_reserved
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_deal.creator_user_id
      and request.currency_code = v_obligation.currency_code
      and request.status = 'requested';

    v_recovered := least(
      new.amount_minor::numeric,
      greatest(v_balance - v_reserved, 0)
    )::bigint;
  end if;
  v_absorbed := new.amount_minor - v_recovered;

  if v_recovered > 0 then
    v_source_key := 'creator-payment-adjustment:' || new.event_id::text;
    insert into cosign_private.creator_wallet_ledger_entries (
      owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
    ) values (
      v_deal.creator_user_id, v_obligation.currency_code, -v_recovered,
      'creator_payment_reversal', v_source_key, v_deal.id
    ) returning id into v_ledger_entry_id;
  end if;

  insert into cosign_private.creator_payment_adjustment_allocations (
    adjustment_event_id, deal_id, creator_user_id, currency_code, amount_minor,
    wallet_recovered_minor, cosign_absorbed_minor, wallet_ledger_entry_id
  ) values (
    new.event_id, v_deal.id, v_deal.creator_user_id, v_obligation.currency_code,
    new.amount_minor, v_recovered, v_absorbed, v_ledger_entry_id
  );

  -- The ordinary payment history reader exposes only event type and dates to
  -- the two deal parties. Provider identifiers and hashes stay private.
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

  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
  values (null, 'creator_payment_adjustment_reconciled', 'deal_payment_obligation',
    v_obligation.id, pg_catalog.jsonb_build_object(
      'event_type', new.event_type,
      'amount_minor', new.amount_minor,
      'wallet_recovered_minor', v_recovered,
      'cosign_absorbed_minor', v_absorbed,
      'wallet_balance_before_adjustment', v_balance,
      'reserved_withdrawals_minor', v_reserved
    ));
  return new;
end;
$$;
revoke all on function cosign_private.reconcile_creator_payment_adjustment()
  from public, anon, authenticated, service_role;
create trigger deal_payment_adjustment_reconcile_creator
  after insert on cosign_private.deal_payment_adjustment_events
  for each row execute function cosign_private.reconcile_creator_payment_adjustment();

comment on table cosign_private.creator_payment_adjustment_allocations is
  'Immutable accounting allocation for provider-confirmed post-clear refunds/final chargebacks. Recovers only unreserved internal wallet balance; Cosign absorbs any remaining amount. No provider money movement is performed.';
comment on function cosign_private.reconcile_creator_payment_adjustment() is
  'After a verified refund or final lost chargeback, records an immutable Creator-wallet debit up to unreserved balance, records the Cosign-borne shortfall, and mirrors a safe event into the participant payment history. It never calls a provider.';

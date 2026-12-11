-- Snapshot the approved Brand-side fee lines before creating a Test-mode
-- PaymentIntent. Creator contract value remains the amount credited to the
-- Creator; the charge amount includes Cosign's fee and verified Stripe cost.
-- No schedule is seeded here: an unverified/missing Stripe fee schedule fails
-- closed, and all collection switches remain independently default-off.

begin;

create table cosign_private.brand_payment_fee_schedules (
  currency_code text primary key check (currency_code ~ '^[A-Z]{3}$'),
  cosign_fee_basis_points integer not null default 50
    check (cosign_fee_basis_points = 50),
  stripe_fee_basis_points integer not null
    check (stripe_fee_basis_points between 0 and 5000),
  stripe_fee_fixed_minor bigint not null
    check (stripe_fee_fixed_minor >= 0 and stripe_fee_fixed_minor <= 9007199254740991),
  schedule_reference text not null check (
    schedule_reference = pg_catalog.btrim(schedule_reference)
    and pg_catalog.char_length(schedule_reference) between 4 and 200
  ),
  verified_at timestamptz not null,
  valid_until timestamptz not null check (valid_until > verified_at),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_by_user_id uuid references auth.users(id) on delete set null
);
alter table cosign_private.brand_payment_fee_schedules enable row level security;
revoke all on cosign_private.brand_payment_fee_schedules
  from public, anon, authenticated, service_role;

create table cosign_private.stripe_test_payment_fee_quotes (
  quote_id uuid primary key default pg_catalog.gen_random_uuid(),
  obligation_id uuid not null unique
    references cosign_private.stripe_test_payment_intents(obligation_id) on delete restrict,
  contract_version integer not null check (contract_version > 0),
  creator_amount_minor bigint not null check (
    creator_amount_minor > 0 and creator_amount_minor <= 9007199254740991
  ),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  cosign_fee_basis_points integer not null check (cosign_fee_basis_points = 50),
  cosign_fee_minor bigint not null check (cosign_fee_minor >= 0 and cosign_fee_minor <= 9007199254740991),
  stripe_fee_basis_points integer not null check (stripe_fee_basis_points between 0 and 5000),
  stripe_fee_fixed_minor bigint not null check (
    stripe_fee_fixed_minor >= 0 and stripe_fee_fixed_minor <= 9007199254740991
  ),
  stripe_processing_fee_minor bigint not null check (
    stripe_processing_fee_minor >= 0 and stripe_processing_fee_minor <= 9007199254740991
  ),
  brand_total_minor bigint not null check (
    brand_total_minor > 0 and brand_total_minor <= 99999999
  ),
  fee_schedule_reference text not null check (
    fee_schedule_reference = pg_catalog.btrim(fee_schedule_reference)
    and pg_catalog.char_length(fee_schedule_reference) between 4 and 200
  ),
  fee_schedule_verified_at timestamptz not null,
  fee_schedule_valid_until timestamptz not null check (
    fee_schedule_valid_until > fee_schedule_verified_at
  ),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  check (cosign_fee_minor = pg_catalog.round(
    creator_amount_minor::numeric * cosign_fee_basis_points / 10000
  )::bigint),
  check (brand_total_minor = creator_amount_minor
    + cosign_fee_minor + stripe_processing_fee_minor),
  check (stripe_processing_fee_minor = pg_catalog.ceil(
    brand_total_minor::numeric * stripe_fee_basis_points / 10000
  )::bigint + stripe_fee_fixed_minor)
);
create index stripe_test_payment_fee_quotes_schedule_idx
  on cosign_private.stripe_test_payment_fee_quotes(fee_schedule_reference, created_at desc);
alter table cosign_private.stripe_test_payment_fee_quotes enable row level security;
revoke all on cosign_private.stripe_test_payment_fee_quotes
  from public, anon, authenticated, service_role;

create function cosign_private.reject_stripe_test_payment_fee_quote_mutation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'stripe_test_payment_fee_quote_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.reject_stripe_test_payment_fee_quote_mutation()
  from public, anon, authenticated, service_role;
create trigger stripe_test_payment_fee_quotes_immutable
  before update or delete on cosign_private.stripe_test_payment_fee_quotes
  for each row execute function cosign_private.reject_stripe_test_payment_fee_quote_mutation();

-- The legacy reservation RPC remains an internal implementation detail. The
-- wrapper below is the only authenticated entry point and returns the saved
-- fee quote alongside the contract-derived Creator amount.
revoke all on function public.begin_my_stripe_test_payment_intent(uuid)
  from public, anon, authenticated, service_role;

create function public.quote_my_stripe_test_payment_intent(p_obligation_id uuid)
returns table (
  obligation_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  idempotency_key text,
  payment_intent_id text,
  payment_intent_status text,
  created_at timestamptz,
  quote_id uuid,
  cosign_fee_minor bigint,
  stripe_processing_fee_minor bigint,
  brand_total_minor bigint,
  fee_schedule_reference text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_reservation record;
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_terms record;
  v_quote cosign_private.stripe_test_payment_fee_quotes%rowtype;
  v_schedule cosign_private.brand_payment_fee_schedules%rowtype;
  v_cosign_fee bigint;
  v_processing_fee bigint;
  v_total numeric;
  v_next numeric;
  v_iteration integer;
begin
  select reservation.* into v_reservation
  from public.begin_my_stripe_test_payment_intent(p_obligation_id) reservation;
  if v_reservation.obligation_id is null then
    raise exception 'stripe_test_payment_intent_unavailable' using errcode = '55000';
  end if;
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = v_reservation.obligation_id;
  if v_intent.obligation_id is null then
    raise exception 'stripe_test_payment_intent_unavailable' using errcode = '55000';
  end if;
  select * into v_obligation
    from public.deal_payment_obligations obligation
    where obligation.id = v_intent.obligation_id
    for update;
  if v_obligation.id is null then
    raise exception 'stripe_test_payment_intent_unavailable' using errcode = '55000';
  end if;
  select * into v_deal from public.deals deal
    where deal.id = v_obligation.deal_id;
  if v_deal.id is null
      or v_deal.stage <> 'payment_due'::public.cosign_deal_stage
      or v_deal.current_contract_version <> v_obligation.contract_version
      or v_obligation.submission_status <> 'not_reported'
      or v_obligation.funding_status <> 'not_received'
      or v_intent.contract_version <> v_obligation.contract_version
      or v_intent.amount_minor <> v_obligation.amount_minor
      or v_intent.currency_code <> v_obligation.currency_code then
    raise exception 'stripe_test_payment_intent_not_available' using errcode = '55000';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_obligation.contract_version;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_payment_signed_contract_required' using errcode = '55000';
  end if;
  select * into v_terms from cosign_private.resolve_supported_deal_payment_terms(
    v_contract.commercial_terms
  );
  if not coalesce(v_terms.is_supported, false)
      or v_terms.amount_minor <> v_obligation.amount_minor
      or v_terms.currency_code <> v_obligation.currency_code then
    raise exception 'stripe_test_payment_intent_terms_mismatch' using errcode = '55000';
  end if;

  select * into v_quote from cosign_private.stripe_test_payment_fee_quotes quote
    where quote.obligation_id = v_intent.obligation_id;
  if v_quote.quote_id is not null then
    if v_quote.contract_version <> v_intent.contract_version
        or v_quote.creator_amount_minor <> v_intent.amount_minor
        or v_quote.currency_code <> v_intent.currency_code then
      raise exception 'stripe_test_payment_fee_quote_conflict' using errcode = '55000';
    end if;
  else
    if v_intent.payment_intent_id is not null then
      raise exception 'stripe_test_payment_fee_quote_requires_reconciliation'
        using errcode = '55000';
    end if;
    select * into v_schedule
    from cosign_private.brand_payment_fee_schedules schedule
    where schedule.currency_code = v_intent.currency_code
    for share;
    if v_schedule.currency_code is null
        or v_schedule.verified_at > pg_catalog.clock_timestamp()
        or v_schedule.valid_until <= pg_catalog.clock_timestamp()
        or v_schedule.schedule_reference is null then
      raise exception 'brand_payment_fee_schedule_unverified' using errcode = '55000';
    end if;

    v_cosign_fee := pg_catalog.round(
      v_intent.amount_minor::numeric * v_schedule.cosign_fee_basis_points / 10000
    )::bigint;
    -- Solve total = Creator amount + Cosign fee + Stripe fee(total), where the
    -- processor fee is rounded upward so the quote does not understate the
    -- schedule cost. The configured rate is capped below 100% and convergence
    -- is bounded rather than allowing an unbounded server loop.
    v_total := v_intent.amount_minor::numeric + v_cosign_fee
      + v_schedule.stripe_fee_fixed_minor;
    if v_total > 99999999 then
      raise exception 'stripe_test_payment_amount_out_of_range' using errcode = '22003';
    end if;
    for v_iteration in 1..128 loop
      v_processing_fee := pg_catalog.ceil(
        v_total * v_schedule.stripe_fee_basis_points / 10000
      )::bigint + v_schedule.stripe_fee_fixed_minor;
      v_next := v_intent.amount_minor::numeric + v_cosign_fee + v_processing_fee;
      exit when v_next = v_total;
      v_total := v_next;
      if v_total > 99999999 then
        raise exception 'stripe_test_payment_amount_out_of_range' using errcode = '22003';
      end if;
    end loop;
    v_processing_fee := pg_catalog.ceil(
      v_total * v_schedule.stripe_fee_basis_points / 10000
    )::bigint + v_schedule.stripe_fee_fixed_minor;
    if v_total <> v_intent.amount_minor::numeric + v_cosign_fee + v_processing_fee
        or v_total > 99999999 then
      raise exception 'stripe_test_payment_fee_quote_unavailable' using errcode = '22003';
    end if;

    insert into cosign_private.stripe_test_payment_fee_quotes (
      obligation_id, contract_version, creator_amount_minor, currency_code,
      cosign_fee_basis_points, cosign_fee_minor, stripe_fee_basis_points,
      stripe_fee_fixed_minor, stripe_processing_fee_minor, brand_total_minor,
      fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until
    ) values (
      v_intent.obligation_id, v_intent.contract_version, v_intent.amount_minor,
      v_intent.currency_code, v_schedule.cosign_fee_basis_points, v_cosign_fee,
      v_schedule.stripe_fee_basis_points, v_schedule.stripe_fee_fixed_minor,
      v_processing_fee, v_total::bigint, v_schedule.schedule_reference,
      v_schedule.verified_at, v_schedule.valid_until
    ) returning * into v_quote;
  end if;

  return query select v_intent.obligation_id, v_intent.contract_version,
    v_intent.amount_minor, v_intent.currency_code, v_intent.idempotency_key,
    v_intent.payment_intent_id, v_intent.payment_intent_status, v_intent.created_at,
    v_quote.quote_id, v_quote.cosign_fee_minor,
    v_quote.stripe_processing_fee_minor, v_quote.brand_total_minor,
    v_quote.fee_schedule_reference;
end;
$$;
revoke all on function public.quote_my_stripe_test_payment_intent(uuid)
  from public, anon, service_role;
grant execute on function public.quote_my_stripe_test_payment_intent(uuid)
  to authenticated;

create function public.bind_stripe_test_payment_intent_fee_quote(
  p_obligation_id uuid,
  p_quote_id uuid,
  p_payment_intent_id text,
  p_charge_amount_minor bigint,
  p_currency_code text,
  p_payment_intent_status text,
  p_livemode boolean,
  p_metadata_obligation_id uuid,
  p_metadata_contract_version integer,
  p_metadata_quote_id uuid
)
returns table (
  obligation_id uuid,
  payment_intent_id text,
  payment_intent_status text,
  amount_minor bigint,
  currency_code text,
  quote_id uuid,
  cosign_fee_minor bigint,
  stripe_processing_fee_minor bigint,
  brand_total_minor bigint,
  fee_schedule_reference text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
  v_quote cosign_private.stripe_test_payment_fee_quotes%rowtype;
  v_bound record;
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'stripe_test_payment_intent_service_role_required'
      using errcode = '42501';
  end if;
  if p_obligation_id is null or p_quote_id is null
      or p_metadata_obligation_id is distinct from p_obligation_id
      or p_metadata_quote_id is distinct from p_quote_id
      or p_metadata_contract_version is null
      or p_payment_intent_id is null or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$'
      or p_charge_amount_minor is null
      or p_charge_amount_minor <= 0 or p_charge_amount_minor > 99999999
      or p_payment_intent_status is distinct from 'requires_payment_method'
      or p_livemode is distinct from false then
    raise exception 'invalid_stripe_test_payment_fee_quote_binding' using errcode = '22023';
  end if;
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id;
  select * into v_quote from cosign_private.stripe_test_payment_fee_quotes quote
    where quote.obligation_id = p_obligation_id and quote.quote_id = p_quote_id;
  if v_intent.obligation_id is null or v_quote.quote_id is null
      or v_quote.contract_version <> v_intent.contract_version
      or p_metadata_contract_version <> v_intent.contract_version
      or p_charge_amount_minor <> v_quote.brand_total_minor
      or p_currency_code is distinct from v_quote.currency_code then
    raise exception 'stripe_test_payment_fee_quote_mismatch' using errcode = '55000';
  end if;

  select * into v_bound from public.bind_stripe_test_payment_intent(
    p_obligation_id, p_payment_intent_id, v_intent.amount_minor,
    v_intent.currency_code, p_payment_intent_status, p_livemode,
    p_metadata_obligation_id, p_metadata_contract_version
  ) bound;
  return query select v_bound.obligation_id, v_bound.payment_intent_id,
    v_bound.payment_intent_status, v_intent.amount_minor, v_intent.currency_code,
    v_quote.quote_id, v_quote.cosign_fee_minor,
    v_quote.stripe_processing_fee_minor, v_quote.brand_total_minor,
    v_quote.fee_schedule_reference;
end;
$$;
revoke all on function public.bind_stripe_test_payment_intent_fee_quote(
  uuid, uuid, text, bigint, text, text, boolean, uuid, integer, uuid
) from public, anon, authenticated;
grant execute on function public.bind_stripe_test_payment_intent_fee_quote(
  uuid, uuid, text, bigint, text, text, boolean, uuid, integer, uuid
) to service_role;
revoke all on function public.bind_stripe_test_payment_intent(
  uuid, text, bigint, text, text, boolean, uuid, integer
) from public, anon, authenticated, service_role;

create table cosign_private.stripe_test_payment_charge_receipts (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  obligation_id uuid not null references public.deal_payment_obligations(id) on delete restrict,
  payment_intent_id text not null check (payment_intent_id ~ '^pi_[A-Za-z0-9]+$'),
  quote_id uuid not null references cosign_private.stripe_test_payment_fee_quotes(quote_id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 99999999),
  creator_amount_minor bigint not null check (creator_amount_minor > 0),
  cosign_fee_minor bigint not null check (cosign_fee_minor >= 0),
  stripe_processing_fee_minor bigint not null check (stripe_processing_fee_minor >= 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default pg_catalog.clock_timestamp(),
  check (amount_minor = creator_amount_minor + cosign_fee_minor + stripe_processing_fee_minor)
);
create index stripe_test_payment_charge_receipts_obligation_idx
  on cosign_private.stripe_test_payment_charge_receipts(obligation_id, recorded_at desc);
alter table cosign_private.stripe_test_payment_charge_receipts enable row level security;
revoke all on cosign_private.stripe_test_payment_charge_receipts
  from public, anon, authenticated, service_role;
create trigger stripe_test_payment_charge_receipts_immutable
  before update or delete on cosign_private.stripe_test_payment_charge_receipts
  for each row execute function cosign_private.reject_stripe_test_payment_fee_quote_mutation();

create function public.apply_verified_stripe_test_payment_succeeded_event(
  p_obligation_id uuid,
  p_provider_event_id text,
  p_occurred_at timestamptz,
  p_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text,
  p_provider_object_id text,
  p_quote_id uuid
)
returns table (obligation_id uuid, funding_status text, payment_version integer, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
  v_quote cosign_private.stripe_test_payment_fee_quotes%rowtype;
  v_prior cosign_private.stripe_test_payment_charge_receipts%rowtype;
  v_applied record;
  v_funding_status text;
  v_payment_version integer;
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'verified_payment_event_service_role_required'
      using errcode = '42501';
  end if;
  if p_obligation_id is null or p_provider_event_id is null
      or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or p_provider_object_id is null or p_provider_object_id !~ '^pi_[A-Za-z0-9]+$'
      or p_quote_id is null or p_occurred_at is null
      or p_amount_minor is null or p_amount_minor <= 0
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_verified_stripe_test_payment_event' using errcode = '22023';
  end if;
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id
      and intent.payment_intent_id = p_provider_object_id;
  select * into v_quote from cosign_private.stripe_test_payment_fee_quotes quote
    where quote.obligation_id = p_obligation_id and quote.quote_id = p_quote_id;
  if v_intent.obligation_id is null or v_quote.quote_id is null
      or v_intent.payment_intent_status <> 'requires_payment_method'
      or p_amount_minor <> v_quote.brand_total_minor
      or p_currency_code <> v_quote.currency_code then
    raise exception 'verified_stripe_test_payment_quote_mismatch' using errcode = '55000';
  end if;

  select * into v_prior from cosign_private.stripe_test_payment_charge_receipts receipt
    where receipt.provider_event_id = p_provider_event_id;
  if v_prior.provider_event_id is not null then
    if v_prior.obligation_id <> p_obligation_id
        or v_prior.payment_intent_id <> p_provider_object_id
        or v_prior.quote_id <> p_quote_id
        or v_prior.amount_minor <> p_amount_minor
        or v_prior.currency_code <> p_currency_code
        or v_prior.payload_sha256 <> p_payload_sha256
        or v_prior.occurred_at <> p_occurred_at then
      raise exception 'verified_stripe_test_payment_event_conflict' using errcode = '23505';
    end if;
    select obligation.funding_status, obligation.version
      into v_funding_status, v_payment_version
    from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id;
    return query select p_obligation_id, v_funding_status, v_payment_version, true;
    return;
  end if;

  select * into v_applied from public.apply_verified_deal_payment_provider_event(
    p_obligation_id, 'stripe_test', p_provider_event_id, 'funds_received',
    p_occurred_at, v_quote.creator_amount_minor, p_currency_code,
    p_payload_sha256, p_provider_object_id
  ) applied;
  insert into cosign_private.stripe_test_payment_charge_receipts (
    provider_event_id, obligation_id, payment_intent_id, quote_id, amount_minor,
    creator_amount_minor, cosign_fee_minor, stripe_processing_fee_minor,
    currency_code, payload_sha256, occurred_at
  ) values (
    p_provider_event_id, p_obligation_id, p_provider_object_id, p_quote_id,
    p_amount_minor, v_quote.creator_amount_minor, v_quote.cosign_fee_minor,
    v_quote.stripe_processing_fee_minor, p_currency_code, p_payload_sha256,
    p_occurred_at
  );
  return query select v_applied.obligation_id, v_applied.funding_status,
    v_applied.payment_version, v_applied.duplicate;
end;
$$;
revoke all on function public.apply_verified_stripe_test_payment_succeeded_event(
  uuid, text, timestamptz, bigint, text, text, text, uuid
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_test_payment_succeeded_event(
  uuid, text, timestamptz, bigint, text, text, text, uuid
) to service_role;

comment on table cosign_private.brand_payment_fee_schedules is
  'Privileged, account-verified Brand payment fee inputs with an explicit validity window. No public Stripe list-price fallback is permitted.';
comment on table cosign_private.stripe_test_payment_fee_quotes is
  'Immutable Staging Test-mode snapshot of Creator principal, approved Cosign fee, verified processor schedule, and gross Brand charge.';
comment on table cosign_private.stripe_test_payment_charge_receipts is
  'Immutable provider-verified Test-mode gross receipt and its fee split; Creator payment events retain the contract principal as their amount.';
comment on function public.quote_my_stripe_test_payment_intent(uuid) is
  'Returns one immutable quote for a signed payment obligation using only a verified server-side Stripe fee schedule; it creates no confirmed payment.';
comment on function public.bind_stripe_test_payment_intent_fee_quote(uuid,uuid,text,bigint,text,text,boolean,uuid,integer,uuid) is
  'Binds a Test-mode PaymentIntent only when the provider response matches the exact immutable gross fee quote and signed obligation.';
comment on function public.apply_verified_stripe_test_payment_succeeded_event(uuid,text,timestamptz,bigint,text,text,text,uuid) is
  'Validates the provider-received gross charge against the immutable quote, applies the Creator principal to the deal reducer, and stores the complete fee split.';

commit;

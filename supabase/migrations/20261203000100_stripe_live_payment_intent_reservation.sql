-- Live checkout stores its own fee schedule, approved signing policies, and
-- provider bindings. Nothing is provisioned or enabled by this migration.

begin;

create table cosign_private.stripe_live_payment_fee_schedules (
  like cosign_private.brand_payment_fee_schedules including defaults including constraints including indexes,
  enabled boolean not null default false
);

create table cosign_private.stripe_live_signing_policies (
  policy_version text primary key references cosign_private.deal_contract_legal_policies
    (policy_version) on delete restrict
);

create table cosign_private.stripe_live_payment_quotes (
  quote_id uuid primary key default pg_catalog.gen_random_uuid(),
  obligation_id uuid not null unique references public.deal_payment_obligations(id) on delete restrict,
  contract_version integer not null check (contract_version > 0),
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  cosign_fee_minor bigint not null check (
    cosign_fee_minor = pg_catalog.round(amount_minor::numeric * 50 / 10000)::bigint
  ),
  stripe_fee_basis_points integer not null check (stripe_fee_basis_points between 0 and 5000),
  stripe_fee_fixed_minor bigint not null check (stripe_fee_fixed_minor >= 0),
  stripe_processing_fee_minor bigint not null check (
    stripe_processing_fee_minor = pg_catalog.ceil(
      brand_total_minor::numeric * stripe_fee_basis_points / 10000
    )::bigint + stripe_fee_fixed_minor
  ),
  brand_total_minor bigint not null check (
    brand_total_minor between 1 and 99999999
    and brand_total_minor = amount_minor + cosign_fee_minor + stripe_processing_fee_minor
  ),
  fee_schedule_reference text not null,
  fee_schedule_verified_at timestamptz not null,
  fee_schedule_valid_until timestamptz not null,
  idempotency_key text not null unique default ('cosign_live_pi_' || pg_catalog.gen_random_uuid()::text),
  created_at timestamptz not null default pg_catalog.clock_timestamp()
);

create table cosign_private.stripe_live_payment_intent_bindings (
  quote_id uuid primary key references cosign_private.stripe_live_payment_quotes(quote_id) on delete restrict,
  payment_intent_id text not null unique check (payment_intent_id ~ '^pi_[A-Za-z0-9]+$'),
  bound_at timestamptz not null default pg_catalog.clock_timestamp()
);

alter table cosign_private.stripe_live_payment_fee_schedules enable row level security;
alter table cosign_private.stripe_live_signing_policies enable row level security;
alter table cosign_private.stripe_live_payment_quotes enable row level security;
alter table cosign_private.stripe_live_payment_intent_bindings enable row level security;
revoke all on cosign_private.stripe_live_payment_fee_schedules,
  cosign_private.stripe_live_signing_policies, cosign_private.stripe_live_payment_quotes,
  cosign_private.stripe_live_payment_intent_bindings from public, anon, authenticated, service_role;

create function cosign_private.reject_stripe_live_payment_history_mutation()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'stripe_live_payment_history_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.reject_stripe_live_payment_history_mutation()
  from public, anon, authenticated, service_role;
create trigger stripe_live_payment_quotes_immutable
  before update or delete on cosign_private.stripe_live_payment_quotes
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();
create trigger stripe_live_payment_intent_bindings_immutable
  before update or delete on cosign_private.stripe_live_payment_intent_bindings
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();

create function public.quote_my_stripe_live_payment_intent(
  p_obligation_id uuid,
  p_expected_quote_id uuid default null,
  p_expected_payment_intent_id text default null
)
returns table (
  obligation_id uuid, contract_version integer, amount_minor bigint, currency_code text,
  idempotency_key text, payment_intent_id text, payment_intent_status text, created_at timestamptz,
  quote_id uuid, cosign_fee_minor bigint, stripe_processing_fee_minor bigint,
  brand_total_minor bigint, fee_schedule_reference text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal_id uuid;
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_contract public.contract_versions%rowtype;
  v_terms record;
  v_schedule cosign_private.stripe_live_payment_fee_schedules%rowtype;
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_bound_id text;
  v_cosign_fee bigint;
  v_total numeric;
begin
  if (p_expected_quote_id is null) <> (p_expected_payment_intent_id is null) then
    raise exception 'invalid_stripe_live_payment_review' using errcode = '22023';
  end if;
  select obligation.deal_id into v_deal_id
    from public.deal_payment_obligations obligation where obligation.id = p_obligation_id;
  perform cosign_private.require_brand_campaign_spend_access(v_deal_id, v_actor);

  select * into strict v_deal from public.deals deal where deal.id = v_deal_id for update;
  select * into strict v_obligation from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id and obligation.deal_id = v_deal.id for update;
  perform cosign_private.require_brand_campaign_spend_access(v_deal.id, v_actor);

  if not exists (
    select 1 from cosign_private.brand_business_verifications verification
    where verification.workspace_id = v_deal.brand_workspace_id
      and verification.provider_code = 'persona_production' and verification.status = 'verified'
  ) then
    raise exception 'brand_business_verification_required' using errcode = '55000';
  end if;
  if v_deal.current_contract_version is distinct from v_obligation.contract_version
      or not (v_deal.stage in ('payment_due', 'payment_in_progress')
        or (v_obligation.payment_cycle_schedule <> 'on_completion' and v_deal.stage = 'in_progress'))
      or v_obligation.submission_status <> 'not_reported'
      or v_obligation.funding_status <> 'not_received'
      or exists (select 1 from cosign_private.stripe_test_payment_intents intent
        where intent.obligation_id = p_obligation_id) then
    raise exception 'stripe_live_payment_intent_not_available' using errcode = '55000';
  end if;
  if v_obligation.installment_due_on > (pg_catalog.clock_timestamp() at time zone 'UTC')::date then
    raise exception 'payment_cycle_not_due' using errcode = '55000';
  end if;
  if exists (
    select 1 from unnest(v_obligation.deliverable_ids) assigned(id)
    left join public.deal_deliverables item on item.id = assigned.id and item.deal_id = v_deal.id
    where item.id is null or item.state <> 'approved'
  ) then
    raise exception 'payment_cycle_work_not_approved' using errcode = '55000';
  end if;

  select contract.* into v_contract from public.contract_versions contract
  join cosign_private.stripe_live_signing_policies approved
    on approved.policy_version = contract.signing_policy_version
  join cosign_private.deal_contract_legal_policies policy
    on policy.policy_version = approved.policy_version
  join cosign_private.deal_contract_lifecycle_artifacts artifact
    on artifact.deal_id = contract.deal_id and artifact.contract_version = contract.version
    and artifact.policy_version = policy.policy_version
    and artifact.legal_template_sha256 = policy.legal_template_sha256
    and artifact.consent_statement_sha256 = policy.consent_statement_sha256
  join cosign_private.deal_contract_brand_signature_evidence brand_signature
    on brand_signature.deal_id = contract.deal_id
    and brand_signature.contract_version = contract.version
    and brand_signature.policy_version = artifact.policy_version
    and brand_signature.terms_sha256 = contract.commercial_terms_sha256
    and brand_signature.legal_template_sha256 = artifact.legal_template_sha256
    and brand_signature.consent_statement_sha256 = artifact.consent_statement_sha256
    and brand_signature.signer_user_id is not null
  join cosign_private.deal_contract_signature_evidence creator_signature
    on creator_signature.deal_id = contract.deal_id
    and creator_signature.contract_version = contract.version
    and creator_signature.policy_version = artifact.policy_version
    and creator_signature.terms_sha256 = contract.commercial_terms_sha256
    and creator_signature.legal_template_sha256 = artifact.legal_template_sha256
    and creator_signature.consent_statement_sha256 = artifact.consent_statement_sha256
    and creator_signature.signer_user_id = v_deal.creator_user_id
  where contract.deal_id = v_deal.id and contract.version = v_obligation.contract_version
    and contract.requires_brand_signature and contract.state = 'signed' and contract.signed_at is not null
    and contract.legal_template_sha256 = artifact.legal_template_sha256
    and contract.commercial_terms_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(contract.commercial_terms::text, 'UTF8')), 'hex'
    );
  if not found then
    raise exception 'deal_payment_signed_contract_required' using errcode = '55000';
  end if;
  select * into v_terms from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal.id
  ) cycle where cycle.installment_sequence = v_obligation.installment_sequence;
  if not found
      or v_terms.amount_minor is distinct from v_obligation.amount_minor
      or v_terms.currency_code is distinct from v_obligation.currency_code
      or v_terms.installment_due_on is distinct from v_obligation.installment_due_on
      or v_terms.deliverable_ids is distinct from v_obligation.deliverable_ids
      or v_obligation.payment_cycle_schedule is distinct from
        coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion') then
    raise exception 'stripe_live_payment_intent_terms_mismatch' using errcode = '55000';
  end if;

  select * into v_schedule from cosign_private.stripe_live_payment_fee_schedules schedule
    where schedule.currency_code = v_obligation.currency_code and schedule.enabled for share;
  if not found then
    raise exception 'stripe_live_payment_intent_not_available' using errcode = '55000';
  end if;
  select * into v_quote from cosign_private.stripe_live_payment_quotes quote
    where quote.obligation_id = v_obligation.id;
  if p_expected_quote_id is not null then
    select binding.payment_intent_id into v_bound_id
      from cosign_private.stripe_live_payment_intent_bindings binding
      where binding.quote_id = v_quote.quote_id;
    if p_expected_quote_id is distinct from v_quote.quote_id
        or p_expected_payment_intent_id is distinct from v_bound_id then
      raise exception 'stripe_live_payment_review_changed' using errcode = '55000';
    end if;
    if not exists (
      select 1 from cosign_private.deal_payment_provider_adapters adapter
      where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled
      for share
    ) then
      raise exception 'stripe_live_payment_capture_not_configured' using errcode = '55000';
    end if;
  end if;
  if v_quote.quote_id is not null then
    if v_quote.contract_version <> v_obligation.contract_version
        or v_quote.amount_minor <> v_obligation.amount_minor
        or v_quote.currency_code <> v_obligation.currency_code then
      raise exception 'stripe_live_payment_intent_terms_mismatch' using errcode = '55000';
    end if;
  else
    if v_schedule.verified_at > pg_catalog.clock_timestamp()
        or v_schedule.valid_until <= pg_catalog.clock_timestamp() then
      raise exception 'brand_payment_fee_schedule_unverified' using errcode = '55000';
    end if;
    v_cosign_fee := pg_catalog.round(v_obligation.amount_minor::numeric * 50 / 10000)::bigint;
    -- The least total covering principal and the upward-rounded processor fee
    -- is the ceiling of (principal + Cosign fee + fixed cost) / (1 - rate).
    v_total := pg_catalog.ceil(
      (v_obligation.amount_minor::numeric + v_cosign_fee + v_schedule.stripe_fee_fixed_minor)
        * 10000 / (10000 - v_schedule.stripe_fee_basis_points)
    );
    if v_total > 99999999 then
      raise exception 'stripe_live_payment_amount_out_of_range' using errcode = '22003';
    end if;
    insert into cosign_private.stripe_live_payment_quotes (
      obligation_id, contract_version, amount_minor, currency_code, cosign_fee_minor,
      stripe_fee_basis_points, stripe_fee_fixed_minor, stripe_processing_fee_minor,
      brand_total_minor, fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until
    ) values (
      v_obligation.id, v_obligation.contract_version, v_obligation.amount_minor,
      v_obligation.currency_code, v_cosign_fee, v_schedule.stripe_fee_basis_points,
      v_schedule.stripe_fee_fixed_minor, v_total::bigint - v_obligation.amount_minor - v_cosign_fee,
      v_total::bigint, v_schedule.schedule_reference, v_schedule.verified_at, v_schedule.valid_until
    ) returning * into v_quote;
  end if;

  return query select v_quote.obligation_id, v_quote.contract_version, v_quote.amount_minor,
    v_quote.currency_code, v_quote.idempotency_key, binding.payment_intent_id,
    case when binding.payment_intent_id is not null then 'requires_payment_method' end,
    v_quote.created_at, v_quote.quote_id, v_quote.cosign_fee_minor,
    v_quote.stripe_processing_fee_minor, v_quote.brand_total_minor, v_quote.fee_schedule_reference
  from (select v_quote.quote_id as id) quoted
  left join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = quoted.id;
end;
$$;
revoke all on function public.quote_my_stripe_live_payment_intent(uuid, uuid, text)
  from public, anon, service_role;
grant execute on function public.quote_my_stripe_live_payment_intent(uuid, uuid, text) to authenticated;

create function public.bind_stripe_live_payment_intent_fee_quote(
  p_obligation_id uuid, p_quote_id uuid, p_payment_intent_id text,
  p_charge_amount_minor bigint, p_currency_code text, p_payment_intent_status text,
  p_livemode boolean, p_metadata_obligation_id uuid, p_metadata_contract_version integer,
  p_metadata_quote_id uuid
)
returns table (
  obligation_id uuid, payment_intent_id text, payment_intent_status text, amount_minor bigint,
  currency_code text, quote_id uuid, cosign_fee_minor bigint, stripe_processing_fee_minor bigint,
  brand_total_minor bigint, fee_schedule_reference text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_bound_id text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_intent_service_role_required' using errcode = '42501';
  end if;
  if p_quote_id is null or p_obligation_id is null
      or p_metadata_quote_id is distinct from p_quote_id
      or p_metadata_obligation_id is distinct from p_obligation_id
      or p_livemode is distinct from true
      or p_payment_intent_id is null or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$'
      or p_payment_intent_status is distinct from 'requires_payment_method' then
    raise exception 'invalid_stripe_live_payment_intent_binding' using errcode = '22023';
  end if;
  select * into v_quote from cosign_private.stripe_live_payment_quotes quote
    where quote.quote_id = p_quote_id and quote.obligation_id = p_obligation_id for update;
  if not found or p_metadata_contract_version is distinct from v_quote.contract_version
      or p_charge_amount_minor is distinct from v_quote.brand_total_minor
      or p_currency_code is distinct from v_quote.currency_code then
    raise exception 'stripe_live_payment_fee_quote_mismatch' using errcode = '55000';
  end if;
  insert into cosign_private.stripe_live_payment_intent_bindings (quote_id, payment_intent_id)
    values (v_quote.quote_id, p_payment_intent_id)
    on conflict on constraint stripe_live_payment_intent_bindings_pkey do nothing;
  select binding.payment_intent_id into strict v_bound_id
    from cosign_private.stripe_live_payment_intent_bindings binding where binding.quote_id = v_quote.quote_id;
  if v_bound_id is distinct from p_payment_intent_id then
    raise exception 'stripe_live_payment_intent_reference_conflict' using errcode = '23505';
  end if;
  return query select v_quote.obligation_id, v_bound_id, p_payment_intent_status,
    v_quote.amount_minor, v_quote.currency_code, v_quote.quote_id, v_quote.cosign_fee_minor,
    v_quote.stripe_processing_fee_minor, v_quote.brand_total_minor, v_quote.fee_schedule_reference;
end;
$$;
revoke all on function public.bind_stripe_live_payment_intent_fee_quote(
  uuid, uuid, text, bigint, text, text, boolean, uuid, integer, uuid
) from public, anon, authenticated;
grant execute on function public.bind_stripe_live_payment_intent_fee_quote(
  uuid, uuid, text, bigint, text, text, boolean, uuid, integer, uuid
) to service_role;

create function cosign_private.guard_stripe_live_payment_overlap()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'stripe_test_payment_intents' then
    if exists (select 1 from cosign_private.stripe_live_payment_quotes quote
        where quote.obligation_id = new.obligation_id) then
      raise exception 'stripe_live_payment_intent_reserved' using errcode = '55000';
    end if;
  elsif old.submission_status = 'not_reported' and new.submission_status <> 'not_reported' then
    if exists (select 1 from cosign_private.stripe_live_payment_quotes quote
        where quote.obligation_id = old.id) then
      raise exception 'stripe_live_payment_intent_reserved' using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_stripe_live_payment_overlap()
  from public, anon, authenticated, service_role;
create trigger stripe_test_payment_intents_live_overlap_guard
  before insert on cosign_private.stripe_test_payment_intents
  for each row execute function cosign_private.guard_stripe_live_payment_overlap();
create trigger deal_payment_submission_live_overlap_guard
  before update of submission_status on public.deal_payment_obligations
  for each row execute function cosign_private.guard_stripe_live_payment_overlap();

commit;

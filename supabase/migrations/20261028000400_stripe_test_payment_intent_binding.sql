-- Persist one Staging Test-mode PaymentIntent request/reference per signed
-- obligation. This creates no live Stripe objects and moves no funds by itself.

create table cosign_private.stripe_test_payment_intents (
  obligation_id uuid primary key
    references public.deal_payment_obligations (id) on delete restrict,
  contract_version integer not null check (contract_version > 0),
  amount_minor bigint not null check (
    amount_minor > 0 and amount_minor <= 9007199254740991
  ),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  idempotency_key text not null unique check (
    idempotency_key ~ '^cosign_staging_pi_[0-9a-f-]{36}$'
  ),
  payment_intent_id text unique check (
    payment_intent_id is null or payment_intent_id ~ '^pi_[A-Za-z0-9]+$'
  ),
  payment_intent_status text check (
    payment_intent_status is null or payment_intent_status = 'requires_payment_method'
  ),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  bound_at timestamptz,
  constraint stripe_test_payment_intent_binding_pair check (
    (payment_intent_id is null and payment_intent_status is null and bound_at is null)
    or (payment_intent_id is not null and payment_intent_status is not null and bound_at is not null)
  )
);
alter table cosign_private.stripe_test_payment_intents enable row level security;
revoke all on cosign_private.stripe_test_payment_intents
  from public, anon, authenticated;
revoke all on cosign_private.stripe_test_payment_intents from service_role;

create function cosign_private.guard_stripe_test_payment_intent_binding()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'stripe_test_payment_intent_history_is_immutable'
      using errcode = '55000';
  end if;
  if new.obligation_id <> old.obligation_id
      or new.contract_version <> old.contract_version
      or new.amount_minor <> old.amount_minor
      or new.currency_code <> old.currency_code
      or new.idempotency_key <> old.idempotency_key
      or new.created_at <> old.created_at then
    raise exception 'stripe_test_payment_intent_request_is_immutable'
      using errcode = '55000';
  end if;
  if old.payment_intent_id is not null
      or new.payment_intent_id is null
      or new.payment_intent_status <> 'requires_payment_method'
      or new.bound_at is null then
    raise exception 'stripe_test_payment_intent_binding_is_one_time'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_stripe_test_payment_intent_binding()
  from public, anon, authenticated, service_role;
create trigger stripe_test_payment_intents_guard
  before update or delete on cosign_private.stripe_test_payment_intents
  for each row execute function cosign_private.guard_stripe_test_payment_intent_binding();

alter table cosign_private.deal_payment_events
  add column provider_object_id text;
alter table cosign_private.deal_payment_events
  drop constraint deal_payment_event_actor_source_check;
alter table cosign_private.deal_payment_events
  add constraint deal_payment_event_actor_source_check check (
    (event_type in (
      'obligation_created', 'brand_submission_reported',
      'brand_submission_cancellation_reported'
    ) and actor_user_id is not null and request_id is not null
      and provider_code is null and provider_event_id is null
      and provider_object_id is null and amount_minor is null
      and currency_code is null and payload_sha256 is null)
    or (event_type in (
      'funds_received', 'funds_cleared', 'funding_returned_to_brand'
    ) and actor_user_id is null and request_id is null
      and provider_code is not null and provider_event_id is not null
      and amount_minor is not null and currency_code is not null
      and amount_minor > 0 and amount_minor <= 9007199254740991
      and currency_code ~ '^[A-Z]{3}$'
      and payload_sha256 is not null
      and payload_sha256 ~ '^[0-9a-f]{64}$'
      and ((provider_code = 'stripe_test'
          and provider_object_id is not null
          and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
        or (provider_code <> 'stripe_test' and provider_object_id is null)))
  ) not valid;

-- This authenticated RPC derives every charge field from the signed obligation.
-- A Brand member cannot submit an amount or currency of their own.
create function public.begin_my_stripe_test_payment_intent(p_obligation_id uuid)
returns table (
  obligation_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  idempotency_key text,
  payment_intent_id text,
  payment_intent_status text,
  created_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_contract public.contract_versions%rowtype;
  v_terms record;
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_obligation_id is null then
    raise exception 'invalid_stripe_test_payment_intent_request'
      using errcode = '22023';
  end if;

  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  join public.deals deal on deal.id = obligation.deal_id
  where obligation.id = p_obligation_id
    and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = v_actor and membership.revoked_at is null
    )
  for update of obligation, deal;
  if v_obligation.id is null then
    raise exception 'stripe_test_payment_intent_unavailable'
      using errcode = '42501';
  end if;
  select * into v_deal from public.deals deal
    where deal.id = v_obligation.deal_id;

  -- Returning the existing reservation/reference makes retries exact even if a
  -- webhook or prior response changed the obligation after the first request.
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id;
  if v_intent.obligation_id is not null then
    return query select v_intent.obligation_id, v_intent.contract_version,
      v_intent.amount_minor, v_intent.currency_code, v_intent.idempotency_key,
      v_intent.payment_intent_id, v_intent.payment_intent_status,
      v_intent.created_at;
    return;
  end if;

  if v_deal.stage <> 'payment_due'::public.cosign_deal_stage
      or v_deal.current_contract_version <> v_obligation.contract_version
      or v_obligation.submission_status <> 'not_reported'
      or v_obligation.funding_status <> 'not_received' then
    raise exception 'stripe_test_payment_intent_not_available'
      using errcode = '55000';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_obligation.contract_version
    for update;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_payment_signed_contract_required'
      using errcode = '55000';
  end if;
  select * into v_terms from cosign_private.resolve_supported_deal_payment_terms(
    v_contract.commercial_terms
  );
  if not coalesce(v_terms.is_supported, false)
      or v_terms.amount_minor <> v_obligation.amount_minor
      or v_terms.currency_code <> v_obligation.currency_code then
    raise exception 'stripe_test_payment_intent_terms_mismatch'
      using errcode = '55000';
  end if;

  insert into cosign_private.stripe_test_payment_intents (
    obligation_id, contract_version, amount_minor, currency_code,
    idempotency_key
  ) values (
    v_obligation.id, v_obligation.contract_version,
    v_obligation.amount_minor, v_obligation.currency_code,
    'cosign_staging_pi_' || pg_catalog.gen_random_uuid()::text
  );
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id;
  return query select v_intent.obligation_id, v_intent.contract_version,
    v_intent.amount_minor, v_intent.currency_code, v_intent.idempotency_key,
    v_intent.payment_intent_id, v_intent.payment_intent_status,
    v_intent.created_at;
end;
$$;
revoke all on function public.begin_my_stripe_test_payment_intent(uuid)
  from public, anon;
grant execute on function public.begin_my_stripe_test_payment_intent(uuid)
  to authenticated;

-- Bind only a Stripe response verified by the Staging Edge Function. The
-- service-role-only RPC checks the returned ID, amount, currency, metadata,
-- live-mode flag, and unconfirmed state against the reservation.
create function public.bind_stripe_test_payment_intent(
  p_obligation_id uuid,
  p_payment_intent_id text,
  p_amount_minor bigint,
  p_currency_code text,
  p_payment_intent_status text,
  p_livemode boolean,
  p_metadata_obligation_id uuid,
  p_metadata_contract_version integer
)
returns table (
  obligation_id uuid,
  payment_intent_id text,
  payment_intent_status text,
  amount_minor bigint,
  currency_code text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'stripe_test_payment_intent_service_role_required'
      using errcode = '42501';
  end if;
  if p_obligation_id is null or p_metadata_obligation_id is distinct from p_obligation_id
      or p_metadata_contract_version is null
      or p_payment_intent_id is null
      or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$'
      or p_amount_minor is null or p_amount_minor <= 0
      or p_amount_minor > 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payment_intent_status is distinct from 'requires_payment_method'
      or p_livemode is distinct from false then
    raise exception 'invalid_stripe_test_payment_intent_binding'
      using errcode = '22023';
  end if;
  select * into v_intent from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id for update;
  if v_intent.obligation_id is null then
    raise exception 'stripe_test_payment_intent_request_unavailable'
      using errcode = '55000';
  end if;
  if p_amount_minor <> v_intent.amount_minor
      or p_currency_code <> v_intent.currency_code
      or p_metadata_contract_version <> v_intent.contract_version then
    raise exception 'stripe_test_payment_intent_amount_mismatch'
      using errcode = '55000';
  end if;
  if v_intent.payment_intent_id is not null then
    if v_intent.payment_intent_id <> p_payment_intent_id
        or v_intent.payment_intent_status <> p_payment_intent_status then
      raise exception 'stripe_test_payment_intent_reference_conflict'
        using errcode = '23505';
    end if;
  else
    update cosign_private.stripe_test_payment_intents intent set
      payment_intent_id = p_payment_intent_id,
      payment_intent_status = p_payment_intent_status,
      bound_at = pg_catalog.clock_timestamp()
    where intent.obligation_id = p_obligation_id returning * into v_intent;
  end if;
  return query select v_intent.obligation_id, v_intent.payment_intent_id,
    v_intent.payment_intent_status, v_intent.amount_minor, v_intent.currency_code;
end;
$$;
revoke all on function public.bind_stripe_test_payment_intent(
  uuid, text, bigint, text, text, boolean, uuid, integer
) from public, anon, authenticated;
grant execute on function public.bind_stripe_test_payment_intent(
  uuid, text, bigint, text, text, boolean, uuid, integer
) to service_role;

-- Once a Test-mode PaymentIntent is reserved, prevent an overlapping manual
-- Brand-submitted payment report for the same obligation.
create function cosign_private.guard_payment_submission_against_test_intent()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.submission_status = 'not_reported'
      and new.submission_status = 'brand_reported_sent'
      and exists (
        select 1 from cosign_private.stripe_test_payment_intents intent
        where intent.obligation_id = old.id
      ) then
    raise exception 'stripe_test_payment_intent_reserved'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_payment_submission_against_test_intent()
  from public, anon, authenticated, service_role;
create trigger deal_payment_submission_test_intent_guard
  before update on public.deal_payment_obligations
  for each row execute function cosign_private.guard_payment_submission_against_test_intent();

-- Require the webhook's Stripe object reference to match the server-bound
-- PaymentIntent, while preserving the existing manual-report rule for other
-- payment providers. Existing event rows remain readable during migration.
drop function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text
);
create function public.apply_verified_deal_payment_provider_event(
  p_obligation_id uuid,
  p_provider_code text,
  p_provider_event_id text,
  p_event_type text,
  p_occurred_at timestamptz,
  p_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text,
  p_provider_object_id text default null
)
returns table (
  obligation_id uuid,
  funding_status text,
  payment_version integer,
  duplicate boolean
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_events%rowtype;
  v_intent cosign_private.stripe_test_payment_intents%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'verified_payment_event_service_role_required'
      using errcode = '42501';
  end if;
  if p_obligation_id is null or p_provider_code is null
      or p_provider_code !~ '^[a-z][a-z0-9_]{0,39}$'
      or p_provider_event_id is null
      or char_length(p_provider_event_id) not between 1 and 255
      or p_provider_event_id ~ '[[:cntrl:]]'
      or p_event_type not in ('funds_received', 'funds_cleared',
        'funding_returned_to_brand')
      or p_event_type is null
      or p_occurred_at is null
      or p_occurred_at > v_now + interval '5 minutes'
      or p_amount_minor is null or p_amount_minor <= 0
      or p_amount_minor > 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null
      or p_payload_sha256 !~ '^[0-9a-f]{64}$'
      or (p_provider_code = 'stripe_test'
        and (p_event_type <> 'funds_received'
          or p_provider_object_id is null
          or p_provider_object_id !~ '^pi_[A-Za-z0-9]+$'))
      or (p_provider_code <> 'stripe_test' and p_provider_object_id is not null) then
    raise exception 'invalid_verified_payment_event' using errcode = '22023';
  end if;
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
  end if;
  if p_amount_minor <> v_obligation.amount_minor
      or p_currency_code <> v_obligation.currency_code then
    raise exception 'verified_payment_event_amount_mismatch'
      using errcode = '55000';
  end if;
  if p_provider_code = 'stripe_test' then
    select * into v_intent from cosign_private.stripe_test_payment_intents intent
      where intent.obligation_id = p_obligation_id
        and intent.payment_intent_id = p_provider_object_id;
    if v_intent.obligation_id is null
        or v_intent.amount_minor <> p_amount_minor
        or v_intent.currency_code <> p_currency_code then
      raise exception 'verified_payment_event_intent_unbound'
        using errcode = '55000';
    end if;
  end if;

  select * into v_prior from cosign_private.deal_payment_events event
    where event.provider_code = p_provider_code
      and event.provider_event_id = p_provider_event_id;
  if v_prior.event_id is not null then
    if v_prior.obligation_id <> p_obligation_id
        or v_prior.event_type <> p_event_type
        or v_prior.occurred_at <> p_occurred_at
        or v_prior.amount_minor <> p_amount_minor
        or v_prior.currency_code <> p_currency_code
        or v_prior.payload_sha256 <> p_payload_sha256
        or v_prior.provider_object_id is distinct from p_provider_object_id then
      raise exception 'verified_payment_event_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status,
      v_obligation.version, true;
    return;
  end if;
  if not exists (
    select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = p_provider_code
      and adapter.verified_events_enabled
  ) then
    raise exception 'verified_payment_provider_not_configured'
      using errcode = '55000';
  end if;

  if p_event_type = 'funds_received' then
    if v_obligation.funding_status <> 'not_received'
        or (v_obligation.brand_submitted_at is null
          and p_provider_code <> 'stripe_test')
        or (v_obligation.brand_submitted_at is not null
          and p_occurred_at < v_obligation.brand_submitted_at)
        or (p_provider_code = 'stripe_test'
          -- Stripe's event.created is whole-second precision; compare at the
          -- same precision to avoid rejecting an event from the bind second.
          and p_occurred_at < pg_catalog.date_trunc('second', v_intent.bound_at)) then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'received',
      processor_funds_received_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  elsif p_event_type = 'funds_cleared' then
    if p_provider_code = 'stripe_test'
        or v_obligation.funding_status <> 'received'
        or v_obligation.processor_funds_received_at is null
        or p_occurred_at < v_obligation.processor_funds_received_at then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'cleared',
      processor_funds_cleared_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  else
    if p_provider_code = 'stripe_test'
        or v_obligation.funding_status not in ('not_received', 'received')
        or v_obligation.brand_submitted_at is null
        or p_occurred_at < v_obligation.brand_submitted_at
        or (v_obligation.processor_funds_received_at is not null
          and p_occurred_at < v_obligation.processor_funds_received_at) then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'returned',
      processor_funds_returned_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  end if;

  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, provider_code, provider_event_id,
    provider_object_id, amount_minor, currency_code, payload_sha256,
    occurred_at, recorded_at
  ) values (
    v_obligation.id, p_event_type, p_provider_code, p_provider_event_id,
    p_provider_object_id, p_amount_minor, p_currency_code, p_payload_sha256,
    p_occurred_at, v_now
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    null, 'deal_payment_provider_event_applied',
    'deal_payment_obligation', v_obligation.id,
    pg_catalog.jsonb_build_object('provider_code', p_provider_code,
      'event_type', p_event_type,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.funding_status,
    v_obligation.version, false;
end;
$$;
revoke all on function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text, text
) to service_role;

comment on table cosign_private.stripe_test_payment_intents is
  'One durable Staging Test-mode Stripe PaymentIntent reservation/reference per signed payment obligation; it is not a live funds-flow or payout record.';
comment on function public.begin_my_stripe_test_payment_intent(uuid) is
  'Reserves one exact, retryable Test-mode PaymentIntent request for the authenticated active Brand member using only server-derived signed obligation terms.';
comment on function public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer) is
  'Service-role-only one-time binding of a Stripe Test-mode PaymentIntent after the server validates its mode, metadata, amount, currency, and initial status.';
comment on function public.apply_verified_deal_payment_provider_event(
  uuid,text,text,text,timestamptz,bigint,text,text,text
) is
  'Service-role-only verified event reducer; Stripe Test-mode funds_received events additionally require the exact PaymentIntent reference bound to the same obligation.';

-- Accept only the captured amount bound to a live checkout quote. Stripe
-- capture records receipt of Brand funds. Clearance needs separate evidence.

begin;

alter table cosign_private.deal_payment_events
  add constraint deal_payment_event_stripe_live_capture_reference check (
    provider_code is distinct from 'stripe_live'
    or (event_type = 'funds_received' and provider_object_id is not null
      and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
  );

create table cosign_private.stripe_live_payment_charge_receipts (
  quote_id uuid primary key references cosign_private.stripe_live_payment_intent_bindings(quote_id)
    on delete restrict,
  charge_id text not null unique check (charge_id ~ '^ch_[A-Za-z0-9]+$'),
  payment_event_id bigint not null unique references cosign_private.deal_payment_events(event_id)
    on delete restrict
);

create table cosign_private.stripe_live_payment_capture_deliveries (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  quote_id uuid not null references cosign_private.stripe_live_payment_charge_receipts(quote_id)
    on delete restrict,
  occurred_at timestamptz not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  recorded_at timestamptz not null default pg_catalog.clock_timestamp()
);

alter table cosign_private.stripe_live_payment_charge_receipts enable row level security;
alter table cosign_private.stripe_live_payment_capture_deliveries enable row level security;
revoke all on cosign_private.stripe_live_payment_charge_receipts,
  cosign_private.stripe_live_payment_capture_deliveries from public, anon, authenticated, service_role;

create trigger stripe_live_payment_charge_receipts_immutable
  before update or delete on cosign_private.stripe_live_payment_charge_receipts
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();
create trigger stripe_live_payment_capture_deliveries_immutable
  before update or delete on cosign_private.stripe_live_payment_capture_deliveries
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();

create function cosign_private.stripe_live_payment_capture_matches(
  p_quote_id uuid, p_occurred_at timestamptz
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from cosign_private.stripe_live_payment_charge_receipts receipt
    join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = receipt.quote_id
    join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = quote.quote_id
    join cosign_private.deal_payment_events event on event.event_id = receipt.payment_event_id
    join cosign_private.stripe_live_payment_capture_deliveries delivery
      on delivery.provider_event_id = event.provider_event_id and delivery.quote_id = quote.quote_id
      and delivery.payload_sha256 = event.payload_sha256 and delivery.occurred_at = event.occurred_at
    where receipt.quote_id = p_quote_id and event.obligation_id = quote.obligation_id
      and event.provider_code = 'stripe_live' and event.event_type = 'funds_received'
      and event.provider_object_id = binding.payment_intent_id
      and event.amount_minor = quote.amount_minor and event.currency_code = quote.currency_code
      and event.occurred_at = p_occurred_at
  );
$$;
revoke all on function cosign_private.stripe_live_payment_capture_matches(uuid, timestamptz)
  from public, anon, authenticated, service_role;

-- A live reservation cannot be funded or cleared via a different provider's
-- generic reducer. Capture stacks the timeline fact and its receipt before
-- updating the obligation, all in one transaction.
create function cosign_private.require_stripe_live_payment_funding_evidence()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_quote_id uuid;
begin
  select quote.quote_id into v_quote_id from cosign_private.stripe_live_payment_quotes quote
    where quote.obligation_id = new.id;
  if v_quote_id is null then return new; end if;

  if old.funding_status = 'not_received' and new.funding_status = 'received'
      and cosign_private.stripe_live_payment_capture_matches(v_quote_id, new.processor_funds_received_at) then
    return new;
  end if;
  raise exception 'stripe_live_payment_funding_evidence_required' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.require_stripe_live_payment_funding_evidence()
  from public, anon, authenticated, service_role;
create trigger deal_payment_stripe_live_funding_guard
  before update of funding_status on public.deal_payment_obligations
  for each row when (new.funding_status is distinct from old.funding_status)
  execute function cosign_private.require_stripe_live_payment_funding_evidence();

create function public.apply_verified_stripe_live_payment_succeeded_event(
  p_obligation_id uuid,
  p_quote_id uuid,
  p_payment_intent_id text,
  p_charge_id text,
  p_contract_version integer,
  p_provider_event_id text,
  p_occurred_at timestamptz,
  p_charge_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text
)
returns table (obligation_id uuid, funding_status text, payment_version integer, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_binding cosign_private.stripe_live_payment_intent_bindings%rowtype;
  v_receipt cosign_private.stripe_live_payment_charge_receipts%rowtype;
  v_delivery cosign_private.stripe_live_payment_capture_deliveries%rowtype;
  v_event_id bigint;
  v_duplicate boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_capture_service_role_required' using errcode = '42501';
  end if;
  if p_obligation_id is null or p_quote_id is null
      or p_payment_intent_id is null or p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$'
      or p_charge_id is null or p_charge_id !~ '^ch_[A-Za-z0-9]+$'
      or p_contract_version is null or p_contract_version < 1
      or p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or p_occurred_at is null or not pg_catalog.isfinite(p_occurred_at)
      or p_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
      or p_charge_amount_minor is null or p_charge_amount_minor not between 1 and 99999999
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_stripe_live_payment_capture' using errcode = '22023';
  end if;

  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id for update;
  select * into v_quote from cosign_private.stripe_live_payment_quotes quote
    where quote.quote_id = p_quote_id and quote.obligation_id = p_obligation_id;
  select * into v_binding from cosign_private.stripe_live_payment_intent_bindings binding
    where binding.quote_id = p_quote_id and binding.payment_intent_id = p_payment_intent_id;
  if v_obligation.id is null or v_quote.quote_id is null or v_binding.quote_id is null
      or v_quote.contract_version <> p_contract_version
      or v_quote.contract_version <> v_obligation.contract_version
      or v_quote.amount_minor <> v_obligation.amount_minor
      or v_quote.brand_total_minor <> p_charge_amount_minor
      or v_quote.currency_code <> p_currency_code
      or v_quote.currency_code <> v_obligation.currency_code
      or p_occurred_at < pg_catalog.date_trunc('second', v_binding.bound_at)
      or v_obligation.submission_status <> 'not_reported' then
    raise exception 'stripe_live_payment_capture_mismatch' using errcode = '55000';
  end if;

  select * into v_receipt from cosign_private.stripe_live_payment_charge_receipts receipt
    where receipt.quote_id = v_quote.quote_id;
  if v_receipt.quote_id is not null and v_receipt.charge_id <> p_charge_id then
    raise exception 'stripe_live_payment_capture_conflict' using errcode = '23505';
  end if;
  select * into v_delivery from cosign_private.stripe_live_payment_capture_deliveries delivery
    where delivery.provider_event_id = p_provider_event_id;
  if found then
    if v_delivery.quote_id <> v_quote.quote_id or v_delivery.occurred_at <> p_occurred_at
        or v_delivery.payload_sha256 <> p_payload_sha256 then
      raise exception 'stripe_live_payment_capture_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status, v_obligation.version, true;
    return;
  end if;

  if not exists (
    select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled
    for share
  ) then
    raise exception 'stripe_live_payment_capture_not_configured' using errcode = '55000';
  end if;

  v_duplicate := v_receipt.quote_id is not null;
  if not v_duplicate then
    if v_obligation.funding_status <> 'not_received' then
      raise exception 'stripe_live_payment_capture_out_of_order' using errcode = '55000';
    end if;

    insert into cosign_private.deal_payment_events (
      obligation_id, event_type, provider_code, provider_event_id, provider_object_id,
      amount_minor, currency_code, payload_sha256, occurred_at
    ) values (
      v_obligation.id, 'funds_received', 'stripe_live', p_provider_event_id, p_payment_intent_id,
      v_quote.amount_minor, v_quote.currency_code, p_payload_sha256, p_occurred_at
    ) returning event_id into v_event_id;

    insert into cosign_private.stripe_live_payment_charge_receipts (quote_id, charge_id, payment_event_id)
      values (v_quote.quote_id, p_charge_id, v_event_id);
  end if;

  -- Stripe can deliver separate event objects for the same capture. Keep each
  -- event ID for replay checks while applying the capture once per quote/charge.
  insert into cosign_private.stripe_live_payment_capture_deliveries (
    provider_event_id, quote_id, occurred_at, payload_sha256
  ) values (p_provider_event_id, v_quote.quote_id, p_occurred_at, p_payload_sha256);

  if not v_duplicate then
    update public.deal_payment_obligations obligation set
      funding_status = 'received', processor_funds_received_at = p_occurred_at,
      version = obligation.version + 1
    where obligation.id = v_obligation.id returning * into v_obligation;

    insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      values (null, 'deal_payment_provider_event_applied', 'deal_payment_obligation', v_obligation.id,
        pg_catalog.jsonb_build_object('provider_code', 'stripe_live', 'event_type', 'funds_received',
          'payment_version', v_obligation.version));
  end if;

  return query select v_obligation.id, v_obligation.funding_status, v_obligation.version, v_duplicate;
end;
$$;
revoke all on function public.apply_verified_stripe_live_payment_succeeded_event(
  uuid, uuid, text, text, integer, text, timestamptz, bigint, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_live_payment_succeeded_event(
  uuid, uuid, text, text, integer, text, timestamptz, bigint, text, text
) to service_role;

create function public.get_my_stripe_live_checkout_status(
  p_deal_id uuid, p_obligation_id uuid, p_quote_id uuid, p_payment_intent_id text
)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_obligation public.deal_payment_obligations%rowtype;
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

  select obligation.* into v_obligation from public.deal_payment_obligations obligation
  join cosign_private.stripe_live_payment_quotes quote
    on quote.obligation_id = obligation.id and quote.quote_id = p_quote_id
    and quote.contract_version = obligation.contract_version
    and quote.amount_minor = obligation.amount_minor and quote.currency_code = obligation.currency_code
  join cosign_private.stripe_live_payment_intent_bindings binding
    on binding.quote_id = quote.quote_id and binding.payment_intent_id = p_payment_intent_id
  where obligation.deal_id = p_deal_id and obligation.id = p_obligation_id;

  if not found then return 'unverified'; end if;
  if v_obligation.funding_status = 'not_received' then return 'pending'; end if;
  if v_obligation.funding_status = 'received' and cosign_private.stripe_live_payment_capture_matches(
    p_quote_id, v_obligation.processor_funds_received_at
  ) then return 'processing'; end if;
  return 'closed';
end;
$$;
revoke all on function public.get_my_stripe_live_checkout_status(uuid, uuid, uuid, text)
  from public, anon, service_role;
grant execute on function public.get_my_stripe_live_checkout_status(uuid, uuid, uuid, text) to authenticated;

commit;

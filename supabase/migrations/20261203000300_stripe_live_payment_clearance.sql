-- Release the signed Creator principal only after the captured charge has an
-- available Stripe balance transaction. Credentials and schedules stay unset.

begin;

alter table cosign_private.deal_payment_events
  drop constraint deal_payment_event_stripe_live_capture_reference,
  add constraint deal_payment_event_stripe_live_reference check (
    provider_code is distinct from 'stripe_live'
    or (event_type in ('funds_received', 'funds_cleared') and provider_object_id is not null
      and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
  );

create table cosign_private.stripe_live_payment_clearance_queue (
  quote_id uuid primary key references cosign_private.stripe_live_payment_charge_receipts(quote_id)
    on delete restrict,
  next_check_at timestamptz not null default pg_catalog.clock_timestamp()
);
create index stripe_live_payment_clearance_queue_due
  on cosign_private.stripe_live_payment_clearance_queue(next_check_at, quote_id);

create table cosign_private.stripe_live_payment_clearance_receipts (
  quote_id uuid primary key references cosign_private.stripe_live_payment_charge_receipts(quote_id)
    on delete restrict,
  balance_transaction_id text not null unique check (balance_transaction_id ~ '^txn_[A-Za-z0-9]+$'),
  payment_event_id bigint not null unique references cosign_private.deal_payment_events(event_id) on delete restrict,
  gross_minor bigint not null check (gross_minor between 1 and 99999999),
  fee_minor bigint not null check (fee_minor >= 0),
  net_minor bigint not null check (net_minor > 0 and net_minor = gross_minor - fee_minor),
  available_at timestamptz not null check (pg_catalog.isfinite(available_at)),
  checked_at timestamptz not null check (pg_catalog.isfinite(checked_at) and checked_at >= available_at)
);

alter table cosign_private.stripe_live_payment_clearance_queue enable row level security;
alter table cosign_private.stripe_live_payment_clearance_receipts enable row level security;
revoke all on cosign_private.stripe_live_payment_clearance_queue,
  cosign_private.stripe_live_payment_clearance_receipts from public, anon, authenticated, service_role;
create trigger stripe_live_payment_clearance_receipts_immutable
  before update or delete on cosign_private.stripe_live_payment_clearance_receipts
  for each row execute function cosign_private.reject_stripe_live_payment_history_mutation();

create function cosign_private.queue_stripe_live_payment_clearance()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into cosign_private.stripe_live_payment_clearance_queue (quote_id) values (new.quote_id);
  return new;
end;
$$;
revoke all on function cosign_private.queue_stripe_live_payment_clearance()
  from public, anon, authenticated, service_role;
create trigger stripe_live_capture_requires_clearance_check
  after insert on cosign_private.stripe_live_payment_charge_receipts
  for each row execute function cosign_private.queue_stripe_live_payment_clearance();

insert into cosign_private.stripe_live_payment_clearance_queue (quote_id)
select quote.quote_id from cosign_private.stripe_live_payment_quotes quote
join public.deal_payment_obligations obligation on obligation.id = quote.obligation_id
where obligation.funding_status = 'received'
  and cosign_private.stripe_live_payment_capture_matches(quote.quote_id, obligation.processor_funds_received_at)
on conflict do nothing;

create function public.claim_stripe_live_payment_clearance(p_limit integer)
returns table (
  obligation_id uuid, quote_id uuid, payment_intent_id text, charge_id text,
  brand_total_minor bigint, creator_amount_minor bigint, currency_code text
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

  -- Reserve only a small batch. The due time is also the retry time for
  -- pending charges, worker crashes, and transient provider/database failures.
  return query with due as (
    select queued.quote_id from cosign_private.stripe_live_payment_clearance_queue queued
    join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = queued.quote_id
    join public.deal_payment_obligations obligation on obligation.id = quote.obligation_id
    where queued.next_check_at <= v_now and obligation.funding_status = 'received'
      and cosign_private.stripe_live_payment_capture_matches(quote.quote_id, obligation.processor_funds_received_at)
    order by queued.next_check_at, queued.quote_id
    limit p_limit for update of queued skip locked
  ), claimed as (
    update cosign_private.stripe_live_payment_clearance_queue queued
      set next_check_at = v_now + interval '15 minutes'
    from due where queued.quote_id = due.quote_id returning queued.quote_id
  )
  select quote.obligation_id, quote.quote_id, binding.payment_intent_id, captured.charge_id,
    quote.brand_total_minor, quote.amount_minor, quote.currency_code
  from claimed
  join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = claimed.quote_id
  join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = claimed.quote_id
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = claimed.quote_id;
end;
$$;
revoke all on function public.claim_stripe_live_payment_clearance(integer) from public, anon, authenticated;
grant execute on function public.claim_stripe_live_payment_clearance(integer) to service_role;

create function cosign_private.stripe_live_payment_clearance_matches(p_quote_id uuid, p_checked_at timestamptz)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from cosign_private.stripe_live_payment_clearance_receipts receipt
    join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = receipt.quote_id
    join cosign_private.stripe_live_payment_intent_bindings binding on binding.quote_id = quote.quote_id
    join cosign_private.deal_payment_events event on event.event_id = receipt.payment_event_id
    where receipt.quote_id = p_quote_id and receipt.checked_at = p_checked_at
      and receipt.gross_minor = quote.brand_total_minor and receipt.net_minor >= quote.amount_minor
      and event.obligation_id = quote.obligation_id and event.provider_code = 'stripe_live'
      and event.event_type = 'funds_cleared' and event.provider_object_id = binding.payment_intent_id
      and event.provider_event_id = 'balance:' || receipt.balance_transaction_id
      and event.occurred_at = receipt.checked_at
      and event.amount_minor = quote.amount_minor and event.currency_code = quote.currency_code
  );
$$;
revoke all on function cosign_private.stripe_live_payment_clearance_matches(uuid, timestamptz)
  from public, anon, authenticated, service_role;

create or replace function cosign_private.require_stripe_live_payment_funding_evidence()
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
  if old.funding_status = 'received' and new.funding_status = 'cleared'
      and cosign_private.stripe_live_payment_clearance_matches(v_quote_id, new.processor_funds_cleared_at) then
    return new;
  end if;
  raise exception 'stripe_live_payment_funding_evidence_required' using errcode = '55000';
end;
$$;

create function public.apply_verified_stripe_live_payment_clearance(
  p_quote_id uuid, p_charge_id text, p_balance_transaction_id text,
  p_gross_minor bigint, p_fee_minor bigint, p_net_minor bigint, p_currency_code text,
  p_available_at timestamptz, p_checked_at timestamptz, p_payload_sha256 text
)
returns table (obligation_id uuid, funding_status text, payment_version integer, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_now timestamptz;
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_binding cosign_private.stripe_live_payment_intent_bindings%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_prior cosign_private.stripe_live_payment_clearance_receipts%rowtype;
  v_event_id bigint;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_payment_clearance_service_role_required' using errcode = '42501';
  end if;
  if p_quote_id is null or p_charge_id is null or p_charge_id !~ '^ch_[A-Za-z0-9]+$'
      or p_balance_transaction_id is null or p_balance_transaction_id !~ '^txn_[A-Za-z0-9]+$'
      or p_gross_minor is null or p_gross_minor not between 1 and 99999999
      or p_fee_minor is null or p_fee_minor not between 0 and 99999999
      or p_net_minor is null or p_net_minor <= 0 or p_net_minor <> p_gross_minor - p_fee_minor
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_available_at is null or not pg_catalog.isfinite(p_available_at)
      or p_checked_at is null or not pg_catalog.isfinite(p_checked_at)
      or p_available_at > p_checked_at
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_stripe_live_payment_clearance' using errcode = '22023';
  end if;

  select quote.* into v_quote from cosign_private.stripe_live_payment_quotes quote
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = quote.quote_id
  where quote.quote_id = p_quote_id and captured.charge_id = p_charge_id;
  if not found or v_quote.brand_total_minor <> p_gross_minor
      or v_quote.currency_code <> p_currency_code or p_net_minor < v_quote.amount_minor then
    raise exception 'stripe_live_payment_clearance_mismatch' using errcode = '55000';
  end if;
  select * into strict v_binding from cosign_private.stripe_live_payment_intent_bindings binding
    where binding.quote_id = p_quote_id;
  select deal.* into strict v_deal from public.deals deal
  join public.deal_payment_obligations obligation on obligation.deal_id = deal.id
  where obligation.id = v_quote.obligation_id for update of deal;
  select * into strict v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_quote.obligation_id for update;
  if v_obligation.contract_version <> v_quote.contract_version
      or v_obligation.amount_minor <> v_quote.amount_minor or v_obligation.currency_code <> v_quote.currency_code
      or not cosign_private.stripe_live_payment_capture_matches(p_quote_id, v_obligation.processor_funds_received_at) then
    raise exception 'stripe_live_payment_clearance_mismatch' using errcode = '55000';
  end if;

  select * into v_prior from cosign_private.stripe_live_payment_clearance_receipts receipt
    where receipt.quote_id = p_quote_id;
  if found then
    if v_prior.balance_transaction_id <> p_balance_transaction_id or v_prior.gross_minor <> p_gross_minor
        or v_prior.fee_minor <> p_fee_minor or v_prior.net_minor <> p_net_minor
        or v_prior.available_at <> p_available_at then
      raise exception 'stripe_live_payment_clearance_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status, v_obligation.version, true;
    return;
  end if;
  if not exists (select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled for share) then
    raise exception 'stripe_live_payment_clearance_not_configured' using errcode = '55000';
  end if;

  v_now := pg_catalog.clock_timestamp();
  if v_obligation.funding_status <> 'received' or p_checked_at < v_obligation.processor_funds_received_at
      or p_checked_at < v_now - interval '5 minutes' or p_checked_at > v_now + interval '10 seconds'
      or p_available_at > v_now then
    raise exception 'stripe_live_payment_clearance_out_of_order' using errcode = '55000';
  end if;

  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, provider_code, provider_event_id, provider_object_id,
    amount_minor, currency_code, payload_sha256, occurred_at
  ) values (
    v_quote.obligation_id, 'funds_cleared', 'stripe_live', 'balance:' || p_balance_transaction_id,
    v_binding.payment_intent_id, v_quote.amount_minor, v_quote.currency_code, p_payload_sha256, p_checked_at
  ) returning event_id into v_event_id;
  insert into cosign_private.stripe_live_payment_clearance_receipts (
    quote_id, balance_transaction_id, payment_event_id, gross_minor, fee_minor, net_minor, available_at, checked_at
  ) values (
    p_quote_id, p_balance_transaction_id, v_event_id, p_gross_minor, p_fee_minor, p_net_minor, p_available_at, p_checked_at
  );

  -- The existing credit trigger checks the approved work and contract and uses
  -- the obligation as its unique wallet source. Roll back unless it credited.
  update public.deal_payment_obligations obligation set
    funding_status = 'cleared', processor_funds_cleared_at = p_checked_at, version = obligation.version + 1
  where obligation.id = v_obligation.id returning * into v_obligation;
  if not exists (
    select 1 from cosign_private.creator_wallet_ledger_entries entry
    where entry.source_key = 'creator_payment_cleared:' || v_obligation.id::text
      and entry.entry_type = 'creator_payment' and entry.owner_user_id = v_deal.creator_user_id
      and entry.deal_id = v_deal.id and entry.amount_minor = v_quote.amount_minor and entry.currency_code = v_quote.currency_code
  ) then
    raise exception 'stripe_live_payment_credit_unavailable' using errcode = '55000';
  end if;
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
    values (null, 'deal_payment_provider_event_applied', 'deal_payment_obligation', v_obligation.id,
      pg_catalog.jsonb_build_object('provider_code', 'stripe_live', 'event_type', 'funds_cleared',
        'payment_version', v_obligation.version));
  delete from cosign_private.stripe_live_payment_clearance_queue queued where queued.quote_id = p_quote_id;
  return query select v_obligation.id, v_obligation.funding_status, v_obligation.version, false;
end;
$$;
revoke all on function public.apply_verified_stripe_live_payment_clearance(
  uuid, text, text, bigint, bigint, bigint, text, timestamptz, timestamptz, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_live_payment_clearance(
  uuid, text, text, bigint, bigint, bigint, text, timestamptz, timestamptz, text
) to service_role;

create or replace function public.get_my_stripe_live_checkout_status(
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
  if v_obligation.funding_status = 'cleared' and cosign_private.stripe_live_payment_clearance_matches(
    p_quote_id, v_obligation.processor_funds_cleared_at
  ) then return 'cleared'; end if;
  return 'closed';
end;
$$;

commit;

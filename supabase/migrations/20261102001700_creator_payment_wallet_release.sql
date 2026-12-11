-- Complete the Creator's internal payment workflow only after all three facts are true:
-- (1) the Brand approved the completed delivery and the deal is payment_due,
-- (2) the signed on-completion obligation is provider-confirmed cleared, and
-- (3) the clear event was accepted by the service-only verified-event reducer.
-- Test/sandbox events never release a balance. This records an internal
-- payable; it does not create a Stripe transfer, withdrawal, or payout.

create function cosign_private.credit_cleared_creator_payment(
  p_obligation_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_terms record;
  v_entry cosign_private.creator_wallet_ledger_entries%rowtype;
  v_inserted integer := 0;
  v_source_key text;
begin
  if p_obligation_id is null then return false; end if;

  -- Serialize duplicate clear notifications for this obligation.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('creator-payment-release:' || p_obligation_id::text, 0)
  );

  select * into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.id = p_obligation_id;
  if v_obligation.id is null or v_obligation.funding_status <> 'cleared'
      or v_obligation.processor_funds_cleared_at is null then
    return false;
  end if;

  select * into v_deal
  from public.deals deal
  where deal.id = v_obligation.deal_id;
  if v_deal.id is null or v_deal.stage not in (
        'payment_due'::public.cosign_deal_stage,
        'completed'::public.cosign_deal_stage
      )
      or v_deal.current_contract_version <> v_obligation.contract_version then
    return false;
  end if;

  -- The payment obligation alone is not proof the Brand approved delivery.
  if not exists (
    select 1 from cosign_private.deal_completion_requests request
    where request.deal_id = v_deal.id
      and request.operation = 'approve_completion'
      and request.resulting_stage = 'payment_due'
      and request.obligation_id = v_obligation.id
      and request.contract_version = v_obligation.contract_version
  ) then
    return false;
  end if;

  select * into v_contract
  from public.contract_versions contract
  where contract.deal_id = v_deal.id
    and contract.version = v_obligation.contract_version;
  if v_contract.deal_id is null
      or v_contract.state not in (
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      ) or v_contract.signed_at is null then
    return false;
  end if;

  select * into v_terms
  from cosign_private.resolve_supported_deal_payment_terms(v_contract.commercial_terms);
  if not coalesce(v_terms.is_supported, false)
      or v_terms.amount_minor <> v_obligation.amount_minor
      or v_terms.currency_code <> v_obligation.currency_code then
    return false;
  end if;

  -- A row can enter this private event ledger only through the service-role
  -- reducer, which checks the configured verifier, exact amount, currency,
  -- event order, and (for Stripe Test) the bound PaymentIntent. Exclude all
  -- non-production adapters here, even if their clear event is otherwise valid.
  if not exists (
    select 1 from cosign_private.deal_payment_events event
    where event.obligation_id = v_obligation.id
      and event.event_type = 'funds_cleared'
      and event.amount_minor = v_obligation.amount_minor
      and event.currency_code = v_obligation.currency_code
      and event.occurred_at >= v_obligation.processor_funds_cleared_at
      and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
  ) then
    return false;
  end if;

  v_source_key := 'creator_payment_cleared:' || v_obligation.id::text;

  -- A retry after the atomic completion already committed is a no-op after
  -- verifying that the existing ledger row is the exact same payable.
  if v_deal.stage = 'completed'::public.cosign_deal_stage then
    select * into v_entry
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.source_key = v_source_key;
    if v_entry.id is null then return false; end if;
    if v_entry.owner_user_id <> v_deal.creator_user_id
        or v_entry.currency_code <> v_obligation.currency_code
        or v_entry.amount_minor <> v_obligation.amount_minor
        or v_entry.entry_type <> 'creator_payment'
        or v_entry.deal_id <> v_deal.id then
      raise exception 'creator_payment_ledger_conflict' using errcode = '23505';
    end if;
    return true;
  end if;

  -- Add the internal payable before completing the deal so the existing
  -- completion triggers can create review/referral state from verified funds.
  -- Any later state/archive failure raises and rolls this insert back atomically.
  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
  ) values (
    v_deal.creator_user_id, v_obligation.currency_code, v_obligation.amount_minor,
    'creator_payment', v_source_key, v_deal.id
  ) on conflict (source_key) do nothing;
  get diagnostics v_inserted = row_count;

  if v_inserted = 0 then
    select * into v_entry
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.source_key = v_source_key;
    if v_entry.id is null
        or v_entry.owner_user_id <> v_deal.creator_user_id
        or v_entry.currency_code <> v_obligation.currency_code
        or v_entry.amount_minor <> v_obligation.amount_minor
        or v_entry.entry_type <> 'creator_payment'
        or v_entry.deal_id <> v_deal.id then
      raise exception 'creator_payment_ledger_conflict' using errcode = '23505';
    end if;
  end if;

  update public.deals deal set stage = 'completed'::public.cosign_deal_stage
  where deal.id = v_deal.id and deal.stage = 'payment_due';
  if not found then
    raise exception 'creator_payment_deal_completion_conflict' using errcode = '40001';
  end if;

  update public.contract_versions contract set
    state = 'completed_archive'::public.cosign_contract_state
  where contract.deal_id = v_deal.id
    and contract.version = v_obligation.contract_version
    and contract.state = 'signed'::public.cosign_contract_state;
  if not found then
    raise exception 'creator_payment_contract_archive_conflict' using errcode = '40001';
  end if;

  return true;
end;
$$;
revoke all on function cosign_private.credit_cleared_creator_payment(uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.credit_creator_payment_from_obligation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.funding_status = 'cleared' and old.funding_status is distinct from new.funding_status then
    perform cosign_private.credit_cleared_creator_payment(new.id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.credit_creator_payment_from_obligation()
  from public, anon, authenticated;
create trigger cleared_deal_payment_wallet_credit
  after update of funding_status on public.deal_payment_obligations
  for each row when (new.funding_status = 'cleared')
  execute function cosign_private.credit_creator_payment_from_obligation();

create function cosign_private.credit_creator_payment_from_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.event_type = 'funds_cleared' then
    perform cosign_private.credit_cleared_creator_payment(new.obligation_id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.credit_creator_payment_from_event()
  from public, anon, authenticated;
create trigger verified_payment_clear_wallet_credit
  after insert on cosign_private.deal_payment_events
  for each row when (new.event_type = 'funds_cleared')
  execute function cosign_private.credit_creator_payment_from_event();

comment on function cosign_private.credit_cleared_creator_payment(uuid) is
  'Internal idempotent release reducer: credits the exact signed amount, completes the explicitly Brand-approved deal, and archives its contract only after a matching non-Test provider funds_cleared event has been accepted. It never initiates transfers or payouts.';

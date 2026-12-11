-- Pause clearance and unpaid Live withdrawals on verified formal disputes.
-- Existing reversal/settlement reducers still own all ledger movements.
begin;

create table cosign_private.stripe_live_disputes (
  dispute_id text primary key check (dispute_id ~ '^(dp|du)_[A-Za-z0-9]+$'),
  quote_id uuid not null references cosign_private.stripe_live_payment_charge_receipts(quote_id),
  gross_minor bigint not null check (gross_minor between 1 and 99999999),
  disposition text not null check (disposition in (
    'open', 'awaiting_funds', 'released', 'lost', 'loss_pending_withdrawal', 'needs_review'
  )),
  latest_event_at timestamptz not null,
  latest_event_priority integer not null check (latest_event_priority between 1 and 4),
  last_open_at timestamptz
);
create index stripe_live_disputes_held_quote on cosign_private.stripe_live_disputes(quote_id)
  where disposition in ('open', 'awaiting_funds', 'loss_pending_withdrawal', 'needs_review');

create table cosign_private.stripe_live_dispute_deliveries (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  dispute_id text not null references cosign_private.stripe_live_disputes(dispute_id),
  event_kind text not null,
  provider_status text not null,
  occurred_at timestamptz not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$')
);
alter table cosign_private.stripe_live_disputes enable row level security;
alter table cosign_private.stripe_live_dispute_deliveries enable row level security;
revoke all on cosign_private.stripe_live_disputes, cosign_private.stripe_live_dispute_deliveries
  from public, anon, authenticated, service_role;
create trigger stripe_live_dispute_delivery_immutable before update or delete
  on cosign_private.stripe_live_dispute_deliveries for each row
  execute function cosign_private.reject_stripe_live_payment_history_mutation();

create function cosign_private.creator_wallet_live_dispute_held(p_owner uuid, p_currency text)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from cosign_private.stripe_live_disputes dispute
    join cosign_private.stripe_live_payment_quotes quote on quote.quote_id = dispute.quote_id
    join public.deal_payment_obligations obligation on obligation.id = quote.obligation_id
    join public.deals deal on deal.id = obligation.deal_id
    where deal.creator_user_id = p_owner and quote.currency_code = p_currency
      and obligation.funding_status = 'cleared'
      and dispute.disposition in ('open', 'awaiting_funds', 'loss_pending_withdrawal', 'needs_review')
  );
$$;
revoke all on function cosign_private.creator_wallet_live_dispute_held(uuid,text)
  from public, anon, authenticated, service_role;

create or replace function cosign_private.creator_wallet_withdrawal_public_record(
  p_request cosign_private.creator_wallet_withdrawal_requests
)
returns jsonb language sql stable set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'withdrawal_id', (p_request).withdrawal_id, 'request_id', (p_request).request_id, 'quote_id', (p_request).quote_id,
    'currency_code', (p_request).currency_code, 'amount_minor', (p_request).amount_minor,
    'cosign_fee_minor', (p_request).cosign_fee_minor, 'stripe_fee_minor', (p_request).stripe_fee_minor,
    'payout_amount_minor', (p_request).payout_amount_minor, 'status', (p_request).status,
    'payout_state', (p_request).payout_state, 'provider_error_code', (p_request).provider_error_code,
    'requested_at', (p_request).requested_at, 'cancelled_at', (p_request).cancelled_at, 'paid_at', (p_request).paid_at
  ) || case when (p_request).provider_mode = 'live' then pg_catalog.jsonb_build_object(
    'provider_mode', 'live', 'requires_review', exists (
      select 1 from cosign_private.creator_wallet_live_payout_execution execution
      where execution.withdrawal_id = (p_request).withdrawal_id and execution.needs_reconciliation
    ), 'payment_dispute_hold', (p_request).status = 'requested'
      and (p_request).payout_state in ('not_started', 'processing')
      and cosign_private.creator_wallet_live_dispute_held((p_request).owner_user_id, (p_request).currency_code)
  ) else '{}'::jsonb end;
$$;

create function public.apply_verified_stripe_live_dispute_state(
  p_charge_id text, p_payment_intent_id text, p_dispute_id text, p_event_id text,
  p_occurred_at timestamptz, p_gross_minor bigint, p_currency_code text,
  p_dispute_status text, p_dispute_event text, p_payload_sha256 text
)
returns table (obligation_id uuid, funding_status text, ignored boolean, duplicate boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_quote cosign_private.stripe_live_payment_quotes%rowtype;
  v_binding cosign_private.stripe_live_payment_intent_bindings%rowtype;
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_case cosign_private.stripe_live_disputes%rowtype;
  v_delivery cosign_private.stripe_live_dispute_deliveries%rowtype;
  v_loss cosign_private.stripe_live_payment_reversal_receipts%rowtype;
  v_priority integer;
  v_changes_state boolean;
  v_outcome text;
  v_last_open_at timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_dispute_service_role_required' using errcode = '42501';
  end if;
  if coalesce(p_charge_id,'') !~ '^ch_[A-Za-z0-9]+$'
      or (p_payment_intent_id is not null and p_payment_intent_id !~ '^pi_[A-Za-z0-9]+$')
      or coalesce(p_dispute_id,'') !~ '^(dp|du)_[A-Za-z0-9]+$'
      or coalesce(p_event_id,'') !~ '^evt_[A-Za-z0-9]+$'
      or p_occurred_at is null or not pg_catalog.isfinite(p_occurred_at)
      or p_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
      or p_gross_minor is null or p_gross_minor not between 1 and 99999999
      or coalesce(p_currency_code,'') !~ '^[A-Z]{3}$'
      or coalesce(p_dispute_status,'') not in ('needs_response','under_review','appeal_needs_response','appeal_under_review','won','lost')
      or coalesce(p_dispute_event,'') not in ('created','updated','funds_withdrawn','funds_reinstated','closed')
      or (p_dispute_event = 'closed' and p_dispute_status not in ('won','lost'))
      or coalesce(p_payload_sha256,'') !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_stripe_live_dispute_state' using errcode = '22023';
  end if;

  select quote.* into v_quote from cosign_private.stripe_live_payment_quotes quote
  join cosign_private.stripe_live_payment_charge_receipts captured on captured.quote_id = quote.quote_id
  where captured.charge_id = p_charge_id;
  if not found then
    if exists (select 1 from cosign_private.stripe_live_disputes dispute where dispute.dispute_id = p_dispute_id)
        or exists (select 1 from cosign_private.stripe_live_dispute_deliveries delivery where delivery.provider_event_id = p_event_id)
        or exists (select 1 from cosign_private.stripe_live_payment_reversal_receipts reversal
          where reversal.provider_adjustment_id = p_dispute_id) then
      raise exception 'stripe_live_dispute_conflict' using errcode = '23505';
    end if;
    if p_payment_intent_id is null or exists (select 1 from cosign_private.stripe_live_payment_intent_bindings binding
        where binding.payment_intent_id = p_payment_intent_id) then
      raise exception 'stripe_live_dispute_capture_unavailable' using errcode = '55000';
    end if;
    return query select null::uuid, null::text, true, false;
    return;
  end if;

  select * into strict v_binding from cosign_private.stripe_live_payment_intent_bindings binding
    where binding.quote_id = v_quote.quote_id;
  select deal.* into strict v_deal from public.deals deal
    join public.deal_payment_obligations obligation on obligation.deal_id = deal.id
    where obligation.id = v_quote.obligation_id for update of deal;
  select * into strict v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_quote.obligation_id for update;
  if (p_payment_intent_id is not null and p_payment_intent_id <> v_binding.payment_intent_id)
      or p_currency_code <> v_quote.currency_code or p_gross_minor > v_quote.brand_total_minor
      or v_obligation.contract_version <> v_quote.contract_version or v_obligation.amount_minor <> v_quote.amount_minor
      or v_obligation.currency_code <> v_quote.currency_code
      or v_obligation.funding_status not in ('received','cleared','returned')
      or not cosign_private.stripe_live_payment_capture_matches(v_quote.quote_id, v_obligation.processor_funds_received_at)
      or p_occurred_at < pg_catalog.date_trunc('second', v_obligation.processor_funds_received_at) then
    raise exception 'stripe_live_dispute_mismatch' using errcode = '55000';
  end if;

  select * into v_case from cosign_private.stripe_live_disputes dispute where dispute.dispute_id = p_dispute_id;
  if found and (v_case.quote_id <> v_quote.quote_id or v_case.gross_minor <> p_gross_minor) then
    raise exception 'stripe_live_dispute_conflict' using errcode = '23505';
  end if;
  select * into v_delivery from cosign_private.stripe_live_dispute_deliveries delivery where delivery.provider_event_id = p_event_id;
  if found then
    if v_delivery.dispute_id <> p_dispute_id or v_delivery.occurred_at <> p_occurred_at
        or v_delivery.event_kind <> p_dispute_event or v_delivery.provider_status <> p_dispute_status
        or v_delivery.payload_sha256 <> p_payload_sha256 then
      raise exception 'stripe_live_dispute_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status, false, true;
    return;
  end if;
  if not exists (select 1 from cosign_private.deal_payment_provider_adapters adapter
      where adapter.provider_code = 'stripe_live' and adapter.verified_events_enabled for share) then
    raise exception 'stripe_live_dispute_not_configured' using errcode = '55000';
  end if;

  select * into v_loss from cosign_private.stripe_live_payment_reversal_receipts reversal
    where reversal.provider_adjustment_id = p_dispute_id;
  if found and (v_loss.quote_id <> v_quote.quote_id or v_loss.event_type <> 'chargeback' or v_loss.gross_minor <> p_gross_minor) then
    raise exception 'stripe_live_dispute_conflict' using errcode = '23505';
  end if;

  v_priority := case
    when p_dispute_event = 'funds_reinstated' and p_dispute_status = 'won' then 4
    when p_dispute_event = 'closed' and p_dispute_status = 'lost' then 3
    when p_dispute_status = 'won' then 2
    else 1
  end;
  v_changes_state := v_case.dispute_id is null
    or (p_occurred_at, v_priority) > (v_case.latest_event_at, v_case.latest_event_priority)
    or (v_priority = 4 and v_case.disposition = 'awaiting_funds'
      and (v_case.last_open_at is null or p_occurred_at >= v_case.last_open_at));
  if v_changes_state then
    v_last_open_at := v_case.last_open_at;
    if v_priority = 3 then
      -- The existing allocator locks requested withdrawals before the wallet.
      -- Keep that order so final losses and payout steps cannot deadlock.
      perform * from public.apply_verified_stripe_live_payment_reversal(
        p_charge_id, p_payment_intent_id, p_dispute_id, 'chargeback', p_event_id,
        p_occurred_at, p_gross_minor, p_currency_code, p_payload_sha256
      );
      select * into strict v_obligation from public.deal_payment_obligations obligation where obligation.id = v_quote.obligation_id;
      v_outcome := 'lost';
      if v_case.disposition = 'needs_review' then
        v_outcome := 'needs_review';
      elsif v_case.disposition = 'loss_pending_withdrawal' or (exists (
        select 1 from cosign_private.stripe_live_payment_reversal_receipts reversal
        join cosign_private.deal_payment_adjustment_events event on event.provider_event_id = reversal.canonical_event_id
          and event.provider_code = 'stripe_live' and event.obligation_id = v_obligation.id
        join cosign_private.creator_payment_adjustment_allocations allocation on allocation.adjustment_event_id = event.event_id
        where reversal.provider_adjustment_id = p_dispute_id and allocation.cosign_absorbed_minor > 0
      ) and exists (
        select 1 from cosign_private.creator_wallet_withdrawal_requests request
        where request.owner_user_id = v_deal.creator_user_id and request.currency_code = v_quote.currency_code
          and request.provider_mode = 'live' and request.status = 'requested'
      )) then
        -- Closing a reservation does not recover a loss that was excluded from
        -- the Wallet debit. Keep this blocked until the ledger is reconciled.
        v_outcome := 'loss_pending_withdrawal';
      end if;
    elsif v_case.disposition = 'needs_review' or (v_loss.provider_adjustment_id is not null
        and (v_priority in (2,4) or p_occurred_at > v_loss.occurred_at)) then
      -- A return after a booked loss needs the original allocation reconciled.
      v_outcome := 'needs_review';
    elsif v_priority = 4 then
      v_outcome := 'released';
    elsif v_priority = 2 then
      v_outcome := case when v_case.disposition = 'released' then 'released' else 'awaiting_funds' end;
    else
      v_last_open_at := p_occurred_at;
      v_outcome := case when v_loss.provider_adjustment_id is not null then 'lost' else 'open' end;
    end if;

    -- Quote, reserve, and authorize take this same Wallet lock. Advancing the
    -- revision also retires any quote reviewed before the dispute transition.
    if v_obligation.funding_status = 'cleared' and v_outcome is distinct from v_case.disposition then
      update cosign_private.creator_wallet_accounts wallet set revision = wallet.revision + 1
        where wallet.owner_user_id = v_deal.creator_user_id and wallet.currency_code = v_quote.currency_code;
      if not found then raise exception 'stripe_live_dispute_wallet_unavailable' using errcode = '55000'; end if;
    end if;
    insert into cosign_private.stripe_live_disputes as dispute (
      dispute_id, quote_id, gross_minor, disposition, latest_event_at, latest_event_priority,
      last_open_at
    ) values (
      p_dispute_id, v_quote.quote_id, p_gross_minor, v_outcome,
      greatest(p_occurred_at, v_case.latest_event_at), v_priority, v_last_open_at
    ) on conflict (dispute_id) do update set disposition = excluded.disposition,
      latest_event_at = excluded.latest_event_at, latest_event_priority = excluded.latest_event_priority,
      last_open_at = excluded.last_open_at
      where dispute.quote_id = excluded.quote_id and dispute.gross_minor = excluded.gross_minor;
    if not found then raise exception 'stripe_live_dispute_conflict' using errcode = '23505'; end if;
    insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
    values (null, 'stripe_live_dispute_state_recorded', 'deal_payment_obligation', v_obligation.id,
      pg_catalog.jsonb_build_object('disposition', v_outcome));
  end if;
  insert into cosign_private.stripe_live_dispute_deliveries (
    provider_event_id, dispute_id, event_kind, provider_status, occurred_at, payload_sha256
  ) values (p_event_id, p_dispute_id, p_dispute_event, p_dispute_status, p_occurred_at, p_payload_sha256);
  return query select v_obligation.id, v_obligation.funding_status, false, not v_changes_state;
end;
$$;
revoke all on function public.apply_verified_stripe_live_dispute_state(
  text,text,text,text,timestamptz,bigint,text,text,text,text
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_live_dispute_state(
  text,text,text,text,timestamptz,bigint,text,text,text,text
) to service_role;

-- Reuse the established locked funding and withdrawal paths. Each selector
-- must match the prior deployed definition before installing the new guard.
do $$
declare
  v_source text;
  v_selector text;
begin
  v_source := pg_catalog.pg_get_functiondef('cosign_private.require_stripe_live_payment_funding_evidence()'::regprocedure);
  v_selector := 'and cosign_private.stripe_live_payment_clearance_matches(v_quote.quote_id, new.processor_funds_cleared_at)';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_clearance_guard'; end if;
  execute replace(v_source, v_selector, v_selector || $guard$
      and not exists (select 1 from cosign_private.stripe_live_disputes dispute
        where dispute.quote_id = v_quote.quote_id and dispute.disposition in ('open','awaiting_funds','needs_review'))$guard$);

  v_source := pg_catalog.pg_get_functiondef('public.quote_my_creator_wallet_live_withdrawal(bigint,text)'::regprocedure);
  v_selector := '  v_available := cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, p_currency_code);';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_withdrawal_quote'; end if;
  execute replace(v_source, v_selector, $guard$  if cosign_private.creator_wallet_live_dispute_held(v_owner, p_currency_code) then
    raise exception 'wallet_live_dispute_hold' using errcode = '55000';
  end if;
$guard$ || v_selector);

  v_source := pg_catalog.pg_get_functiondef('cosign_private.reserve_creator_wallet_withdrawal(uuid,uuid,text)'::regprocedure);
  v_selector := '  if not found or v_wallet.revision <> v_quote.wallet_revision then';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_withdrawal_reservation'; end if;
  execute replace(v_source, v_selector, $guard$  if p_mode = 'live' and cosign_private.creator_wallet_live_dispute_held(v_owner, v_quote.currency_code) then
    raise exception 'wallet_live_dispute_hold' using errcode = '55000';
  end if;
$guard$ || v_selector);

  v_source := pg_catalog.pg_get_functiondef('public.claim_creator_wallet_live_payout_work()'::regprocedure);
  v_selector := 'and cosign_private.creator_stripe_live_connect_eligible(request.owner_user_id)';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_payout_claim'; end if;
  v_source := replace(v_source, v_selector, v_selector || $guard$
    and not cosign_private.creator_wallet_live_dispute_held(request.owner_user_id, request.currency_code)$guard$);
  v_selector := '  update cosign_private.creator_wallet_live_payout_execution execution set';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_payout_claim_lease'; end if;
  execute replace(v_source, v_selector, $guard$  perform 1 from cosign_private.creator_wallet_accounts wallet
    where wallet.owner_user_id = v_candidate.owner_user_id and wallet.currency_code = v_candidate.currency_code for update;
  if not found or cosign_private.creator_wallet_live_dispute_held(v_candidate.owner_user_id, v_candidate.currency_code) then
    return null;
  end if;

$guard$ || v_selector);

  v_source := pg_catalog.pg_get_functiondef('public.authorize_creator_wallet_live_payout_step(uuid,uuid,text)'::regprocedure);
  v_selector := '  begin' || chr(10) || '    v_account := cosign_private.assert_creator_live_withdrawal_gates(v_request.owner_user_id);';
  if pg_catalog.strpos(v_source,v_selector) = 0 then raise exception 'unexpected_live_payout_authorization'; end if;
  execute replace(v_source, v_selector, $guard$  if cosign_private.creator_wallet_live_dispute_held(v_request.owner_user_id, v_request.currency_code) then
    return false;
  end if;
$guard$ || v_selector);
end;
$$;

commit;

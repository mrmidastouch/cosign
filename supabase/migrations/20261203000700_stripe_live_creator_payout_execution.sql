-- A Live withdrawal consumes its existing hold only on a signed connected
-- payout confirmation. An ambiguous or failed provider action keeps the hold.
begin;

create table cosign_private.creator_wallet_live_payout_policy (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false
);

create table cosign_private.creator_wallet_live_payout_execution (
  withdrawal_id uuid primary key references cosign_private.creator_wallet_withdrawal_requests(withdrawal_id),
  connected_account_id text not null check (connected_account_id ~ '^acct_[A-Za-z0-9]+$'),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  state text not null default 'processing' check (state in ('processing', 'pending', 'paid', 'failed')),
  lease_id uuid not null,
  lease_expires_at timestamptz not null,
  next_check_at timestamptz not null,
  transfer_started_at timestamptz,
  payout_started_at timestamptz,
  stripe_transfer_id text unique check (stripe_transfer_id ~ '^tr_[A-Za-z0-9]+$'),
  stripe_payout_id text unique check (stripe_payout_id ~ '^po_[A-Za-z0-9]+$'),
  needs_reconciliation boolean not null default false,
  check (stripe_transfer_id is null or transfer_started_at is not null),
  check (payout_started_at is null or stripe_transfer_id is not null),
  check (stripe_payout_id is null or payout_started_at is not null),
  check ((stripe_payout_id is null) = (state = 'processing'))
);

-- A second withdrawal on the same connected balance waits while a transfer
-- or payout is outstanding, including a failed payout requiring review.
create unique index creator_wallet_live_payout_active_account
  on cosign_private.creator_wallet_live_payout_execution (connected_account_id, currency_code)
  where state in ('processing', 'pending', 'failed');
create index creator_wallet_live_payout_account_review
  on cosign_private.creator_wallet_live_payout_execution (connected_account_id, currency_code)
  where needs_reconciliation;
create index creator_wallet_live_payout_work_queue
  on cosign_private.creator_wallet_withdrawal_requests (requested_at, withdrawal_id)
  where provider_mode = 'live' and status = 'requested' and payout_state in ('not_started', 'processing');

create table cosign_private.creator_wallet_live_payout_events (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  withdrawal_id uuid not null references cosign_private.creator_wallet_live_payout_execution(withdrawal_id),
  connected_account_id text not null,
  stripe_payout_id text not null,
  event_status text not null check (event_status in ('paid', 'failed', 'canceled')),
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  occurred_at timestamptz not null
);

alter table cosign_private.creator_wallet_live_payout_policy enable row level security;
alter table cosign_private.creator_wallet_live_payout_execution enable row level security;
alter table cosign_private.creator_wallet_live_payout_events enable row level security;
revoke all on cosign_private.creator_wallet_live_payout_policy,
  cosign_private.creator_wallet_live_payout_execution, cosign_private.creator_wallet_live_payout_events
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
    )) else '{}'::jsonb end;
$$;

create or replace function cosign_private.guard_creator_wallet_withdrawal_execution_mode()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.provider_mode <> old.provider_mode then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;
  if old.provider_mode = 'live'
      and (new.payout_state is distinct from old.payout_state or new.payout_attempt is distinct from old.payout_attempt
        or new.stripe_transfer_id is distinct from old.stripe_transfer_id
        or new.stripe_payout_id is distinct from old.stripe_payout_id
        or new.provider_error_code is distinct from old.provider_error_code or new.paid_at is distinct from old.paid_at)
      and not (old.status = 'requested' and old.payout_state = 'not_started'
        and new.status = 'cancelled' and new.payout_state = 'cancelled')
      and not (new.payout_attempt = 1 and exists (
        select 1 from cosign_private.creator_wallet_live_payout_execution execution
        where execution.withdrawal_id = old.withdrawal_id
          and execution.state = new.payout_state and execution.currency_code = new.currency_code
          and execution.stripe_transfer_id is not distinct from new.stripe_transfer_id
          and execution.stripe_payout_id is not distinct from new.stripe_payout_id
          and new.provider_error_code is not distinct from
            case when execution.state = 'failed' then 'provider_rejected' end
      )) then
    raise exception 'stripe_live_withdrawal_worker_required' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Preserve the already deployed Test routines and pin their original request
-- selectors to Test. Fail the migration if any expected selector has changed.
do $$
declare
  v_function record;
  v_body text;
begin
  for v_function in
    select * from (values
      ('public.begin_creator_wallet_withdrawal_payout(uuid,uuid,boolean)',
        'and request.owner_user_id = p_owner_user_id' || chr(10) || '  for update;'),
      ('public.record_creator_wallet_withdrawal_transfer(uuid,uuid,text,text)',
        'where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id'
          || chr(10) || '  for update;'),
      ('public.record_creator_wallet_withdrawal_payout_created(uuid,uuid,text,integer,text,bigint,text)',
        'where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id'
          || chr(10) || '  for update;'),
      ('public.record_creator_wallet_withdrawal_payout_failure(uuid,uuid,integer,text)',
        'where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id'
          || chr(10) || '  for update;'),
      ('public.list_creator_wallet_processing_payouts(text)',
        'where account.stripe_account_id = p_connected_account_id' || chr(10) || '    and request.status'),
      ('public.apply_creator_wallet_withdrawal_payout_event(text,text,uuid,text,integer,text,text,bigint,text,timestamptz)',
        'where request.withdrawal_id = p_withdrawal_id' || chr(10) || '  for update;')
    ) as functions(signature, selector)
  loop
    v_body := pg_catalog.pg_get_functiondef(v_function.signature::regprocedure);
    if char_length(v_body) - char_length(replace(v_body, v_function.selector, '')) <> char_length(v_function.selector) then
      raise exception 'unexpected_test_withdrawal_selector: %', v_function.signature using errcode = '55000';
    end if;
    execute replace(v_body, v_function.selector,
      replace(v_function.selector, chr(10), ' and request.provider_mode = ''test''' || chr(10)));
  end loop;
end;
$$;

create function cosign_private.creator_wallet_live_payout_enabled()
returns boolean language sql set search_path = '' as $$
  select exists (
    select 1 from cosign_private.creator_wallet_live_payout_policy policy
    where policy.singleton and policy.enabled for share
  );
$$;
revoke all on function cosign_private.creator_wallet_live_payout_enabled() from public, anon, authenticated, service_role;

create function public.claim_creator_wallet_live_payout_work()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_candidate record;
  v_execution cosign_private.creator_wallet_live_payout_execution%rowtype;
  v_lease uuid := pg_catalog.gen_random_uuid();
  v_now timestamptz;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if not cosign_private.creator_wallet_live_payout_enabled() then return null; end if;
  v_now := pg_catalog.clock_timestamp();

  select request.withdrawal_id, request.owner_user_id, request.payout_amount_minor, request.currency_code,
    account.stripe_account_id, account.creation_idempotency_key
  into v_candidate
  from cosign_private.creator_wallet_withdrawal_requests request
  join cosign_private.creator_wallet_withdrawal_quotes quote on quote.quote_id = request.quote_id
  join cosign_private.creator_stripe_live_connect_accounts account
    on account.id = quote.live_connect_account_id and account.creator_user_id = request.owner_user_id
  left join cosign_private.creator_wallet_live_payout_execution execution on execution.withdrawal_id = request.withdrawal_id
  where request.provider_mode = 'live' and request.status = 'requested' and account.stripe_account_id is not null
    and cosign_private.creator_stripe_live_connect_eligible(request.owner_user_id)
    and ((request.payout_state = 'not_started' and execution.withdrawal_id is null)
      or (request.payout_state = 'processing' and execution.state = 'processing'
        and not execution.needs_reconciliation and execution.lease_expires_at <= v_now
        and execution.next_check_at <= v_now))
    and not exists (
      select 1 from cosign_private.creator_wallet_live_payout_execution other
      where other.connected_account_id = account.stripe_account_id and other.currency_code = request.currency_code
        and other.withdrawal_id <> request.withdrawal_id
        and (other.state in ('processing', 'pending', 'failed') or other.needs_reconciliation)
    )
  order by request.requested_at, request.withdrawal_id
  limit 1 for update of request skip locked;

  if not found then return null; end if;

  update cosign_private.creator_wallet_live_payout_execution execution set
    lease_id = v_lease, lease_expires_at = v_now + interval '3 minutes', next_check_at = v_now + interval '3 minutes'
  where execution.withdrawal_id = v_candidate.withdrawal_id
    and execution.state = 'processing' and not execution.needs_reconciliation
    and execution.lease_expires_at <= v_now and execution.next_check_at <= v_now
  returning * into v_execution;

  if not found then
    insert into cosign_private.creator_wallet_live_payout_execution (
      withdrawal_id, connected_account_id, currency_code, lease_id, lease_expires_at, next_check_at
    ) values (
      v_candidate.withdrawal_id, v_candidate.stripe_account_id, v_candidate.currency_code, v_lease,
      v_now + interval '3 minutes', v_now + interval '3 minutes'
    ) on conflict do nothing returning * into v_execution;
    if not found then return null; end if;
    update cosign_private.creator_wallet_withdrawal_requests request
      set payout_state = 'processing', payout_attempt = 1
      where request.withdrawal_id = v_candidate.withdrawal_id;
  end if;

  return pg_catalog.jsonb_build_object(
    'withdrawal_id', v_candidate.withdrawal_id,
    'owner_user_id', v_candidate.owner_user_id,
    'connected_account_id', v_execution.connected_account_id,
    'connect_idempotency_key', v_candidate.creation_idempotency_key,
    'payout_amount_minor', v_candidate.payout_amount_minor,
    'currency_code', v_candidate.currency_code,
    'lease_id', v_lease,
    'stripe_transfer_id', v_execution.stripe_transfer_id,
    'transfer_authorized_at', v_execution.transfer_started_at,
    'payout_authorized_at', v_execution.payout_started_at
  );
end;
$$;

create function public.authorize_creator_wallet_live_payout_step(
  p_withdrawal_id uuid, p_lease_id uuid, p_step text
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_execution cosign_private.creator_wallet_live_payout_execution%rowtype;
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
  v_account_id uuid;
  v_started_at timestamptz;
  v_now timestamptz;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_withdrawal_id is null or p_lease_id is null or p_step is null or p_step not in ('setup', 'transfer', 'payout') then
    raise exception 'invalid_live_payout_step' using errcode = '22023';
  end if;
  if not cosign_private.creator_wallet_live_payout_enabled() then return false; end if;

  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = p_withdrawal_id and request.provider_mode = 'live'
      and request.status = 'requested' and request.payout_state = 'processing' for update;

  if not found then return false; end if;
  select * into v_execution from cosign_private.creator_wallet_live_payout_execution execution
    where execution.withdrawal_id = p_withdrawal_id and execution.lease_id = p_lease_id
      and execution.state = 'processing' and not execution.needs_reconciliation for update;

  if not found or v_execution.lease_expires_at <= pg_catalog.clock_timestamp() + interval '30 seconds'
    then return false; end if;
  if (p_step = 'transfer' and v_execution.stripe_transfer_id is not null)
      or (p_step = 'payout' and v_execution.stripe_transfer_id is null) then return false; end if;

  select quote.live_connect_account_id into v_account_id
    from cosign_private.creator_wallet_withdrawal_quotes quote where quote.quote_id = v_request.quote_id;
  -- Serialize new authorization against an incident on another withdrawal
  -- that uses the same connected account.
  perform 1 from cosign_private.creator_stripe_live_connect_accounts account
    where account.id = v_account_id and account.stripe_account_id = v_execution.connected_account_id for no key update;
  if not found or exists (
    select 1 from cosign_private.creator_wallet_live_payout_execution other
    where other.connected_account_id = v_execution.connected_account_id
      and other.currency_code = v_execution.currency_code and other.needs_reconciliation
  ) then return false; end if;
  if p_step <> 'setup' then
    perform 1 from cosign_private.creator_wallet_accounts wallet
      where wallet.wallet_id = v_request.wallet_id and wallet.owner_user_id = v_request.owner_user_id for update;
    if not found or cosign_private.creator_wallet_unreserved_withdrawal_balance(
      v_request.owner_user_id, v_request.currency_code
    ) < 0 then return false; end if;
  end if;
  begin
    v_account := cosign_private.assert_creator_live_withdrawal_gates(v_request.owner_user_id);
  exception when sqlstate '55000' or insufficient_privilege then
    return false;
  end;
  if v_account.id is distinct from v_account_id then return false; end if;
  v_now := pg_catalog.clock_timestamp();
  if v_execution.lease_expires_at <= v_now + interval '30 seconds' then return false; end if;

  v_started_at := case p_step
    when 'transfer' then v_execution.transfer_started_at
    when 'payout' then v_execution.payout_started_at
  end;
  -- Stripe can prune API v1 idempotency keys after 24 hours. Keep a margin
  -- and freeze money-moving retries strictly before that provider boundary.
  if v_started_at is not null and v_started_at <= v_now - interval '20 hours' then
    update cosign_private.creator_wallet_live_payout_execution
      set needs_reconciliation = true where withdrawal_id = p_withdrawal_id;
    return false;
  end if;

  if p_step = 'transfer' then
    update cosign_private.creator_wallet_live_payout_execution
      set transfer_started_at = coalesce(transfer_started_at, v_now) where withdrawal_id = p_withdrawal_id;
  elsif p_step = 'payout' then
    update cosign_private.creator_wallet_live_payout_execution
      set payout_started_at = coalesce(payout_started_at, v_now) where withdrawal_id = p_withdrawal_id;
  end if;
  return true;
end;
$$;

create function cosign_private.record_creator_wallet_live_payout_operation(
  p_withdrawal_id uuid, p_lease_id uuid, p_connected_account_id text,
  p_provider_id text, p_amount_minor bigint, p_currency_code text, p_is_payout boolean
)
returns boolean language plpgsql set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_execution cosign_private.creator_wallet_live_payout_execution%rowtype;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_withdrawal_id is null or p_lease_id is null or p_connected_account_id is null
      or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$' or p_amount_minor is null or p_amount_minor <= 0
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$' or p_provider_id is null
      or p_provider_id !~ (case when p_is_payout then '^po_[A-Za-z0-9]+$' else '^tr_[A-Za-z0-9]+$' end) then
    raise exception 'invalid_live_payout_operation' using errcode = '22023';
  end if;
  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = p_withdrawal_id and request.provider_mode = 'live' for update;
  if not found or v_request.payout_amount_minor <> p_amount_minor
      or v_request.currency_code <> p_currency_code then return false; end if;

  select * into v_execution from cosign_private.creator_wallet_live_payout_execution execution
    where execution.withdrawal_id = p_withdrawal_id and execution.lease_id = p_lease_id
      and execution.connected_account_id = p_connected_account_id for update;
  if not found then return false; end if;
  if p_is_payout and v_execution.stripe_payout_id is not null then
    return v_execution.stripe_payout_id = p_provider_id;
  elsif not p_is_payout and v_execution.stripe_transfer_id is not null then
    return v_execution.stripe_transfer_id = p_provider_id;
  end if;
  if v_request.payout_state <> 'processing' or v_execution.state <> 'processing' then return false; end if;

  -- A previously authorized result may arrive after the worker is disabled.
  -- Recording that exact result must still allow its signed event to settle.
  if p_is_payout then
    if v_execution.payout_started_at is null or v_execution.stripe_transfer_id is null then return false; end if;
    update cosign_private.creator_wallet_live_payout_execution
      set stripe_payout_id = p_provider_id, state = 'pending', needs_reconciliation = false
      where withdrawal_id = p_withdrawal_id;
    update cosign_private.creator_wallet_withdrawal_requests
      set stripe_payout_id = p_provider_id, payout_state = 'pending' where withdrawal_id = p_withdrawal_id;
  else
    if v_execution.transfer_started_at is null then return false; end if;
    update cosign_private.creator_wallet_live_payout_execution
      set stripe_transfer_id = p_provider_id, needs_reconciliation = false where withdrawal_id = p_withdrawal_id;
    update cosign_private.creator_wallet_withdrawal_requests
      set stripe_transfer_id = p_provider_id where withdrawal_id = p_withdrawal_id;
  end if;
  return true;
end;
$$;
revoke all on function cosign_private.record_creator_wallet_live_payout_operation(uuid, uuid, text, text, bigint, text, boolean)
  from public, anon, authenticated, service_role;

create function public.record_creator_wallet_live_transfer(
  p_withdrawal_id uuid, p_lease_id uuid, p_connected_account_id text,
  p_transfer_id text, p_amount_minor bigint, p_currency_code text
)
returns boolean language sql security definer set search_path = '' as $$
  select cosign_private.record_creator_wallet_live_payout_operation(
    p_withdrawal_id, p_lease_id, p_connected_account_id, p_transfer_id, p_amount_minor, p_currency_code, false
  );
$$;

create function public.record_creator_wallet_live_payout(
  p_withdrawal_id uuid, p_lease_id uuid, p_connected_account_id text,
  p_payout_id text, p_amount_minor bigint, p_currency_code text
)
returns boolean language sql security definer set search_path = '' as $$
  select cosign_private.record_creator_wallet_live_payout_operation(
    p_withdrawal_id, p_lease_id, p_connected_account_id, p_payout_id, p_amount_minor, p_currency_code, true
  );
$$;

create function public.apply_verified_creator_wallet_live_payout_event(
  p_provider_event_id text, p_payload_sha256 text, p_withdrawal_id uuid, p_connected_account_id text,
  p_payout_id text, p_event_status text, p_amount_minor bigint, p_currency_code text, p_occurred_at timestamptz
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_prior cosign_private.creator_wallet_live_payout_events%rowtype;
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_execution cosign_private.creator_wallet_live_payout_execution%rowtype;
  v_terminal_state text;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$'
      or p_withdrawal_id is null or p_connected_account_id is null or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_payout_id is null or p_payout_id !~ '^po_[A-Za-z0-9]+$'
      or p_event_status is null or p_event_status not in ('paid', 'failed', 'canceled')
      or p_amount_minor is null or p_amount_minor <= 0 or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_occurred_at is null or not pg_catalog.isfinite(p_occurred_at)
      or p_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes' then
    raise exception 'invalid_live_payout_event' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'creator-wallet-live-payout-event:' || p_provider_event_id, 0
  ));
  select * into v_prior from cosign_private.creator_wallet_live_payout_events event
    where event.provider_event_id = p_provider_event_id;
  if found then
    if (v_prior.payload_sha256, v_prior.withdrawal_id, v_prior.connected_account_id, v_prior.stripe_payout_id,
        v_prior.event_status, v_prior.amount_minor, v_prior.currency_code, v_prior.occurred_at)
        is distinct from (p_payload_sha256, p_withdrawal_id, p_connected_account_id, p_payout_id,
          p_event_status, p_amount_minor, p_currency_code, p_occurred_at) then
      raise exception 'creator_wallet_live_payout_event_conflict' using errcode = '23505';
    end if;
    return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', true);
  end if;

  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
    where request.withdrawal_id = p_withdrawal_id and request.provider_mode = 'live' for update;
  if not found or v_request.payout_amount_minor <> p_amount_minor or v_request.currency_code <> p_currency_code then
    raise exception 'creator_wallet_live_payout_event_mismatch' using errcode = '23505';
  end if;

  select * into v_execution from cosign_private.creator_wallet_live_payout_execution execution
    where execution.withdrawal_id = p_withdrawal_id for update;
  if not found or v_execution.connected_account_id <> p_connected_account_id then
    raise exception 'creator_wallet_live_payout_event_mismatch' using errcode = '23505';
  end if;
  if v_execution.stripe_payout_id is null then
    raise exception 'creator_wallet_live_payout_receipt_pending' using errcode = '55000';
  end if;
  if v_execution.stripe_payout_id <> p_payout_id or v_request.stripe_payout_id is distinct from p_payout_id
      or v_execution.stripe_transfer_id is distinct from v_request.stripe_transfer_id
      or v_execution.state <> v_request.payout_state
      or p_occurred_at < pg_catalog.date_trunc('second', v_execution.payout_started_at) then
    raise exception 'creator_wallet_live_payout_event_mismatch' using errcode = '23505';
  end if;

  insert into cosign_private.creator_wallet_live_payout_events (
    provider_event_id, payload_sha256, withdrawal_id, connected_account_id, stripe_payout_id,
    event_status, amount_minor, currency_code, occurred_at
  ) values (
    p_provider_event_id, p_payload_sha256, p_withdrawal_id, p_connected_account_id, p_payout_id,
    p_event_status, p_amount_minor, p_currency_code, p_occurred_at
  );

  v_terminal_state := case when p_event_status = 'paid' then 'paid' else 'failed' end;
  if v_execution.state = v_terminal_state then
    return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', true);
  end if;
  if v_execution.state in ('paid', 'failed') then
    -- Stripe can report failure after paid. Preserve the original accounting
    -- and freeze subsequent withdrawals on that connected balance for review.
    perform 1 from cosign_private.creator_stripe_live_connect_accounts account
      where account.stripe_account_id = p_connected_account_id for no key update;
    update cosign_private.creator_wallet_live_payout_execution
      set needs_reconciliation = true where withdrawal_id = p_withdrawal_id;
    return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', false);
  end if;
  if v_execution.state <> 'pending' or v_request.status <> 'requested' or v_request.owner_user_id is null then
    raise exception 'creator_wallet_live_payout_transition_conflict' using errcode = '55000';
  end if;

  update cosign_private.creator_wallet_live_payout_execution
    set state = v_terminal_state, needs_reconciliation = (v_terminal_state = 'failed')
    where withdrawal_id = p_withdrawal_id;
  if v_terminal_state = 'failed' then
    update cosign_private.creator_wallet_withdrawal_requests set
      payout_state = 'failed', provider_error_code = 'provider_rejected'
      where withdrawal_id = p_withdrawal_id;
  else
    insert into cosign_private.creator_wallet_ledger_entries (
      owner_user_id, currency_code, amount_minor, entry_type, source_key
    ) values (
      v_request.owner_user_id, v_request.currency_code, -v_request.amount_minor, 'creator_withdrawal',
      'creator_withdrawal_paid:' || p_withdrawal_id::text
    );
    update cosign_private.creator_wallet_withdrawal_requests set
      status = 'paid', payout_state = 'paid', paid_at = pg_catalog.clock_timestamp()
      where withdrawal_id = p_withdrawal_id;
  end if;
  return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', false);
end;
$$;

revoke all on function public.claim_creator_wallet_live_payout_work(),
  public.authorize_creator_wallet_live_payout_step(uuid, uuid, text),
  public.record_creator_wallet_live_transfer(uuid, uuid, text, text, bigint, text),
  public.record_creator_wallet_live_payout(uuid, uuid, text, text, bigint, text),
  public.apply_verified_creator_wallet_live_payout_event(text, text, uuid, text, text, text, bigint, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.claim_creator_wallet_live_payout_work(),
  public.authorize_creator_wallet_live_payout_step(uuid, uuid, text),
  public.record_creator_wallet_live_transfer(uuid, uuid, text, text, bigint, text),
  public.record_creator_wallet_live_payout(uuid, uuid, text, text, bigint, text),
  public.apply_verified_creator_wallet_live_payout_event(text, text, uuid, text, text, text, bigint, text, timestamptz)
  to service_role;

commit;

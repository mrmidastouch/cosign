-- Staging/Test-only execution of Creator withdrawal requests.
-- A withdrawal first reserves the internal Cosign balance, transfers only the
-- quoted net amount to the Creator's Stripe Express account, then requests a
-- manual Stripe payout. The request remains reserved until Stripe confirms
-- payout.paid. This migration never enables execution or configures secrets.

begin;

alter table cosign_private.creator_wallet_withdrawal_requests
  drop constraint creator_wallet_withdrawal_requests_status_check;
alter table cosign_private.creator_wallet_withdrawal_requests
  add constraint creator_wallet_withdrawal_requests_status_check
    check (status in ('requested', 'cancelled', 'paid')),
  add column payout_state text not null default 'not_started'
    check (payout_state in (
      'not_started', 'processing', 'pending', 'failed', 'paid', 'cancelled'
    )),
  add column payout_attempt integer not null default 0
    check (payout_attempt between 0 and 100),
  add column stripe_transfer_id text check (
    stripe_transfer_id is null or stripe_transfer_id ~ '^tr_[A-Za-z0-9]+$'
  ),
  add column stripe_payout_id text check (
    stripe_payout_id is null or stripe_payout_id ~ '^po_[A-Za-z0-9]+$'
  ),
  add column provider_error_code text check (provider_error_code is null or provider_error_code in (
    'provider_rejected', 'payout_destination_needs_update', 'provider_unavailable'
  )),
  add column paid_at timestamptz,
  add constraint creator_wallet_withdrawal_status_timestamps check (
    ((status = 'cancelled') = (cancelled_at is not null))
    and ((status = 'paid') = (paid_at is not null))
    and ((payout_state = 'cancelled') = (status = 'cancelled'))
    and ((payout_state = 'paid') = (status = 'paid'))
  ),
  add constraint creator_wallet_withdrawal_provider_state check (
    (payout_state = 'not_started' and payout_attempt = 0
      and stripe_transfer_id is null and stripe_payout_id is null)
    or (payout_state in ('processing', 'pending', 'failed') and payout_attempt > 0)
    or payout_state in ('paid', 'cancelled')
  );

create unique index creator_wallet_withdrawal_transfer_unique_idx
  on cosign_private.creator_wallet_withdrawal_requests(stripe_transfer_id)
  where stripe_transfer_id is not null;
create unique index creator_wallet_withdrawal_payout_unique_idx
  on cosign_private.creator_wallet_withdrawal_requests(stripe_payout_id)
  where stripe_payout_id is not null;

create table cosign_private.creator_wallet_withdrawal_payout_attempts (
  withdrawal_id uuid not null references
    cosign_private.creator_wallet_withdrawal_requests(withdrawal_id) on delete restrict,
  attempt_number integer not null check (attempt_number between 1 and 100),
  connected_account_id text not null check (connected_account_id ~ '^acct_[A-Za-z0-9]+$'),
  stripe_payout_id text unique check (
    stripe_payout_id is null or stripe_payout_id ~ '^po_[A-Za-z0-9]+$'
  ),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  state text not null check (state in ('pending', 'paid', 'failed')),
  provider_error_code text check (provider_error_code is null or provider_error_code in (
    'provider_rejected', 'payout_destination_needs_update', 'provider_unavailable'
  )),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  resolved_at timestamptz,
  primary key (withdrawal_id, attempt_number),
  check ((state = 'pending') = (resolved_at is null)),
  check ((state = 'failed') = (provider_error_code is not null))
);
alter table cosign_private.creator_wallet_withdrawal_payout_attempts enable row level security;
revoke all on cosign_private.creator_wallet_withdrawal_payout_attempts
  from public, anon, authenticated, service_role;

create table cosign_private.creator_wallet_payout_provider_events (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]+$'),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  withdrawal_id uuid not null references
    cosign_private.creator_wallet_withdrawal_requests(withdrawal_id) on delete restrict,
  attempt_number integer not null,
  stripe_payout_id text not null check (stripe_payout_id ~ '^po_[A-Za-z0-9]+$'),
  event_status text not null check (event_status in ('paid', 'failed')),
  created_at timestamptz not null default pg_catalog.clock_timestamp()
);
alter table cosign_private.creator_wallet_payout_provider_events enable row level security;
revoke all on cosign_private.creator_wallet_payout_provider_events
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_creator_wallet_withdrawal_request()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_valid_transition boolean := false;
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;

  -- Preserve payment evidence while allowing the existing account-erasure FK
  -- action to detach the former owner without changing any payout facts.
  if old.owner_user_id is not null and new.owner_user_id is null
      and not exists (select 1 from auth.users account where account.id = old.owner_user_id)
      and (pg_catalog.to_jsonb(new) - 'owner_user_id')
        = (pg_catalog.to_jsonb(old) - 'owner_user_id') then
    return new;
  end if;

  -- The existing owner cancel RPC only changes status/cancelled_at. Assign the
  -- matching internal payout state here so its transition remains atomic.
  if old.status = 'requested' and new.status = 'cancelled'
      and old.payout_state = 'not_started' then
    new.payout_state := 'cancelled';
  end if;

  if new.withdrawal_id is distinct from old.withdrawal_id
      or new.request_id is distinct from old.request_id
      or new.quote_id is distinct from old.quote_id
      or new.wallet_id is distinct from old.wallet_id
      or new.owner_user_id is distinct from old.owner_user_id
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.cosign_fee_minor is distinct from old.cosign_fee_minor
      or new.stripe_fee_minor is distinct from old.stripe_fee_minor
      or new.payout_amount_minor is distinct from old.payout_amount_minor
      or new.fee_schedule_reference is distinct from old.fee_schedule_reference
      or new.requested_at is distinct from old.requested_at then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;

  if old.status = 'requested' and new.status = 'cancelled'
      and old.payout_state = 'not_started'
      and new.payout_state = 'cancelled'
      and new.payout_attempt = old.payout_attempt
      and new.stripe_transfer_id is null and new.stripe_payout_id is null
      and new.cancelled_at is not null and new.paid_at is null then
    v_valid_transition := true;
  elsif old.status = 'requested' and new.status = 'paid'
      and old.payout_state = 'pending'
      and new.payout_state = 'paid'
      and new.payout_attempt = old.payout_attempt
      and new.stripe_transfer_id = old.stripe_transfer_id
      and new.stripe_payout_id = old.stripe_payout_id
      and new.cancelled_at is null and new.paid_at is not null then
    v_valid_transition := true;
  elsif old.status = 'requested' and new.status = 'requested'
      and new.cancelled_at is null and new.paid_at is null then
    if old.payout_state = 'not_started'
        and new.payout_state = 'processing'
        and new.payout_attempt = 1
        and new.stripe_transfer_id is null and new.stripe_payout_id is null then
      v_valid_transition := true;
    elsif old.payout_state = 'processing'
        and new.payout_state in ('processing', 'pending', 'failed')
        and new.payout_attempt = old.payout_attempt
        and (old.stripe_transfer_id is null
          or new.stripe_transfer_id = old.stripe_transfer_id)
        and (old.stripe_payout_id is null
          or new.stripe_payout_id = old.stripe_payout_id) then
      v_valid_transition := true;
    elsif old.payout_state = 'pending'
        and new.payout_state in ('paid', 'failed')
        and new.payout_attempt = old.payout_attempt
        and new.stripe_transfer_id = old.stripe_transfer_id
        and new.stripe_payout_id = old.stripe_payout_id then
      v_valid_transition := true;
    elsif old.payout_state = 'failed'
        and new.payout_state = 'processing'
        and new.payout_attempt = old.payout_attempt + 1
        and new.stripe_transfer_id is not distinct from old.stripe_transfer_id
        and new.stripe_payout_id is null then
      v_valid_transition := true;
    end if;
  end if;

  if not v_valid_transition then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;

create function cosign_private.guard_creator_wallet_payout_attempt()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_payout_attempt_is_immutable' using errcode = '55000';
  end if;
  if new.withdrawal_id is distinct from old.withdrawal_id
      or new.attempt_number is distinct from old.attempt_number
      or new.connected_account_id is distinct from old.connected_account_id
      or new.stripe_payout_id is distinct from old.stripe_payout_id
      or new.amount_minor is distinct from old.amount_minor
      or new.currency_code is distinct from old.currency_code
      or new.created_at is distinct from old.created_at
      or old.state <> 'pending'
      or new.state not in ('paid', 'failed')
      or new.resolved_at is null
      or ((new.state = 'failed') <> (new.provider_error_code is not null)) then
    raise exception 'creator_wallet_payout_attempt_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_payout_attempt()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_payout_attempt_immutable
  before update or delete on cosign_private.creator_wallet_withdrawal_payout_attempts
  for each row execute function cosign_private.guard_creator_wallet_payout_attempt();

create function public.begin_creator_wallet_withdrawal_payout(
  p_owner_user_id uuid,
  p_request_id uuid,
  p_retry_failed boolean default false
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_account cosign_private.creator_stripe_test_connect_accounts%rowtype;
  v_policy cosign_private.creator_wallet_withdrawal_policy%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'withdrawal_worker_required' using errcode = '42501';
  end if;
  if p_owner_user_id is null or p_request_id is null then
    raise exception 'invalid_withdrawal_payout_request' using errcode = '22023';
  end if;

  select * into v_request
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.request_id = p_request_id
    and request.owner_user_id = p_owner_user_id
  for update;
  if v_request.withdrawal_id is null then
    raise exception 'withdrawal_request_unavailable' using errcode = '22023';
  end if;
  if v_request.status in ('cancelled', 'paid') then
    return pg_catalog.jsonb_build_object(
      'withdrawal_id', v_request.withdrawal_id,
      'request_id', v_request.request_id,
      'status', v_request.status,
      'payout_state', v_request.payout_state,
      'amount_minor', v_request.amount_minor,
      'payout_amount_minor', v_request.payout_amount_minor,
      'currency_code', v_request.currency_code
    );
  end if;

  select * into v_policy from cosign_private.creator_wallet_withdrawal_policy policy
  where policy.singleton;
  if not coalesce(v_policy.withdrawals_enabled, false)
      or v_policy.provider_mode <> 'test' then
    raise exception 'wallet_withdrawals_unavailable' using errcode = '55000';
  end if;
  perform cosign_private.assert_creator_withdrawal_gates(p_owner_user_id);

  select * into v_account
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_owner_user_id
    and account.stripe_account_id is not null
    and account.details_submitted and account.payouts_enabled
    and account.transfers_active and account.currently_due_count = 0
    and account.last_checked_at >= pg_catalog.clock_timestamp() - interval '15 minutes';
  if v_account.stripe_account_id is null then
    raise exception 'stripe_payout_account_not_verified' using errcode = '55000';
  end if;

  if v_request.payout_state = 'not_started' then
    update cosign_private.creator_wallet_withdrawal_requests request set
      payout_state = 'processing', payout_attempt = 1,
      provider_error_code = null
    where request.withdrawal_id = v_request.withdrawal_id;
    v_request.payout_state := 'processing';
    v_request.payout_attempt := 1;
  elsif v_request.payout_state = 'failed' and p_retry_failed then
    update cosign_private.creator_wallet_withdrawal_requests request set
      payout_state = 'processing', payout_attempt = request.payout_attempt + 1,
      stripe_payout_id = null, provider_error_code = null
    where request.withdrawal_id = v_request.withdrawal_id;
    v_request.payout_state := 'processing';
    v_request.payout_attempt := v_request.payout_attempt + 1;
    v_request.stripe_payout_id := null;
  elsif v_request.payout_state = 'failed' then
    return pg_catalog.jsonb_build_object(
      'withdrawal_id', v_request.withdrawal_id,
      'owner_user_id', p_owner_user_id,
      'request_id', v_request.request_id,
      'status', v_request.status,
      'payout_state', v_request.payout_state,
      'provider_error_code', v_request.provider_error_code,
      'payout_attempt', v_request.payout_attempt,
      'stripe_account_id', v_account.stripe_account_id,
      'stripe_transfer_id', v_request.stripe_transfer_id,
      'stripe_payout_id', v_request.stripe_payout_id,
      'amount_minor', v_request.amount_minor,
      'payout_amount_minor', v_request.payout_amount_minor,
      'currency_code', v_request.currency_code
    );
  end if;

  return pg_catalog.jsonb_build_object(
    'withdrawal_id', v_request.withdrawal_id,
    'request_id', v_request.request_id,
    'owner_user_id', p_owner_user_id,
    'status', v_request.status,
    'payout_state', v_request.payout_state,
    'payout_attempt', v_request.payout_attempt,
    'stripe_account_id', v_account.stripe_account_id,
    'stripe_transfer_id', v_request.stripe_transfer_id,
    'stripe_payout_id', v_request.stripe_payout_id,
    'amount_minor', v_request.amount_minor,
    'payout_amount_minor', v_request.payout_amount_minor,
    'currency_code', v_request.currency_code
  );
end;
$$;
revoke all on function public.begin_creator_wallet_withdrawal_payout(uuid, uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.begin_creator_wallet_withdrawal_payout(uuid, uuid, boolean)
  to service_role;

create function public.record_creator_wallet_withdrawal_transfer(
  p_owner_user_id uuid,
  p_request_id uuid,
  p_connected_account_id text,
  p_transfer_id text
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_account_id text;
begin
  if coalesce(auth.role(), '') <> 'service_role'
      or p_owner_user_id is null or p_request_id is null
      or p_connected_account_id is null or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_transfer_id is null or p_transfer_id !~ '^tr_[A-Za-z0-9]+$' then
    raise exception 'invalid_withdrawal_transfer' using errcode = '42501';
  end if;
  select account.stripe_account_id into v_account_id
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_owner_user_id;
  if v_account_id is distinct from p_connected_account_id then
    raise exception 'stripe_payout_account_mismatch' using errcode = '23505';
  end if;
  select * into v_request
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id
  for update;
  if v_request.withdrawal_id is null or v_request.status <> 'requested'
      or v_request.payout_state <> 'processing' then
    raise exception 'withdrawal_request_unavailable' using errcode = '55000';
  end if;
  if v_request.stripe_transfer_id is not null
      and v_request.stripe_transfer_id <> p_transfer_id then
    raise exception 'withdrawal_transfer_conflict' using errcode = '23505';
  end if;
  update cosign_private.creator_wallet_withdrawal_requests request
    set stripe_transfer_id = p_transfer_id
  where request.withdrawal_id = v_request.withdrawal_id
    and request.stripe_transfer_id is null;
  return true;
end;
$$;
revoke all on function public.record_creator_wallet_withdrawal_transfer(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.record_creator_wallet_withdrawal_transfer(uuid, uuid, text, text)
  to service_role;

create function public.record_creator_wallet_withdrawal_payout_created(
  p_owner_user_id uuid,
  p_request_id uuid,
  p_connected_account_id text,
  p_attempt_number integer,
  p_payout_id text,
  p_amount_minor bigint,
  p_currency_code text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_existing cosign_private.creator_wallet_withdrawal_payout_attempts%rowtype;
  v_account_id text;
begin
  if coalesce(auth.role(), '') <> 'service_role'
      or p_owner_user_id is null or p_request_id is null
      or p_connected_account_id is null or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_attempt_number is null or p_attempt_number < 1
      or p_payout_id is null or p_payout_id !~ '^po_[A-Za-z0-9]+$'
      or p_amount_minor is null or p_currency_code is null then
    raise exception 'invalid_withdrawal_payout' using errcode = '42501';
  end if;
  select account.stripe_account_id into v_account_id
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_owner_user_id;
  if v_account_id is distinct from p_connected_account_id then
    raise exception 'stripe_payout_account_mismatch' using errcode = '23505';
  end if;
  select * into v_request
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id
  for update;
  if v_request.withdrawal_id is null or v_request.status <> 'requested'
      or v_request.payout_state not in ('processing', 'pending')
      or v_request.payout_attempt <> p_attempt_number
      or v_request.stripe_transfer_id is null
      or v_request.payout_amount_minor <> p_amount_minor
      or v_request.currency_code <> p_currency_code then
    raise exception 'withdrawal_payout_mismatch' using errcode = '23505';
  end if;
  select * into v_existing
  from cosign_private.creator_wallet_withdrawal_payout_attempts attempt
  where attempt.withdrawal_id = v_request.withdrawal_id
    and attempt.attempt_number = p_attempt_number;
  if v_existing.withdrawal_id is not null then
    if v_existing.stripe_payout_id <> p_payout_id
        or v_existing.connected_account_id <> p_connected_account_id
        or v_existing.amount_minor <> p_amount_minor
        or v_existing.currency_code <> p_currency_code then
      raise exception 'withdrawal_payout_conflict' using errcode = '23505';
    end if;
  else
    insert into cosign_private.creator_wallet_withdrawal_payout_attempts (
      withdrawal_id, attempt_number, connected_account_id, stripe_payout_id,
      amount_minor, currency_code, state
    ) values (
      v_request.withdrawal_id, p_attempt_number, p_connected_account_id, p_payout_id,
      p_amount_minor, p_currency_code, 'pending'
    );
  end if;
  update cosign_private.creator_wallet_withdrawal_requests request set
    payout_state = 'pending', stripe_payout_id = p_payout_id,
    provider_error_code = null
  where request.withdrawal_id = v_request.withdrawal_id
    and request.payout_state = 'processing';
  return pg_catalog.jsonb_build_object(
    'withdrawal_id', v_request.withdrawal_id,
    'request_id', v_request.request_id,
    'status', 'requested',
    'payout_state', 'pending',
    'stripe_payout_id', p_payout_id
  );
end;
$$;
revoke all on function public.record_creator_wallet_withdrawal_payout_created(
  uuid, uuid, text, integer, text, bigint, text
) from public, anon, authenticated;
grant execute on function public.record_creator_wallet_withdrawal_payout_created(
  uuid, uuid, text, integer, text, bigint, text
) to service_role;

create function public.record_creator_wallet_withdrawal_payout_failure(
  p_owner_user_id uuid,
  p_request_id uuid,
  p_attempt_number integer,
  p_error_code text
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_account cosign_private.creator_stripe_test_connect_accounts%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role'
      or p_owner_user_id is null or p_request_id is null
      or p_attempt_number is null
      or p_error_code not in (
        'provider_rejected', 'payout_destination_needs_update', 'provider_unavailable'
      ) then
    raise exception 'invalid_withdrawal_payout_failure' using errcode = '42501';
  end if;
  select * into v_request
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.request_id = p_request_id and request.owner_user_id = p_owner_user_id
  for update;
  select * into v_account
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_owner_user_id;
  if v_request.withdrawal_id is null or v_request.status <> 'requested'
      or v_request.payout_state <> 'processing'
      or v_request.payout_attempt <> p_attempt_number
      or v_account.stripe_account_id is null then
    raise exception 'withdrawal_request_unavailable' using errcode = '55000';
  end if;

  insert into cosign_private.creator_wallet_withdrawal_payout_attempts (
    withdrawal_id, attempt_number, connected_account_id, amount_minor,
    currency_code, state, provider_error_code, resolved_at
  ) values (
    v_request.withdrawal_id, p_attempt_number, v_account.stripe_account_id,
    v_request.payout_amount_minor, v_request.currency_code, 'failed', p_error_code,
    pg_catalog.clock_timestamp()
  ) on conflict (withdrawal_id, attempt_number) do update set
    state = excluded.state,
    provider_error_code = excluded.provider_error_code,
    resolved_at = excluded.resolved_at
  where cosign_private.creator_wallet_withdrawal_payout_attempts.stripe_payout_id is null
    and cosign_private.creator_wallet_withdrawal_payout_attempts.state = 'pending';

  update cosign_private.creator_wallet_withdrawal_requests request set
    payout_state = 'failed', provider_error_code = p_error_code
  where request.withdrawal_id = v_request.withdrawal_id;
  return true;
end;
$$;
revoke all on function public.record_creator_wallet_withdrawal_payout_failure(uuid, uuid, integer, text)
  from public, anon, authenticated;
grant execute on function public.record_creator_wallet_withdrawal_payout_failure(uuid, uuid, integer, text)
  to service_role;

create function public.list_creator_wallet_processing_payouts(p_connected_account_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_withdrawals jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role'
      or p_connected_account_id is null
      or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$' then
    raise exception 'withdrawal_worker_required' using errcode = '42501';
  end if;

  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'owner_user_id', request.owner_user_id,
      'request_id', request.request_id,
      'withdrawal_id', request.withdrawal_id,
      'stripe_account_id', account.stripe_account_id,
      'payout_attempt', request.payout_attempt,
      'amount_minor', request.amount_minor,
      'payout_amount_minor', request.payout_amount_minor,
      'currency_code', request.currency_code
    ) order by request.requested_at, request.withdrawal_id
  ), '[]'::jsonb) into v_withdrawals
  from cosign_private.creator_wallet_withdrawal_requests request
  join cosign_private.creator_stripe_test_connect_accounts account
    on account.creator_user_id = request.owner_user_id
  where account.stripe_account_id = p_connected_account_id
    and request.status = 'requested'
    and request.payout_state = 'processing'
    and request.stripe_transfer_id is not null
    and request.stripe_payout_id is null;
  return v_withdrawals;
end;
$$;
revoke all on function public.list_creator_wallet_processing_payouts(text)
  from public, anon, authenticated, service_role;
grant execute on function public.list_creator_wallet_processing_payouts(text)
  to service_role;

create function public.apply_creator_wallet_withdrawal_payout_event(
  p_provider_event_id text,
  p_payload_sha256 text,
  p_withdrawal_id uuid,
  p_connected_account_id text,
  p_attempt_number integer,
  p_payout_id text,
  p_event_status text,
  p_amount_minor bigint,
  p_currency_code text,
  p_created_at timestamptz
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_prior cosign_private.creator_wallet_payout_provider_events%rowtype;
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_attempt cosign_private.creator_wallet_withdrawal_payout_attempts%rowtype;
  v_owner_user_id uuid;
  v_account_id text;
  v_source_key text;
  v_entry cosign_private.creator_wallet_ledger_entries%rowtype;
  v_inserted integer := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role'
      or p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]+$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$'
      or p_withdrawal_id is null
      or p_connected_account_id is null or p_connected_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_attempt_number is null or p_attempt_number < 1
      or p_payout_id is null or p_payout_id !~ '^po_[A-Za-z0-9]+$'
      or p_event_status not in ('paid', 'failed')
      or p_amount_minor is null or p_amount_minor <= 0
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_created_at is null
      or p_created_at > pg_catalog.clock_timestamp() + interval '5 minutes' then
    raise exception 'invalid_creator_wallet_payout_event' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'creator-wallet-payout-event:' || p_provider_event_id, 0
  ));
  select * into v_prior
  from cosign_private.creator_wallet_payout_provider_events event
  where event.provider_event_id = p_provider_event_id;
  if v_prior.provider_event_id is not null then
    if v_prior.payload_sha256 <> p_payload_sha256 then
      raise exception 'creator_wallet_payout_event_conflict' using errcode = '23505';
    end if;
    return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', true);
  end if;

  select * into v_request
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.withdrawal_id = p_withdrawal_id
  for update;
  v_owner_user_id := v_request.owner_user_id;
  select account.stripe_account_id into v_account_id
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = v_owner_user_id;
  select * into v_attempt
  from cosign_private.creator_wallet_withdrawal_payout_attempts attempt
  where attempt.withdrawal_id = v_request.withdrawal_id
    and attempt.attempt_number = p_attempt_number
  for update;
  if v_request.withdrawal_id is null
      or v_account_id is distinct from p_connected_account_id
      or v_attempt.withdrawal_id is null
      or v_attempt.connected_account_id <> p_connected_account_id
      or v_attempt.stripe_payout_id <> p_payout_id
      or v_attempt.amount_minor <> p_amount_minor
      or v_attempt.currency_code <> p_currency_code
      or v_request.payout_amount_minor <> p_amount_minor
      or v_request.currency_code <> p_currency_code
      or v_request.payout_attempt <> p_attempt_number then
    raise exception 'creator_wallet_payout_event_mismatch' using errcode = '23505';
  end if;

  insert into cosign_private.creator_wallet_payout_provider_events (
    provider_event_id, payload_sha256, withdrawal_id, attempt_number,
    stripe_payout_id, event_status, created_at
  ) values (
    p_provider_event_id, p_payload_sha256, v_request.withdrawal_id,
    p_attempt_number, p_payout_id, p_event_status, p_created_at
  );

  if v_attempt.state <> 'pending' then
    if v_attempt.state = p_event_status then
      return pg_catalog.jsonb_build_object('accepted', true, 'duplicate', true);
    end if;
    raise exception 'creator_wallet_payout_state_conflict' using errcode = '23505';
  end if;

  if p_event_status = 'failed' then
    update cosign_private.creator_wallet_withdrawal_payout_attempts attempt set
      state = 'failed', provider_error_code = 'provider_rejected',
      resolved_at = pg_catalog.clock_timestamp()
    where attempt.withdrawal_id = v_request.withdrawal_id
      and attempt.attempt_number = p_attempt_number;
    update cosign_private.creator_wallet_withdrawal_requests request set
      payout_state = 'failed', provider_error_code = 'provider_rejected'
    where request.withdrawal_id = v_request.withdrawal_id
      and request.status = 'requested' and request.payout_state = 'pending';
    return pg_catalog.jsonb_build_object('accepted', true, 'status', 'requested', 'payout_state', 'failed');
  end if;

  v_source_key := 'creator_withdrawal_paid:' || v_request.withdrawal_id::text;
  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key
  ) values (
    v_owner_user_id, v_request.currency_code, -v_request.amount_minor,
    'creator_withdrawal', v_source_key
  ) on conflict (source_key) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    select * into v_entry from cosign_private.creator_wallet_ledger_entries entry
      where entry.source_key = v_source_key;
    if v_entry.id is null or v_entry.owner_user_id <> v_owner_user_id
        or v_entry.currency_code <> v_request.currency_code
        or v_entry.amount_minor <> -v_request.amount_minor
        or v_entry.entry_type <> 'creator_withdrawal' then
      raise exception 'creator_withdrawal_ledger_conflict' using errcode = '23505';
    end if;
  end if;
  update cosign_private.creator_wallet_withdrawal_payout_attempts attempt set
    state = 'paid', resolved_at = pg_catalog.clock_timestamp()
  where attempt.withdrawal_id = v_request.withdrawal_id
    and attempt.attempt_number = p_attempt_number;
  update cosign_private.creator_wallet_withdrawal_requests request set
    status = 'paid', payout_state = 'paid', paid_at = pg_catalog.clock_timestamp(),
    provider_error_code = null
  where request.withdrawal_id = v_request.withdrawal_id
    and request.status = 'requested' and request.payout_state = 'pending';
  if not found then
    raise exception 'creator_wallet_payout_transition_conflict' using errcode = '40001';
  end if;
  return pg_catalog.jsonb_build_object('accepted', true, 'status', 'paid', 'payout_state', 'paid');
end;
$$;
revoke all on function public.apply_creator_wallet_withdrawal_payout_event(
  text, text, uuid, text, integer, text, text, bigint, text, timestamptz
) from public, anon, authenticated;
grant execute on function public.apply_creator_wallet_withdrawal_payout_event(
  text, text, uuid, text, integer, text, text, bigint, text, timestamptz
) to service_role;

create or replace function public.get_my_creator_wallet_withdrawals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_owner_user_id uuid := auth.uid();
  v_withdrawals jsonb;
begin
  if v_owner_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_owner_user_id and profile.kind = 'creator'
  ) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'withdrawal_id', recent.withdrawal_id,
      'request_id', recent.request_id,
      'quote_id', recent.quote_id,
      'currency_code', recent.currency_code,
      'amount_minor', recent.amount_minor,
      'cosign_fee_minor', recent.cosign_fee_minor,
      'stripe_fee_minor', recent.stripe_fee_minor,
      'payout_amount_minor', recent.payout_amount_minor,
      'status', recent.status,
      'payout_state', recent.payout_state,
      'provider_error_code', recent.provider_error_code,
      'requested_at', recent.requested_at,
      'cancelled_at', recent.cancelled_at,
      'paid_at', recent.paid_at
    ) order by recent.requested_at desc
  ), '[]'::jsonb) into v_withdrawals
  from (
    select request.withdrawal_id, request.request_id, request.quote_id,
      request.currency_code, request.amount_minor, request.cosign_fee_minor,
      request.stripe_fee_minor, request.payout_amount_minor, request.status,
      request.payout_state, request.provider_error_code, request.requested_at,
      request.cancelled_at, request.paid_at
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner_user_id
    order by request.requested_at desc, request.withdrawal_id desc
    limit 20
  ) recent;
  return v_withdrawals;
end;
$$;

comment on table cosign_private.creator_wallet_withdrawal_payout_attempts is
  'Append-only provider payout attempts for Creator withdrawals. Stripe Express account IDs and payout IDs only; no external account details.';
comment on function public.begin_creator_wallet_withdrawal_payout(uuid, uuid, boolean) is
  'Service-only Staging/Test payout claim. Keeps the gross amount reserved and returns an owner-bound Express account reference; default-off policy remains authoritative.';
comment on function public.apply_creator_wallet_withdrawal_payout_event(
  text, text, uuid, text, integer, text, text, bigint, text, timestamptz
) is
  'Service-only verified Stripe Test payout event reducer. Debits the immutable Creator ledger only after an exact connected-account payout.paid event.';

commit;

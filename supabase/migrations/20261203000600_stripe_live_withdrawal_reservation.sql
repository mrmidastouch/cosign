-- Live and Test use one wallet and hold balance, with immutable mode-specific
-- quotes and requests. This migration only reserves funds. No Live worker or
-- payout can start from these rows until a separate verified path is installed.

begin;

alter table cosign_private.creator_wallet_withdrawal_quotes
  add column provider_mode text not null default 'test' check (provider_mode in ('test', 'live')),
  add column live_connect_account_id uuid references cosign_private.creator_stripe_live_connect_accounts(id) on delete restrict,
  add column live_stripe_fee_basis_points integer check (live_stripe_fee_basis_points between 0 and 10000),
  add column live_stripe_fee_fixed_minor bigint check (live_stripe_fee_fixed_minor between 0 and 9007199254740991),
  add constraint creator_wallet_withdrawal_quote_mode_key unique (quote_id, provider_mode),
  add constraint creator_wallet_withdrawal_quote_live_evidence check (
    (provider_mode = 'live' and live_connect_account_id is not null
      and live_stripe_fee_basis_points is not null and live_stripe_fee_fixed_minor is not null)
    or (provider_mode = 'test' and live_connect_account_id is null
      and live_stripe_fee_basis_points is null and live_stripe_fee_fixed_minor is null)
  );
alter table cosign_private.creator_wallet_withdrawal_requests
  add column provider_mode text not null default 'test' check (provider_mode in ('test', 'live')),
  add constraint creator_wallet_withdrawal_request_quote_mode_fk
    foreign key (quote_id, provider_mode)
    references cosign_private.creator_wallet_withdrawal_quotes(quote_id, provider_mode) on delete restrict;

create function cosign_private.guard_creator_live_withdrawal_quote_fields()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.provider_mode <> old.provider_mode
      or new.live_connect_account_id is distinct from old.live_connect_account_id
      or new.live_stripe_fee_basis_points is distinct from old.live_stripe_fee_basis_points
      or new.live_stripe_fee_fixed_minor is distinct from old.live_stripe_fee_fixed_minor then
    raise exception 'creator_wallet_withdrawal_quote_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_live_withdrawal_quote_fields()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_withdrawal_quote_live_fields_immutable
  before update on cosign_private.creator_wallet_withdrawal_quotes
  for each row execute function cosign_private.guard_creator_live_withdrawal_quote_fields();

create function cosign_private.guard_creator_wallet_withdrawal_execution_mode()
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
        and new.status = 'cancelled' and new.payout_state = 'cancelled') then
    raise exception 'stripe_live_withdrawal_worker_required' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_execution_mode()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_withdrawal_request_provider_mode
  before update on cosign_private.creator_wallet_withdrawal_requests
  for each row execute function cosign_private.guard_creator_wallet_withdrawal_execution_mode();

create table cosign_private.creator_wallet_live_withdrawal_fee_schedules (
  currency_code text primary key check (currency_code ~ '^[A-Z]{3}$'),
  minimum_amount_minor bigint not null check (minimum_amount_minor between 1 and 9007199254740991
    and (currency_code <> 'USD' or minimum_amount_minor >= 1500)),
  stripe_fee_basis_points integer not null check (stripe_fee_basis_points between 0 and 10000),
  stripe_fee_fixed_minor bigint not null check (stripe_fee_fixed_minor between 0 and 9007199254740991),
  schedule_reference text not null check (
    schedule_reference = pg_catalog.btrim(schedule_reference) and char_length(schedule_reference) between 4 and 200
  ),
  verified_at timestamptz not null check (pg_catalog.isfinite(verified_at)),
  valid_until timestamptz not null check (pg_catalog.isfinite(valid_until) and valid_until > verified_at),
  quotes_enabled boolean not null default false
);
alter table cosign_private.creator_wallet_live_withdrawal_fee_schedules enable row level security;
revoke all on cosign_private.creator_wallet_live_withdrawal_fee_schedules from public, anon, authenticated, service_role;

create function cosign_private.assert_creator_live_withdrawal_gates(p_owner uuid)
returns cosign_private.creator_stripe_live_connect_accounts language plpgsql set search_path = '' as $$
declare
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
begin
  perform cosign_private.require_complete_creator(p_owner);
  if exists (select 1 from cosign_private.account_deletion_requests request
      where request.owner_user_id = p_owner
        and request.status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing')) then
    raise exception 'account_deletion_in_progress' using errcode = '55000';
  end if;

  select * into v_account from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = p_owner and account.stripe_account_id is not null
      and account.details_submitted and account.payouts_enabled and account.transfers_active
      and account.currently_due_count = 0 and not account.review_pending and not account.restricted
      and account.last_checked_at > pg_catalog.clock_timestamp() - interval '15 minutes' for share;
  if not found then raise exception 'stripe_payout_account_not_verified' using errcode = '55000'; end if;

  if (select count(distinct connection.platform) from public.creator_social_connections connection
      where connection.creator_user_id = p_owner and connection.platform in ('tiktok', 'instagram')
        and connection.state in ('connected', 'healthy') and connection.ownership_verified_at is not null) <> 2 then
    raise exception 'verified_social_accounts_required' using errcode = '55000';
  end if;
  return v_account;
end;
$$;
revoke all on function cosign_private.assert_creator_live_withdrawal_gates(uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.require_creator_live_withdrawal_fee(p_currency_code text)
returns cosign_private.creator_wallet_live_withdrawal_fee_schedules language plpgsql set search_path = '' as $$
declare
  v_fee cosign_private.creator_wallet_live_withdrawal_fee_schedules%rowtype;
begin
  select * into v_fee from cosign_private.creator_wallet_live_withdrawal_fee_schedules fee
    where fee.currency_code = p_currency_code and fee.quotes_enabled for share;
  if not found then raise exception 'wallet_withdrawals_unavailable' using errcode = '55000'; end if;
  if v_fee.verified_at > pg_catalog.clock_timestamp() or v_fee.valid_until <= pg_catalog.clock_timestamp() then
    raise exception 'processor_fee_schedule_unverified' using errcode = '55000';
  end if;
  return v_fee;
end;
$$;
revoke all on function cosign_private.require_creator_live_withdrawal_fee(text)
  from public, anon, authenticated, service_role;

-- Call while holding the owner's wallet row. Creator funds and pending holds
-- are shared across modes so a second rail cannot reserve the same balance.
create function cosign_private.creator_wallet_unreserved_withdrawal_balance(p_owner uuid, p_currency_code text)
returns numeric language sql stable set search_path = '' as $$
  select (select coalesce(sum(entry.amount_minor), 0) from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = p_owner and entry.currency_code = p_currency_code)
    - (select coalesce(sum(request.amount_minor), 0) from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = p_owner and request.currency_code = p_currency_code and request.status = 'requested');
$$;
revoke all on function cosign_private.creator_wallet_unreserved_withdrawal_balance(uuid, text)
  from public, anon, authenticated, service_role;

create function public.quote_my_creator_wallet_live_withdrawal(p_amount_minor bigint, p_currency_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
  v_fee cosign_private.creator_wallet_live_withdrawal_fee_schedules%rowtype;
  v_wallet cosign_private.creator_wallet_accounts%rowtype;
  v_available numeric;
  v_cosign_fee bigint;
  v_stripe_fee bigint;
  v_payout bigint;
  v_quote_id uuid;
  v_now timestamptz;
  v_expires_at timestamptz;
begin
  if v_owner is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if auth.role() is distinct from 'authenticated' then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  if p_amount_minor is null or p_amount_minor not between 1 and 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$' then
    raise exception 'invalid_withdrawal_amount' using errcode = '22023';
  end if;

  v_account := cosign_private.assert_creator_live_withdrawal_gates(v_owner);
  v_fee := cosign_private.require_creator_live_withdrawal_fee(p_currency_code);
  if p_amount_minor < v_fee.minimum_amount_minor then raise exception 'below_minimum_withdrawal' using errcode = '22023'; end if;

  select * into v_wallet from cosign_private.creator_wallet_accounts wallet
    where wallet.owner_user_id = v_owner and wallet.currency_code = p_currency_code for update;
  if not found then raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023'; end if;
  v_available := cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, p_currency_code);
  if p_amount_minor > v_available then raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023'; end if;

  v_cosign_fee := pg_catalog.round(p_amount_minor::numeric * 25 / 10000)::bigint;
  v_stripe_fee := pg_catalog.round(p_amount_minor::numeric * v_fee.stripe_fee_basis_points / 10000)::bigint
    + v_fee.stripe_fee_fixed_minor;
  v_payout := p_amount_minor - v_cosign_fee - v_stripe_fee;
  if v_payout <= 0 then raise exception 'withdrawal_fees_exceed_amount' using errcode = '22023'; end if;
  v_now := pg_catalog.clock_timestamp();
  v_expires_at := least(v_now + interval '5 minutes', v_fee.valid_until, v_account.last_checked_at + interval '15 minutes');
  if v_expires_at <= v_now then raise exception 'withdrawal_quote_stale' using errcode = '40001'; end if;

  insert into cosign_private.creator_wallet_withdrawal_quotes (
    wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor,
    payout_amount_minor, wallet_revision, minimum_amount_minor, fee_schedule_reference, quoted_at, expires_at,
    provider_mode, live_connect_account_id, live_stripe_fee_basis_points, live_stripe_fee_fixed_minor
  ) values (
    v_wallet.wallet_id, v_owner, p_currency_code, p_amount_minor, v_cosign_fee, v_stripe_fee,
    v_payout, v_wallet.revision, v_fee.minimum_amount_minor, v_fee.schedule_reference, v_now, v_expires_at,
    'live', v_account.id, v_fee.stripe_fee_basis_points, v_fee.stripe_fee_fixed_minor
  ) returning quote_id into v_quote_id;
  return pg_catalog.jsonb_build_object(
    'quote_id', v_quote_id, 'wallet_id', v_wallet.wallet_id, 'wallet_version', v_wallet.revision,
    'currency_code', p_currency_code, 'amount_minor', p_amount_minor, 'cosign_fee_minor', v_cosign_fee,
    'stripe_fee_minor', v_stripe_fee, 'payout_amount_minor', v_payout,
    'available_balance_minor', least(v_available, 9007199254740991)::bigint,
    'minimum_amount_minor', v_fee.minimum_amount_minor, 'fee_schedule_reference', v_fee.schedule_reference,
    'expires_at', v_expires_at, 'provider_mode', 'live'
  );
end;
$$;
revoke all on function public.quote_my_creator_wallet_live_withdrawal(bigint, text) from public, anon, service_role;
grant execute on function public.quote_my_creator_wallet_live_withdrawal(bigint, text) to authenticated;

create function cosign_private.creator_wallet_withdrawal_public_record(p_request cosign_private.creator_wallet_withdrawal_requests)
returns jsonb language sql stable set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'withdrawal_id', (p_request).withdrawal_id, 'request_id', (p_request).request_id, 'quote_id', (p_request).quote_id,
    'currency_code', (p_request).currency_code, 'amount_minor', (p_request).amount_minor,
    'cosign_fee_minor', (p_request).cosign_fee_minor, 'stripe_fee_minor', (p_request).stripe_fee_minor,
    'payout_amount_minor', (p_request).payout_amount_minor, 'status', (p_request).status,
    'payout_state', (p_request).payout_state, 'provider_error_code', (p_request).provider_error_code,
    'requested_at', (p_request).requested_at, 'cancelled_at', (p_request).cancelled_at, 'paid_at', (p_request).paid_at
  ) || case when (p_request).provider_mode = 'live' then pg_catalog.jsonb_build_object('provider_mode', 'live')
    else '{}'::jsonb end;
$$;
revoke all on function cosign_private.creator_wallet_withdrawal_public_record(cosign_private.creator_wallet_withdrawal_requests)
  from public, anon, authenticated, service_role;

create function cosign_private.reserve_creator_wallet_withdrawal(p_quote_id uuid, p_request_id uuid, p_mode text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_quote cosign_private.creator_wallet_withdrawal_quotes%rowtype;
  v_wallet cosign_private.creator_wallet_accounts%rowtype;
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
  v_fee cosign_private.creator_wallet_live_withdrawal_fee_schedules%rowtype;
begin
  if v_owner is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if auth.role() is distinct from 'authenticated' then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  if p_quote_id is null or p_request_id is null then raise exception 'invalid_withdrawal_request' using errcode = '22023'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('creator-wallet-withdrawal-request:' || p_request_id::text, 0));

  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request where request.request_id = p_request_id;
  if found then
    if v_request.owner_user_id is distinct from v_owner or v_request.quote_id <> p_quote_id
        or v_request.provider_mode <> p_mode then
      raise exception 'withdrawal_request_id_conflict' using errcode = '23505';
    end if;
    return cosign_private.creator_wallet_withdrawal_public_record(v_request);
  end if;

  select * into v_quote from cosign_private.creator_wallet_withdrawal_quotes quote
    where quote.quote_id = p_quote_id and quote.owner_user_id = v_owner and quote.provider_mode = p_mode for update;
  if not found then raise exception 'withdrawal_quote_unavailable' using errcode = '22023'; end if;
  if v_quote.consumed_at is not null then raise exception 'withdrawal_quote_already_used' using errcode = '23505'; end if;
  if v_quote.expires_at <= pg_catalog.clock_timestamp() then raise exception 'withdrawal_quote_expired' using errcode = '22023'; end if;

  if p_mode = 'live' then
    v_account := cosign_private.assert_creator_live_withdrawal_gates(v_owner);
    v_fee := cosign_private.require_creator_live_withdrawal_fee(v_quote.currency_code);
    if v_quote.live_connect_account_id <> v_account.id or v_quote.minimum_amount_minor <> v_fee.minimum_amount_minor
        or v_quote.fee_schedule_reference <> v_fee.schedule_reference
        or v_quote.live_stripe_fee_basis_points <> v_fee.stripe_fee_basis_points
        or v_quote.live_stripe_fee_fixed_minor <> v_fee.stripe_fee_fixed_minor then
      raise exception 'withdrawal_quote_stale' using errcode = '40001';
    end if;
  else
    perform cosign_private.assert_creator_withdrawal_gates(v_owner);
    if not exists (select 1 from cosign_private.creator_wallet_withdrawal_policy policy
        where policy.singleton and policy.withdrawals_enabled and policy.provider_mode = 'test') then
      raise exception 'wallet_withdrawals_unavailable' using errcode = '55000';
    end if;
  end if;

  select * into v_wallet from cosign_private.creator_wallet_accounts wallet
    where wallet.wallet_id = v_quote.wallet_id and wallet.owner_user_id = v_owner
      and wallet.currency_code = v_quote.currency_code for update;
  if not found or v_wallet.revision <> v_quote.wallet_revision then
    raise exception 'withdrawal_quote_stale' using errcode = '40001';
  end if;
  if v_quote.expires_at <= pg_catalog.clock_timestamp() then raise exception 'withdrawal_quote_expired' using errcode = '22023'; end if;
  if p_mode = 'live' then
    -- The wallet lock can wait behind another transaction. Recheck deletions,
    -- connected socials, account freshness, and the current fee validity at
    -- the moment the reservation can actually be written.
    perform cosign_private.assert_creator_live_withdrawal_gates(v_owner);
    perform cosign_private.require_creator_live_withdrawal_fee(v_quote.currency_code);
  end if;
  if v_quote.amount_minor > cosign_private.creator_wallet_unreserved_withdrawal_balance(v_owner, v_quote.currency_code) then
    raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023';
  end if;

  insert into cosign_private.creator_wallet_withdrawal_requests (
    request_id, quote_id, wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor,
    stripe_fee_minor, payout_amount_minor, fee_schedule_reference, provider_mode
  ) values (
    p_request_id, v_quote.quote_id, v_quote.wallet_id, v_owner, v_quote.currency_code, v_quote.amount_minor,
    v_quote.cosign_fee_minor, v_quote.stripe_fee_minor, v_quote.payout_amount_minor, v_quote.fee_schedule_reference, p_mode
  ) returning * into v_request;
  update cosign_private.creator_wallet_withdrawal_quotes quote set
    consumed_by_request_id = p_request_id, consumed_at = pg_catalog.clock_timestamp() where quote.quote_id = v_quote.quote_id;
  return cosign_private.creator_wallet_withdrawal_public_record(v_request);
end;
$$;
revoke all on function cosign_private.reserve_creator_wallet_withdrawal(uuid, uuid, text)
  from public, anon, authenticated, service_role;

create function cosign_private.cancel_creator_wallet_withdrawal(p_request_id uuid, p_mode text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
begin
  if v_owner is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if auth.role() is distinct from 'authenticated' or p_request_id is null then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
    where request.request_id = p_request_id and request.owner_user_id = v_owner and request.provider_mode = p_mode for update;
  if not found then raise exception 'withdrawal_request_unavailable' using errcode = '22023'; end if;
  if v_request.status = 'requested' then
    update cosign_private.creator_wallet_withdrawal_requests request set status = 'cancelled', cancelled_at = pg_catalog.clock_timestamp()
    where request.withdrawal_id = v_request.withdrawal_id returning * into v_request;
  end if;
  return cosign_private.creator_wallet_withdrawal_public_record(v_request);
end;
$$;
revoke all on function cosign_private.cancel_creator_wallet_withdrawal(uuid, text)
  from public, anon, authenticated, service_role;

create function cosign_private.read_creator_wallet_withdrawal_receipt(p_request_id uuid, p_withdrawal_id uuid, p_mode text)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_record jsonb;
begin
  perform cosign_private.require_complete_creator(v_owner);
  if (p_request_id is null) = (p_withdrawal_id is null) then
    raise exception 'invalid_withdrawal_request' using errcode = '22023';
  end if;
  select cosign_private.creator_wallet_withdrawal_public_record(request) into v_record
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.owner_user_id = v_owner and request.provider_mode = p_mode
    and (request.request_id = p_request_id or request.withdrawal_id = p_withdrawal_id);
  return v_record;
end;
$$;
revoke all on function cosign_private.read_creator_wallet_withdrawal_receipt(uuid, uuid, text)
  from public, anon, authenticated, service_role;

create function cosign_private.read_creator_wallet_withdrawals(p_mode text)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_records jsonb;
begin
  if v_owner is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if not exists (select 1 from public.profiles profile where profile.owner_user_id = v_owner and profile.kind = 'creator') then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;
  select coalesce(pg_catalog.jsonb_agg(cosign_private.creator_wallet_withdrawal_public_record(recent.request_row)
    order by recent.requested_at desc, recent.withdrawal_id desc), '[]'::jsonb) into v_records
  from (
    select request as request_row, request.requested_at, request.withdrawal_id
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner and request.provider_mode = p_mode
    order by request.requested_at desc, request.withdrawal_id desc limit 20
  ) recent;
  return v_records;
end;
$$;
revoke all on function cosign_private.read_creator_wallet_withdrawals(text)
  from public, anon, authenticated, service_role;

create or replace function public.request_my_creator_wallet_withdrawal(p_quote_id uuid, p_request_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select cosign_private.reserve_creator_wallet_withdrawal(p_quote_id, p_request_id, 'test');
$$;
create function public.request_my_creator_wallet_live_withdrawal(p_quote_id uuid, p_request_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select cosign_private.reserve_creator_wallet_withdrawal(p_quote_id, p_request_id, 'live');
$$;
revoke all on function public.request_my_creator_wallet_live_withdrawal(uuid, uuid) from public, anon, service_role;
grant execute on function public.request_my_creator_wallet_live_withdrawal(uuid, uuid) to authenticated;

create or replace function public.cancel_my_creator_wallet_withdrawal(p_request_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select cosign_private.cancel_creator_wallet_withdrawal(p_request_id, 'test');
$$;
create function public.cancel_my_creator_wallet_live_withdrawal(p_request_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select cosign_private.cancel_creator_wallet_withdrawal(p_request_id, 'live');
$$;
revoke all on function public.cancel_my_creator_wallet_live_withdrawal(uuid) from public, anon, service_role;
grant execute on function public.cancel_my_creator_wallet_live_withdrawal(uuid) to authenticated;

create or replace function public.get_my_creator_wallet_withdrawal_receipt(
  p_request_id uuid default null, p_withdrawal_id uuid default null
)
returns jsonb language sql stable security definer set search_path = '' as $$
  select cosign_private.read_creator_wallet_withdrawal_receipt(p_request_id, p_withdrawal_id, 'test');
$$;
create function public.get_my_creator_wallet_live_withdrawal_receipt(
  p_request_id uuid default null, p_withdrawal_id uuid default null
)
returns jsonb language sql stable security definer set search_path = '' as $$
  select cosign_private.read_creator_wallet_withdrawal_receipt(p_request_id, p_withdrawal_id, 'live');
$$;
revoke all on function public.get_my_creator_wallet_live_withdrawal_receipt(uuid, uuid) from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_live_withdrawal_receipt(uuid, uuid) to authenticated;

create or replace function public.get_my_creator_wallet_withdrawals()
returns jsonb language sql stable security definer set search_path = '' as $$
  select cosign_private.read_creator_wallet_withdrawals('test');
$$;
create function public.get_my_creator_wallet_live_withdrawals()
returns jsonb language sql stable security definer set search_path = '' as $$
  select cosign_private.read_creator_wallet_withdrawals('live');
$$;
revoke all on function public.get_my_creator_wallet_live_withdrawals() from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_live_withdrawals() to authenticated;

commit;

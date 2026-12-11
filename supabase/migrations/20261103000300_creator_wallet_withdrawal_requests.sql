-- Source implementation for server-priced Creator wallet withdrawals.
-- This migration records a quote and a cancellable reservation only. The
-- feature defaults off, is pinned to Stripe Test mode, and never transfers or
-- pays out funds. Live withdrawals require a separately reviewed executor.

begin;

create table cosign_private.creator_wallet_accounts (
  wallet_id uuid primary key default pg_catalog.gen_random_uuid(),
  owner_user_id uuid references auth.users(id) on delete set null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  revision bigint not null default 0 check (revision >= 0),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (owner_user_id, currency_code)
);
create index creator_wallet_accounts_owner_idx
  on cosign_private.creator_wallet_accounts(owner_user_id, currency_code)
  where owner_user_id is not null;
alter table cosign_private.creator_wallet_accounts enable row level security;
revoke all on cosign_private.creator_wallet_accounts from public, anon, authenticated, service_role;

-- Seed revisions from the existing immutable ledger so quotes created after
-- deployment are invalidated by any later ledger activity.
insert into cosign_private.creator_wallet_accounts(owner_user_id, currency_code, revision)
select entry.owner_user_id, entry.currency_code, count(*)::bigint
from cosign_private.creator_wallet_ledger_entries entry
where entry.owner_user_id is not null
group by entry.owner_user_id, entry.currency_code
on conflict (owner_user_id, currency_code) do nothing;

create table cosign_private.creator_wallet_withdrawal_policy (
  singleton boolean primary key default true check (singleton),
  withdrawals_enabled boolean not null default false,
  provider_mode text not null default 'test' check (provider_mode = 'test'),
  minimum_amount_minor bigint not null default 1500
    check (minimum_amount_minor > 0 and minimum_amount_minor <= 9007199254740991),
  cosign_fee_basis_points integer not null default 25
    check (cosign_fee_basis_points between 0 and 10000),
  quote_ttl_seconds integer not null default 300
    check (quote_ttl_seconds between 60 and 900),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_by_user_id uuid references auth.users(id) on delete set null
);
alter table cosign_private.creator_wallet_withdrawal_policy enable row level security;
revoke all on cosign_private.creator_wallet_withdrawal_policy
  from public, anon, authenticated, service_role;
insert into cosign_private.creator_wallet_withdrawal_policy(singleton)
values (true) on conflict (singleton) do nothing;

-- The quoted Stripe amount must come from a fee schedule actually verified for
-- this Stripe account. Missing configuration prevents quotes; client-side or
-- public-list-price estimates are never substituted.
create table cosign_private.creator_wallet_payout_fee_schedules (
  currency_code text primary key check (currency_code ~ '^[A-Z]{3}$'),
  stripe_fee_basis_points integer not null
    check (stripe_fee_basis_points between 0 and 10000),
  stripe_fee_fixed_minor bigint not null
    check (stripe_fee_fixed_minor >= 0 and stripe_fee_fixed_minor <= 9007199254740991),
  schedule_reference text not null check (
    schedule_reference = pg_catalog.btrim(schedule_reference)
    and pg_catalog.char_length(schedule_reference) between 4 and 200
  ),
  verified_at timestamptz not null,
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_by_user_id uuid references auth.users(id) on delete set null
);
alter table cosign_private.creator_wallet_payout_fee_schedules enable row level security;
revoke all on cosign_private.creator_wallet_payout_fee_schedules
  from public, anon, authenticated, service_role;

create table cosign_private.creator_wallet_withdrawal_quotes (
  quote_id uuid primary key default pg_catalog.gen_random_uuid(),
  wallet_id uuid not null references cosign_private.creator_wallet_accounts(wallet_id) on delete restrict,
  owner_user_id uuid references auth.users(id) on delete set null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  cosign_fee_minor bigint not null check (cosign_fee_minor >= 0 and cosign_fee_minor <= amount_minor),
  stripe_fee_minor bigint not null check (stripe_fee_minor >= 0 and stripe_fee_minor <= amount_minor),
  payout_amount_minor bigint not null check (payout_amount_minor > 0 and payout_amount_minor <= amount_minor),
  wallet_revision bigint not null check (wallet_revision >= 0),
  minimum_amount_minor bigint not null check (minimum_amount_minor > 0),
  fee_schedule_reference text not null,
  quoted_at timestamptz not null default pg_catalog.clock_timestamp(),
  expires_at timestamptz not null,
  consumed_by_request_id uuid,
  consumed_at timestamptz,
  check (expires_at > quoted_at),
  check (payout_amount_minor = amount_minor - cosign_fee_minor - stripe_fee_minor),
  check ((consumed_by_request_id is null) = (consumed_at is null))
);
create index creator_wallet_withdrawal_quotes_owner_idx
  on cosign_private.creator_wallet_withdrawal_quotes(owner_user_id, quoted_at desc);
alter table cosign_private.creator_wallet_withdrawal_quotes enable row level security;
revoke all on cosign_private.creator_wallet_withdrawal_quotes
  from public, anon, authenticated, service_role;

create table cosign_private.creator_wallet_withdrawal_requests (
  withdrawal_id uuid primary key default pg_catalog.gen_random_uuid(),
  request_id uuid not null unique,
  quote_id uuid not null unique
    references cosign_private.creator_wallet_withdrawal_quotes(quote_id) on delete restrict,
  wallet_id uuid not null references cosign_private.creator_wallet_accounts(wallet_id) on delete restrict,
  owner_user_id uuid references auth.users(id) on delete set null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  cosign_fee_minor bigint not null check (cosign_fee_minor >= 0 and cosign_fee_minor <= amount_minor),
  stripe_fee_minor bigint not null check (stripe_fee_minor >= 0 and stripe_fee_minor <= amount_minor),
  payout_amount_minor bigint not null check (payout_amount_minor > 0 and payout_amount_minor <= amount_minor),
  fee_schedule_reference text not null,
  status text not null default 'requested'
    check (status in ('requested', 'cancelled')),
  requested_at timestamptz not null default pg_catalog.clock_timestamp(),
  cancelled_at timestamptz,
  check (payout_amount_minor = amount_minor - cosign_fee_minor - stripe_fee_minor),
  check ((status = 'cancelled') = (cancelled_at is not null))
);
create index creator_wallet_withdrawal_requests_owner_idx
  on cosign_private.creator_wallet_withdrawal_requests(owner_user_id, requested_at desc);
create index creator_wallet_withdrawal_requests_active_wallet_idx
  on cosign_private.creator_wallet_withdrawal_requests(wallet_id, currency_code)
  where status = 'requested';
alter table cosign_private.creator_wallet_withdrawal_requests enable row level security;
revoke all on cosign_private.creator_wallet_withdrawal_requests
  from public, anon, authenticated, service_role;

alter table cosign_private.creator_wallet_withdrawal_quotes
  add constraint creator_wallet_withdrawal_quote_request_fk
  foreign key (consumed_by_request_id)
  references cosign_private.creator_wallet_withdrawal_requests(request_id) on delete restrict;

create function cosign_private.bump_creator_wallet_revision()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_owner_user_id uuid;
  v_currency_code text;
begin
  if tg_table_name = 'creator_wallet_ledger_entries' then
    v_owner_user_id := new.owner_user_id;
    v_currency_code := new.currency_code;
  else
    v_owner_user_id := new.owner_user_id;
    v_currency_code := new.currency_code;
  end if;
  if v_owner_user_id is null then return new; end if;

  insert into cosign_private.creator_wallet_accounts(owner_user_id, currency_code, revision)
  values (v_owner_user_id, v_currency_code, 1)
  on conflict (owner_user_id, currency_code) do update
    set revision = cosign_private.creator_wallet_accounts.revision + 1,
        updated_at = pg_catalog.clock_timestamp();
  return new;
end;
$$;
revoke all on function cosign_private.bump_creator_wallet_revision()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_ledger_revision
  after insert on cosign_private.creator_wallet_ledger_entries
  for each row execute function cosign_private.bump_creator_wallet_revision();
create trigger creator_wallet_withdrawal_revision
  after insert or update of status on cosign_private.creator_wallet_withdrawal_requests
  for each row execute function cosign_private.bump_creator_wallet_revision();

create function cosign_private.guard_creator_wallet_withdrawal_quote()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_quote_is_immutable' using errcode = '55000';
  end if;
  -- Preserve a fee quote after account erasure without retaining its owner ID.
  -- The only permitted owner change is the FK's ON DELETE SET NULL action.
  if old.owner_user_id is not null and new.owner_user_id is null
      and not exists (select 1 from auth.users account where account.id = old.owner_user_id)
      and new.quote_id = old.quote_id
      and new.wallet_id = old.wallet_id
      and new.currency_code = old.currency_code
      and new.amount_minor = old.amount_minor
      and new.cosign_fee_minor = old.cosign_fee_minor
      and new.stripe_fee_minor = old.stripe_fee_minor
      and new.payout_amount_minor = old.payout_amount_minor
      and new.wallet_revision = old.wallet_revision
      and new.minimum_amount_minor = old.minimum_amount_minor
      and new.fee_schedule_reference = old.fee_schedule_reference
      and new.quoted_at = old.quoted_at
      and new.expires_at = old.expires_at
      and new.consumed_by_request_id is not distinct from old.consumed_by_request_id
      and new.consumed_at is not distinct from old.consumed_at then
    return new;
  end if;
  if new.quote_id is distinct from old.quote_id
      or new.wallet_id is distinct from old.wallet_id
      or new.owner_user_id is distinct from old.owner_user_id
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.cosign_fee_minor is distinct from old.cosign_fee_minor
      or new.stripe_fee_minor is distinct from old.stripe_fee_minor
      or new.payout_amount_minor is distinct from old.payout_amount_minor
      or new.wallet_revision is distinct from old.wallet_revision
      or new.minimum_amount_minor is distinct from old.minimum_amount_minor
      or new.fee_schedule_reference is distinct from old.fee_schedule_reference
      or new.quoted_at is distinct from old.quoted_at
      or new.expires_at is distinct from old.expires_at
      or old.consumed_by_request_id is not null
      or new.consumed_by_request_id is null
      or new.consumed_at is null then
    raise exception 'creator_wallet_withdrawal_quote_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_quote()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_withdrawal_quote_immutable
  before update or delete on cosign_private.creator_wallet_withdrawal_quotes
  for each row execute function cosign_private.guard_creator_wallet_withdrawal_quote();

create function cosign_private.guard_creator_wallet_withdrawal_request()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;
  -- Preserve financial history when an owner is erased. This transition is
  -- only possible as auth.users applies ON DELETE SET NULL.
  if old.owner_user_id is not null and new.owner_user_id is null
      and not exists (select 1 from auth.users account where account.id = old.owner_user_id)
      and new.withdrawal_id = old.withdrawal_id
      and new.request_id = old.request_id
      and new.quote_id = old.quote_id
      and new.wallet_id = old.wallet_id
      and new.currency_code = old.currency_code
      and new.amount_minor = old.amount_minor
      and new.cosign_fee_minor = old.cosign_fee_minor
      and new.stripe_fee_minor = old.stripe_fee_minor
      and new.payout_amount_minor = old.payout_amount_minor
      and new.fee_schedule_reference = old.fee_schedule_reference
      and new.status = old.status
      and new.requested_at = old.requested_at
      and new.cancelled_at is not distinct from old.cancelled_at then
    return new;
  end if;
  if new.withdrawal_id is distinct from old.withdrawal_id
      or new.request_id is distinct from old.request_id
      or new.quote_id is distinct from old.quote_id
      or new.wallet_id is distinct from old.wallet_id
      or (new.owner_user_id is distinct from old.owner_user_id and new.owner_user_id is not null)
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.cosign_fee_minor is distinct from old.cosign_fee_minor
      or new.stripe_fee_minor is distinct from old.stripe_fee_minor
      or new.payout_amount_minor is distinct from old.payout_amount_minor
      or new.fee_schedule_reference is distinct from old.fee_schedule_reference
      or new.requested_at is distinct from old.requested_at
      or old.status <> 'requested'
      or new.status <> 'cancelled'
      or new.cancelled_at is null then
    raise exception 'creator_wallet_withdrawal_history_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_request()
  from public, anon, authenticated, service_role;
create trigger creator_wallet_withdrawal_request_immutable
  before update or delete on cosign_private.creator_wallet_withdrawal_requests
  for each row execute function cosign_private.guard_creator_wallet_withdrawal_request();

create function cosign_private.assert_creator_withdrawal_gates(p_owner_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = p_owner_user_id and profile.kind = 'creator'
  ) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  if exists (
    select 1 from cosign_private.account_deletion_requests request
    where request.owner_user_id = p_owner_user_id
      and request.status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing')
  ) then
    raise exception 'account_deletion_in_progress' using errcode = '55000';
  end if;

  if not exists (
      select 1 from cosign_private.creator_stripe_test_connect_accounts account
      where account.creator_user_id = p_owner_user_id
        and account.stripe_account_id is not null
        and account.details_submitted
        and account.payouts_enabled
        and account.transfers_active
        and account.currently_due_count = 0
        and account.last_checked_at >= pg_catalog.clock_timestamp() - interval '15 minutes'
    ) then
    raise exception 'stripe_payout_account_not_verified' using errcode = '55000';
  end if;

  if not exists (
      select 1 from public.creator_social_connections connection
      where connection.creator_user_id = p_owner_user_id
        and connection.platform = 'tiktok'::public.cosign_social_platform
        and connection.state in (
          'connected'::public.cosign_social_connection_state,
          'healthy'::public.cosign_social_connection_state
        )
        and connection.ownership_verified_at is not null
    ) or not exists (
      select 1 from public.creator_social_connections connection
      where connection.creator_user_id = p_owner_user_id
        and connection.platform = 'instagram'::public.cosign_social_platform
        and connection.state in (
          'connected'::public.cosign_social_connection_state,
          'healthy'::public.cosign_social_connection_state
        )
        and connection.ownership_verified_at is not null
    ) then
    raise exception 'verified_social_accounts_required' using errcode = '55000';
  end if;
end;
$$;
revoke all on function cosign_private.assert_creator_withdrawal_gates(uuid)
  from public, anon, authenticated, service_role;

create function public.quote_my_creator_wallet_withdrawal(
  p_amount_minor bigint,
  p_currency_code text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_owner_user_id uuid := auth.uid();
  v_policy cosign_private.creator_wallet_withdrawal_policy%rowtype;
  v_fee cosign_private.creator_wallet_payout_fee_schedules%rowtype;
  v_wallet cosign_private.creator_wallet_accounts%rowtype;
  v_balance numeric;
  v_reserved numeric;
  v_cosign_fee bigint;
  v_stripe_fee bigint;
  v_payout_amount bigint;
  v_quote_id uuid;
  v_expires_at timestamptz;
begin
  if v_owner_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  if p_amount_minor is null or p_amount_minor <= 0
      or p_amount_minor > 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$' then
    raise exception 'invalid_withdrawal_amount' using errcode = '22023';
  end if;

  perform cosign_private.assert_creator_withdrawal_gates(v_owner_user_id);
  select * into v_policy from cosign_private.creator_wallet_withdrawal_policy policy
    where policy.singleton;
  if not coalesce(v_policy.withdrawals_enabled, false)
      or v_policy.provider_mode <> 'test' then
    raise exception 'wallet_withdrawals_unavailable' using errcode = '55000';
  end if;
  select * into v_fee from cosign_private.creator_wallet_payout_fee_schedules fee
    where fee.currency_code = p_currency_code;
  if v_fee.currency_code is null or v_fee.verified_at is null
      or v_fee.schedule_reference is null then
    raise exception 'processor_fee_schedule_unverified' using errcode = '55000';
  end if;
  if p_amount_minor < v_policy.minimum_amount_minor then
    raise exception 'below_minimum_withdrawal' using errcode = '22023';
  end if;

  insert into cosign_private.creator_wallet_accounts(owner_user_id, currency_code)
  values (v_owner_user_id, p_currency_code)
  on conflict (owner_user_id, currency_code) do nothing;
  select * into v_wallet from cosign_private.creator_wallet_accounts wallet
    where wallet.owner_user_id = v_owner_user_id
      and wallet.currency_code = p_currency_code
    for update;

  select coalesce(sum(entry.amount_minor), 0)::numeric into v_balance
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_owner_user_id
      and entry.currency_code = p_currency_code;
  select coalesce(sum(request.amount_minor), 0)::numeric into v_reserved
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner_user_id
      and request.currency_code = p_currency_code
      and request.status = 'requested';
  if p_amount_minor > v_balance - v_reserved then
    raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023';
  end if;

  v_cosign_fee := pg_catalog.round(
    p_amount_minor::numeric * v_policy.cosign_fee_basis_points / 10000
  )::bigint;
  v_stripe_fee := pg_catalog.round(
    p_amount_minor::numeric * v_fee.stripe_fee_basis_points / 10000
  )::bigint + v_fee.stripe_fee_fixed_minor;
  if v_cosign_fee + v_stripe_fee >= p_amount_minor then
    raise exception 'withdrawal_fees_exceed_amount' using errcode = '22023';
  end if;
  v_payout_amount := p_amount_minor - v_cosign_fee - v_stripe_fee;
  v_expires_at := pg_catalog.clock_timestamp()
    + pg_catalog.make_interval(secs => v_policy.quote_ttl_seconds);

  insert into cosign_private.creator_wallet_withdrawal_quotes (
    wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor,
    stripe_fee_minor, payout_amount_minor, wallet_revision,
    minimum_amount_minor, fee_schedule_reference, expires_at
  ) values (
    v_wallet.wallet_id, v_owner_user_id, p_currency_code, p_amount_minor,
    v_cosign_fee, v_stripe_fee, v_payout_amount, v_wallet.revision,
    v_policy.minimum_amount_minor, v_fee.schedule_reference, v_expires_at
  ) returning quote_id into v_quote_id;

  return pg_catalog.jsonb_build_object(
    'quote_id', v_quote_id,
    'wallet_id', v_wallet.wallet_id,
    'wallet_version', v_wallet.revision,
    'currency_code', p_currency_code,
    'amount_minor', p_amount_minor,
    'cosign_fee_minor', v_cosign_fee,
    'stripe_fee_minor', v_stripe_fee,
    'payout_amount_minor', v_payout_amount,
    'available_balance_minor', (v_balance - v_reserved)::bigint,
    'minimum_amount_minor', v_policy.minimum_amount_minor,
    'fee_schedule_reference', v_fee.schedule_reference,
    'expires_at', v_expires_at
  );
end;
$$;
revoke all on function public.quote_my_creator_wallet_withdrawal(bigint, text)
  from public, anon, service_role;
grant execute on function public.quote_my_creator_wallet_withdrawal(bigint, text)
  to authenticated;

create function public.request_my_creator_wallet_withdrawal(
  p_quote_id uuid,
  p_request_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_owner_user_id uuid := auth.uid();
  v_existing cosign_private.creator_wallet_withdrawal_requests%rowtype;
  v_quote cosign_private.creator_wallet_withdrawal_quotes%rowtype;
  v_policy cosign_private.creator_wallet_withdrawal_policy%rowtype;
  v_wallet cosign_private.creator_wallet_accounts%rowtype;
  v_balance numeric;
  v_reserved numeric;
  v_withdrawal_id uuid;
begin
  if v_owner_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  if p_quote_id is null or p_request_id is null then
    raise exception 'invalid_withdrawal_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('creator-wallet-withdrawal-request:' || p_request_id::text, 0)
  );

  select * into v_existing from cosign_private.creator_wallet_withdrawal_requests request
    where request.request_id = p_request_id;
  if v_existing.withdrawal_id is not null then
    if v_existing.owner_user_id <> v_owner_user_id or v_existing.quote_id <> p_quote_id then
      raise exception 'withdrawal_request_id_conflict' using errcode = '23505';
    end if;
    return pg_catalog.jsonb_build_object(
      'withdrawal_id', v_existing.withdrawal_id,
      'request_id', v_existing.request_id,
      'quote_id', v_existing.quote_id,
      'status', v_existing.status,
      'currency_code', v_existing.currency_code,
      'amount_minor', v_existing.amount_minor,
      'cosign_fee_minor', v_existing.cosign_fee_minor,
      'stripe_fee_minor', v_existing.stripe_fee_minor,
      'payout_amount_minor', v_existing.payout_amount_minor,
      'requested_at', v_existing.requested_at,
      'cancelled_at', v_existing.cancelled_at
    );
  end if;

  select * into v_quote from cosign_private.creator_wallet_withdrawal_quotes quote
    where quote.quote_id = p_quote_id and quote.owner_user_id = v_owner_user_id
    for update;
  if v_quote.quote_id is null then
    raise exception 'withdrawal_quote_unavailable' using errcode = '22023';
  end if;
  if v_quote.consumed_at is not null then
    raise exception 'withdrawal_quote_already_used' using errcode = '23505';
  end if;
  if v_quote.expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'withdrawal_quote_expired' using errcode = '22023';
  end if;

  perform cosign_private.assert_creator_withdrawal_gates(v_owner_user_id);
  select * into v_policy from cosign_private.creator_wallet_withdrawal_policy policy
    where policy.singleton;
  if not coalesce(v_policy.withdrawals_enabled, false)
      or v_policy.provider_mode <> 'test' then
    raise exception 'wallet_withdrawals_unavailable' using errcode = '55000';
  end if;

  select * into v_wallet from cosign_private.creator_wallet_accounts wallet
    where wallet.wallet_id = v_quote.wallet_id
      and wallet.owner_user_id = v_owner_user_id
    for update;
  if v_wallet.wallet_id is null or v_wallet.revision <> v_quote.wallet_revision then
    raise exception 'withdrawal_quote_stale' using errcode = '40001';
  end if;

  select coalesce(sum(entry.amount_minor), 0)::numeric into v_balance
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_owner_user_id
      and entry.currency_code = v_quote.currency_code;
  select coalesce(sum(request.amount_minor), 0)::numeric into v_reserved
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner_user_id
      and request.currency_code = v_quote.currency_code
      and request.status = 'requested';
  if v_quote.amount_minor > v_balance - v_reserved then
    raise exception 'withdrawal_exceeds_available_balance' using errcode = '22023';
  end if;

  insert into cosign_private.creator_wallet_withdrawal_requests (
    request_id, quote_id, wallet_id, owner_user_id, currency_code,
    amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor,
    fee_schedule_reference
  ) values (
    p_request_id, v_quote.quote_id, v_quote.wallet_id, v_owner_user_id,
    v_quote.currency_code, v_quote.amount_minor, v_quote.cosign_fee_minor,
    v_quote.stripe_fee_minor, v_quote.payout_amount_minor,
    v_quote.fee_schedule_reference
  ) returning withdrawal_id into v_withdrawal_id;

  update cosign_private.creator_wallet_withdrawal_quotes quote set
    consumed_by_request_id = p_request_id,
    consumed_at = pg_catalog.clock_timestamp()
  where quote.quote_id = v_quote.quote_id;

  return pg_catalog.jsonb_build_object(
    'withdrawal_id', v_withdrawal_id,
    'request_id', p_request_id,
    'quote_id', v_quote.quote_id,
    'status', 'requested',
    'currency_code', v_quote.currency_code,
    'amount_minor', v_quote.amount_minor,
    'cosign_fee_minor', v_quote.cosign_fee_minor,
    'stripe_fee_minor', v_quote.stripe_fee_minor,
    'payout_amount_minor', v_quote.payout_amount_minor,
    'requested_at', pg_catalog.clock_timestamp(),
    'cancelled_at', null
  );
end;
$$;
revoke all on function public.request_my_creator_wallet_withdrawal(uuid, uuid)
  from public, anon, service_role;
grant execute on function public.request_my_creator_wallet_withdrawal(uuid, uuid)
  to authenticated;

create function public.cancel_my_creator_wallet_withdrawal(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_owner_user_id uuid := auth.uid();
  v_request cosign_private.creator_wallet_withdrawal_requests%rowtype;
begin
  if v_owner_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if coalesce(auth.role(), '') <> 'authenticated' or p_request_id is null then
    raise exception 'authenticated_creator_required' using errcode = '42501';
  end if;
  select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
    where request.request_id = p_request_id and request.owner_user_id = v_owner_user_id
    for update;
  if v_request.withdrawal_id is null then
    raise exception 'withdrawal_request_unavailable' using errcode = '22023';
  end if;
  if v_request.status = 'requested' then
    update cosign_private.creator_wallet_withdrawal_requests request set
      status = 'cancelled', cancelled_at = pg_catalog.clock_timestamp()
    where request.withdrawal_id = v_request.withdrawal_id;
    select * into v_request from cosign_private.creator_wallet_withdrawal_requests request
      where request.withdrawal_id = v_request.withdrawal_id;
  end if;
  return pg_catalog.jsonb_build_object(
    'withdrawal_id', v_request.withdrawal_id,
    'request_id', v_request.request_id,
    'quote_id', v_request.quote_id,
    'status', v_request.status,
    'currency_code', v_request.currency_code,
    'amount_minor', v_request.amount_minor,
    'cosign_fee_minor', v_request.cosign_fee_minor,
    'stripe_fee_minor', v_request.stripe_fee_minor,
    'payout_amount_minor', v_request.payout_amount_minor,
    'requested_at', v_request.requested_at,
    'cancelled_at', v_request.cancelled_at
  );
end;
$$;
revoke all on function public.cancel_my_creator_wallet_withdrawal(uuid)
  from public, anon, service_role;
grant execute on function public.cancel_my_creator_wallet_withdrawal(uuid)
  to authenticated;

create function public.get_my_creator_wallet_withdrawals()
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
      'requested_at', recent.requested_at,
      'cancelled_at', recent.cancelled_at
    ) order by recent.requested_at desc
  ), '[]'::jsonb) into v_withdrawals
  from (
    select request.withdrawal_id, request.request_id, request.quote_id, request.currency_code,
      request.amount_minor, request.cosign_fee_minor, request.stripe_fee_minor,
      request.payout_amount_minor, request.status, request.requested_at,
      request.cancelled_at
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner_user_id
    order by request.requested_at desc, request.withdrawal_id desc
    limit 20
  ) recent;
  return v_withdrawals;
end;
$$;
revoke all on function public.get_my_creator_wallet_withdrawals()
  from public, anon;
grant execute on function public.get_my_creator_wallet_withdrawals()
  to authenticated;

comment on table cosign_private.creator_wallet_withdrawal_requests is
  'Immutable fee-snapshotted Creator withdrawal requests with a balance reservation. The default-off Test-only source records intent and cancellation; it does not call Stripe or move funds.';
comment on function public.quote_my_creator_wallet_withdrawal(bigint, text) is
  'Returns a short-lived server-priced quote only with fresh Test Express verification, verified TikTok/Instagram ownership, an operator-enabled Test policy, and an account-specific recorded fee schedule.';
comment on function public.request_my_creator_wallet_withdrawal(uuid, uuid) is
  'Atomically consumes a current wallet-version quote and reserves the gross amount. Retries are request-ID idempotent. No provider transfer or payout occurs.';

-- Account erasure must wait for a requested wallet withdrawal to be cancelled
-- or otherwise resolved; preserve the existing deletion checks and expose the
-- additional hold in both the owner preflight and the audited staff queue.
create or replace function cosign_private.account_deletion_preflight_for(
  p_owner_user_id uuid
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_workspace_transfers integer;
  v_active_deals integer;
  v_unresolved_payments integer;
  v_open_safety_cases integer;
  v_connected_social_accounts integer;
  v_unresolved_support_tickets integer;
  v_open_wallet_withdrawals integer;
begin
  select count(*)::integer into v_workspace_transfers
    from public.brand_workspaces workspace
    where workspace.created_by_user_id = p_owner_user_id
      or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = workspace.id
          and membership.user_id = p_owner_user_id
          and membership.role = 'owner'
          and membership.revoked_at is null
      );

  select count(*)::integer into v_active_deals
    from public.deals deal
    where deal.stage not in ('completed', 'read_only_archive')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

  select count(*)::integer into v_unresolved_payments
    from public.deal_payment_obligations obligation
    join public.deals deal on deal.id = obligation.deal_id
    where obligation.funding_status in ('not_received', 'received')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

  select count(*)::integer into v_open_safety_cases
    from cosign_private.creator_safety_reports report
    where report.state in ('open', 'reviewing')
      and (report.reporter_user_id = p_owner_user_id
        or report.target_user_id = p_owner_user_id);

  select count(*)::integer into v_connected_social_accounts from (
    select connection.id as connection_id
      from public.creator_social_connections connection
      where connection.creator_user_id = p_owner_user_id
        and connection.state not in ('disconnected', 'revoked', 'provider_unavailable')
    union
    select credential.connection_id
      from cosign_private.instagram_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.tiktok_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.youtube_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
  ) connected;

  select count(*)::integer into v_unresolved_support_tickets
    from cosign_private.support_tickets ticket
    where ticket.requester_user_id = p_owner_user_id
      and ticket.status <> 'resolved';

  select count(*)::integer into v_open_wallet_withdrawals
    from cosign_private.creator_wallet_withdrawal_requests withdrawal
    where withdrawal.owner_user_id = p_owner_user_id
      and withdrawal.status = 'requested';

  return pg_catalog.jsonb_build_object(
    'workspace_ownership_transfer_count', v_workspace_transfers,
    'active_deal_count', v_active_deals,
    'unresolved_payment_count', v_unresolved_payments,
    'open_safety_case_count', v_open_safety_cases,
    'connected_social_account_count', v_connected_social_accounts,
    'unresolved_support_ticket_count', v_unresolved_support_tickets,
    'open_wallet_withdrawal_count', v_open_wallet_withdrawals,
    'eligible', v_workspace_transfers = 0
      and v_active_deals = 0
      and v_unresolved_payments = 0
      and v_open_safety_cases = 0
      and v_connected_social_accounts = 0
      and v_unresolved_support_tickets = 0
      and v_open_wallet_withdrawals = 0
  );
end;
$$;
revoke all on function cosign_private.account_deletion_preflight_for(uuid)
  from public, anon, authenticated, service_role;

drop function public.list_account_deletion_review_queue(timestamptz, uuid, integer);
create function public.list_account_deletion_review_queue(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  request_id uuid,
  status text,
  requested_at timestamptz,
  confirmed_at timestamptz,
  cancellation_deadline_at timestamptz,
  workspace_ownership_transfer_count integer,
  active_deal_count integer,
  unresolved_payment_count integer,
  open_safety_case_count integer,
  connected_social_account_count integer,
  unresolved_support_ticket_count integer,
  open_wallet_withdrawal_count integer,
  eligible boolean
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('account_deletion:review');
  v_row record;
  v_preflight jsonb;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_account_deletion_review_page' using errcode = '22023';
  end if;
  for v_row in
    select request.request_id, request.owner_user_id, request.status,
      request.requested_at, request.confirmed_at, request.cancellation_deadline_at
    from cosign_private.account_deletion_requests request
    where request.status in ('confirmed_pending_review', 'scheduled', 'processing')
      and request.confirmed_at is not null
      and (p_before_at is null
        or (request.confirmed_at, request.request_id) < (p_before_at, p_before_id))
    order by request.confirmed_at desc, request.request_id desc
    limit p_limit
  loop
    v_preflight := cosign_private.account_deletion_preflight_for(v_row.owner_user_id);
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'account_deletion_request_viewed', 'account_deletion_request',
      v_row.request_id, pg_catalog.jsonb_build_object(
        'purpose', 'staff_privacy_review', 'status', v_row.status
      )
    );
    request_id := v_row.request_id;
    status := v_row.status;
    requested_at := v_row.requested_at;
    confirmed_at := v_row.confirmed_at;
    cancellation_deadline_at := v_row.cancellation_deadline_at;
    workspace_ownership_transfer_count :=
      coalesce((v_preflight ->> 'workspace_ownership_transfer_count')::integer, 0);
    active_deal_count := coalesce((v_preflight ->> 'active_deal_count')::integer, 0);
    unresolved_payment_count :=
      coalesce((v_preflight ->> 'unresolved_payment_count')::integer, 0);
    open_safety_case_count :=
      coalesce((v_preflight ->> 'open_safety_case_count')::integer, 0);
    connected_social_account_count :=
      coalesce((v_preflight ->> 'connected_social_account_count')::integer, 0);
    unresolved_support_ticket_count :=
      coalesce((v_preflight ->> 'unresolved_support_ticket_count')::integer, 0);
    open_wallet_withdrawal_count :=
      coalesce((v_preflight ->> 'open_wallet_withdrawal_count')::integer, 0);
    eligible := coalesce((v_preflight ->> 'eligible')::boolean, false);
    v_count := v_count + 1;
    return next;
  end loop;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'account_deletion_review_queue_read', 'account_deletion_review_queue',
    v_page_id, v_page_id, pg_catalog.jsonb_build_object('result_count', v_count)
  );
end;
$$;
revoke all on function public.list_account_deletion_review_queue(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_account_deletion_review_queue(timestamptz, uuid, integer)
  to authenticated;
comment on function public.list_account_deletion_review_queue(timestamptz, uuid, integer) is
  'Lists only owner-confirmed deletion requests for explicitly provisioned MFA staff; includes aggregate pending-withdrawal holds and returns no identity or message content.';

commit;

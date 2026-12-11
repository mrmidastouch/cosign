-- Creator-only Stripe Express onboarding in Staging Test mode.
-- This stores opaque provider references and coarse status only. It never
-- stores tax, identity, document, bank, or payout-account details.

create table cosign_private.creator_stripe_test_connect_accounts (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  creator_user_id uuid unique references auth.users(id) on delete set null,
  stripe_account_id text unique check (
    stripe_account_id is null or stripe_account_id ~ '^acct_[A-Za-z0-9]+$'
  ),
  creation_idempotency_key text not null unique check (
    creation_idempotency_key ~ '^cosign_test_connect_[0-9a-f-]{36}$'
  ),
  creation_started_at timestamptz not null default pg_catalog.now(),
  details_submitted boolean not null default false,
  payouts_enabled boolean not null default false,
  transfers_active boolean not null default false,
  currently_due_count smallint not null default 0
    check (currently_due_count between 0 and 500),
  last_checked_at timestamptz,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  check ((stripe_account_id is null) or last_checked_at is not null)
);
create index creator_stripe_test_connect_account_lookup_idx
  on cosign_private.creator_stripe_test_connect_accounts (stripe_account_id)
  where stripe_account_id is not null;
alter table cosign_private.creator_stripe_test_connect_accounts enable row level security;
revoke all on cosign_private.creator_stripe_test_connect_accounts
  from public, anon, authenticated;

create function public.begin_creator_stripe_test_connect_setup(p_creator_user_id uuid)
returns table (
  stripe_account_id text,
  idempotency_key text,
  should_create boolean,
  creation_started_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_account cosign_private.creator_stripe_test_connect_accounts%rowtype;
begin
  if p_creator_user_id is null then
    raise exception 'creator_profile_required' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = p_creator_user_id and profile.kind = 'creator'
  ) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  insert into cosign_private.creator_stripe_test_connect_accounts (
    creator_user_id, creation_idempotency_key
  ) values (
    p_creator_user_id,
    'cosign_test_connect_' || pg_catalog.gen_random_uuid()::text
  ) on conflict (creator_user_id) do nothing;

  select * into v_account
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_creator_user_id
  for update;

  if v_account.stripe_account_id is null
      and v_account.creation_started_at < pg_catalog.now() - interval '20 hours' then
    raise exception 'stripe_connect_needs_reconciliation' using errcode = '55000';
  end if;

  return query select v_account.stripe_account_id,
    v_account.creation_idempotency_key,
    v_account.stripe_account_id is null,
    v_account.creation_started_at;
end;
$$;
revoke all on function public.begin_creator_stripe_test_connect_setup(uuid)
  from public, anon, authenticated;
grant execute on function public.begin_creator_stripe_test_connect_setup(uuid)
  to service_role;

create function public.bind_creator_stripe_test_connect_account(
  p_creator_user_id uuid,
  p_stripe_account_id text,
  p_idempotency_key text
)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_account cosign_private.creator_stripe_test_connect_accounts%rowtype;
begin
  if p_creator_user_id is null
      or p_stripe_account_id is null
      or p_stripe_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_idempotency_key is null then
    raise exception 'invalid_stripe_connect_account' using errcode = '22023';
  end if;

  select * into v_account
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_creator_user_id
  for update;
  if v_account.id is null
      or v_account.creation_idempotency_key <> p_idempotency_key
      or (v_account.stripe_account_id is not null
        and v_account.stripe_account_id <> p_stripe_account_id) then
    raise exception 'stripe_connect_account_conflict' using errcode = '23505';
  end if;

  update cosign_private.creator_stripe_test_connect_accounts account set
    stripe_account_id = p_stripe_account_id,
    last_checked_at = pg_catalog.now(),
    updated_at = pg_catalog.now()
  where account.id = v_account.id;
  return found;
end;
$$;
revoke all on function public.bind_creator_stripe_test_connect_account(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.bind_creator_stripe_test_connect_account(uuid, text, text)
  to service_role;

create function public.get_creator_stripe_test_connect_material(p_creator_user_id uuid)
returns table (stripe_account_id text)
language plpgsql security definer set search_path = '' as $$
begin
  if p_creator_user_id is null then return; end if;
  return query select account.stripe_account_id
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = p_creator_user_id
    and account.stripe_account_id is not null;
end;
$$;
revoke all on function public.get_creator_stripe_test_connect_material(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_stripe_test_connect_material(uuid)
  to service_role;

create function public.update_creator_stripe_test_connect_status(
  p_creator_user_id uuid,
  p_stripe_account_id text,
  p_details_submitted boolean,
  p_payouts_enabled boolean,
  p_transfers_active boolean,
  p_currently_due_count integer
)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_creator_user_id is null
      or p_stripe_account_id is null
      or p_stripe_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_details_submitted is null
      or p_payouts_enabled is null
      or p_transfers_active is null
      or p_currently_due_count is null
      or p_currently_due_count not between 0 and 500 then
    raise exception 'invalid_stripe_connect_status' using errcode = '22023';
  end if;

  update cosign_private.creator_stripe_test_connect_accounts account set
    details_submitted = p_details_submitted,
    payouts_enabled = p_payouts_enabled,
    transfers_active = p_transfers_active,
    currently_due_count = p_currently_due_count::smallint,
    last_checked_at = pg_catalog.now(),
    updated_at = pg_catalog.now()
  where account.creator_user_id = p_creator_user_id
    and account.stripe_account_id = p_stripe_account_id;
  return found;
end;
$$;
revoke all on function public.update_creator_stripe_test_connect_status(
  uuid, text, boolean, boolean, boolean, integer
) from public, anon, authenticated;
grant execute on function public.update_creator_stripe_test_connect_status(
  uuid, text, boolean, boolean, boolean, integer
) to service_role;

create function public.get_my_creator_stripe_test_connect_status()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_user_id uuid := auth.uid();
  v_account cosign_private.creator_stripe_test_connect_accounts%rowtype;
  v_state text := 'not_started';
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_user_id and profile.kind = 'creator'
  ) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  select * into v_account
  from cosign_private.creator_stripe_test_connect_accounts account
  where account.creator_user_id = v_user_id;

  if v_account.id is not null then
    if v_account.stripe_account_id is null then
      v_state := 'setup_started';
    elsif v_account.payouts_enabled and v_account.transfers_active
        and v_account.currently_due_count = 0 then
      v_state := 'verified';
    elsif v_account.details_submitted and v_account.currently_due_count = 0 then
      v_state := 'under_review';
    elsif v_account.details_submitted or v_account.currently_due_count > 0 then
      v_state := 'action_required';
    else
      v_state := 'setup_started';
    end if;
  end if;

  return pg_catalog.jsonb_build_object(
    'state', v_state,
    'details_submitted', coalesce(v_account.details_submitted, false),
    'payouts_enabled', coalesce(v_account.payouts_enabled, false),
    'transfers_active', coalesce(v_account.transfers_active, false),
    'currently_due_count', coalesce(v_account.currently_due_count, 0),
    'last_checked_at', v_account.last_checked_at
  );
end;
$$;
revoke all on function public.get_my_creator_stripe_test_connect_status()
  from public, anon;
grant execute on function public.get_my_creator_stripe_test_connect_status()
  to authenticated;

comment on table cosign_private.creator_stripe_test_connect_accounts is
  'Staging/Test-mode Creator Express account references and coarse payout-verification status only; never raw identity, tax, bank, or document data.';

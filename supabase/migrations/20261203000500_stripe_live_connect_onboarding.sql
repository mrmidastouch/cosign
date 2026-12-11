-- Creator-only live Express setup. Stripe holds identity, tax, and bank data.
-- Account references, coarse status, and hashed callback states stay private.

begin;

create table cosign_private.creator_stripe_live_connect_accounts (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  creator_user_id uuid unique references auth.users(id) on delete set null,
  stripe_account_id text unique check (stripe_account_id is null or stripe_account_id ~ '^acct_[A-Za-z0-9]+$'),
  creation_idempotency_key text not null unique check (creation_idempotency_key ~ '^cosign_live_connect_[0-9a-f-]{36}$'),
  creation_started_at timestamptz not null default pg_catalog.clock_timestamp(),
  details_submitted boolean not null default false,
  payouts_enabled boolean not null default false,
  transfers_active boolean not null default false,
  currently_due_count smallint not null default 0 check (currently_due_count between 0 and 500),
  review_pending boolean not null default false,
  restricted boolean not null default false,
  last_checked_at timestamptz
);

create table cosign_private.creator_stripe_live_connect_handoffs (
  connect_account_id uuid primary key references cosign_private.creator_stripe_live_connect_accounts(id) on delete cascade,
  handoff_id uuid not null unique,
  refresh_token_sha256 bytea not null unique check (octet_length(refresh_token_sha256) = 32),
  return_token_sha256 bytea not null unique check (octet_length(return_token_sha256) = 32),
  expires_at timestamptz not null,
  completed_at timestamptz
);

alter table cosign_private.creator_stripe_live_connect_accounts enable row level security;
alter table cosign_private.creator_stripe_live_connect_handoffs enable row level security;
revoke all on cosign_private.creator_stripe_live_connect_accounts,
  cosign_private.creator_stripe_live_connect_handoffs from public, anon, authenticated, service_role;

-- The unique index, rather than a cross-table snapshot check, arbitrates
-- simultaneous binds even when the caller uses repeatable-read isolation.
create table cosign_private.stripe_connect_account_modes (
  stripe_account_id text primary key check (stripe_account_id ~ '^acct_[A-Za-z0-9]+$'),
  mode text not null check (mode in ('test', 'live'))
);
alter table cosign_private.stripe_connect_account_modes enable row level security;
revoke all on cosign_private.stripe_connect_account_modes from public, anon, authenticated, service_role;
lock table cosign_private.creator_stripe_test_connect_accounts in share row exclusive mode;
insert into cosign_private.stripe_connect_account_modes (stripe_account_id, mode)
  select stripe_account_id, 'test' from cosign_private.creator_stripe_test_connect_accounts where stripe_account_id is not null
  union all
  select stripe_account_id, 'live' from cosign_private.creator_stripe_live_connect_accounts where stripe_account_id is not null;

create function cosign_private.guard_stripe_connect_account_mode()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_mode text := case tg_table_name when 'creator_stripe_live_connect_accounts' then 'live' else 'test' end;
begin
  if new.stripe_account_id is null then return new; end if;
  insert into cosign_private.stripe_connect_account_modes as registered (stripe_account_id, mode)
    values (new.stripe_account_id, v_mode)
    on conflict (stripe_account_id) do update set mode = excluded.mode where registered.mode = excluded.mode;
  if not found then raise exception 'stripe_connect_account_conflict' using errcode = '23505'; end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_stripe_connect_account_mode() from public, anon, authenticated, service_role;
create trigger creator_stripe_connect_live_mode_guard before insert or update of stripe_account_id
  on cosign_private.creator_stripe_live_connect_accounts
  for each row execute function cosign_private.guard_stripe_connect_account_mode();
create trigger creator_stripe_connect_test_mode_guard before insert or update of stripe_account_id
  on cosign_private.creator_stripe_test_connect_accounts
  for each row execute function cosign_private.guard_stripe_connect_account_mode();

create function cosign_private.require_creator_stripe_live_connect_service_role()
returns void language plpgsql set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'stripe_live_connect_service_role_required' using errcode = '42501';
  end if;
end;
$$;
revoke all on function cosign_private.require_creator_stripe_live_connect_service_role()
  from public, anon, authenticated, service_role;

create function cosign_private.creator_stripe_live_connect_eligible(p_creator_user_id uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from public.creator_accounts creator
    where creator.user_id = p_creator_user_id and creator.onboarding_state = 'complete')
    and not exists (select 1 from cosign_private.account_deletion_requests request
      where request.owner_user_id = p_creator_user_id
        and request.status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing'));
$$;
revoke all on function cosign_private.creator_stripe_live_connect_eligible(uuid)
  from public, anon, authenticated, service_role;

create function public.begin_creator_stripe_live_connect_setup(p_creator_user_id uuid)
returns table (stripe_account_id text, idempotency_key text, should_create boolean, creation_started_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if not cosign_private.creator_stripe_live_connect_eligible(p_creator_user_id) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  insert into cosign_private.creator_stripe_live_connect_accounts (creator_user_id, creation_idempotency_key)
    values (p_creator_user_id, 'cosign_live_connect_' || pg_catalog.gen_random_uuid()::text)
    on conflict (creator_user_id) do nothing;
  select * into strict v_account from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = p_creator_user_id for update;
  if v_account.stripe_account_id is null
      and v_account.creation_started_at <= pg_catalog.clock_timestamp() - interval '20 hours' then
    raise exception 'stripe_connect_needs_reconciliation' using errcode = '55000';
  end if;

  return query select v_account.stripe_account_id, v_account.creation_idempotency_key,
    v_account.stripe_account_id is null, v_account.creation_started_at;
end;
$$;
revoke all on function public.begin_creator_stripe_live_connect_setup(uuid) from public, anon, authenticated;
grant execute on function public.begin_creator_stripe_live_connect_setup(uuid) to service_role;

create function public.bind_creator_stripe_live_connect_account(
  p_creator_user_id uuid, p_stripe_account_id text, p_idempotency_key text
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_creator_user_id is null or p_stripe_account_id is null or p_stripe_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_idempotency_key is null or p_idempotency_key !~ '^cosign_live_connect_[0-9a-f-]{36}$' then
    raise exception 'invalid_stripe_connect_account' using errcode = '22023';
  end if;

  select * into v_account from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = p_creator_user_id for update;
  if not found or v_account.creation_idempotency_key <> p_idempotency_key
      or (v_account.stripe_account_id is not null and v_account.stripe_account_id <> p_stripe_account_id) then
    raise exception 'stripe_connect_account_conflict' using errcode = '23505';
  end if;
  if v_account.stripe_account_id is null then
    update cosign_private.creator_stripe_live_connect_accounts account
      set stripe_account_id = p_stripe_account_id where account.id = v_account.id;
  end if;
  return true;
end;
$$;
revoke all on function public.bind_creator_stripe_live_connect_account(uuid, text, text) from public, anon, authenticated;
grant execute on function public.bind_creator_stripe_live_connect_account(uuid, text, text) to service_role;

create function public.get_creator_stripe_live_connect_material(p_creator_user_id uuid)
returns table (stripe_account_id text, idempotency_key text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if not cosign_private.creator_stripe_live_connect_eligible(p_creator_user_id) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;
  return query select account.stripe_account_id, account.creation_idempotency_key
    from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = p_creator_user_id and account.stripe_account_id is not null;
end;
$$;
revoke all on function public.get_creator_stripe_live_connect_material(uuid) from public, anon, authenticated;
grant execute on function public.get_creator_stripe_live_connect_material(uuid) to service_role;

create function public.update_creator_stripe_live_connect_status(
  p_creator_user_id uuid, p_stripe_account_id text, p_details_submitted boolean,
  p_payouts_enabled boolean, p_transfers_active boolean, p_currently_due_count integer,
  p_review_pending boolean, p_restricted boolean, p_checked_at timestamptz
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_creator_user_id is null or p_stripe_account_id is null or p_stripe_account_id !~ '^acct_[A-Za-z0-9]+$'
      or p_details_submitted is null or p_payouts_enabled is null or p_transfers_active is null
      or p_currently_due_count is null or p_currently_due_count not between 0 and 500
      or p_review_pending is null or p_restricted is null
      or p_checked_at is null or not pg_catalog.isfinite(p_checked_at)
      or p_checked_at < v_now - interval '5 minutes' or p_checked_at > v_now + interval '10 seconds' then
    raise exception 'invalid_stripe_connect_status' using errcode = '22023';
  end if;
  if not cosign_private.creator_stripe_live_connect_eligible(p_creator_user_id) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  -- The timestamp is the start of the provider read. A slower read cannot
  -- overwrite a newer observation of a restriction or changed payout status.
  update cosign_private.creator_stripe_live_connect_accounts account set
    details_submitted = p_details_submitted, payouts_enabled = p_payouts_enabled,
    transfers_active = p_transfers_active, currently_due_count = p_currently_due_count,
    review_pending = p_review_pending, restricted = p_restricted, last_checked_at = p_checked_at
  where account.creator_user_id = p_creator_user_id and account.stripe_account_id = p_stripe_account_id
    and (account.last_checked_at is null or account.last_checked_at < p_checked_at);
  return found;
end;
$$;
revoke all on function public.update_creator_stripe_live_connect_status(
  uuid, text, boolean, boolean, boolean, integer, boolean, boolean, timestamptz
) from public, anon, authenticated;
grant execute on function public.update_creator_stripe_live_connect_status(
  uuid, text, boolean, boolean, boolean, integer, boolean, boolean, timestamptz
) to service_role;

create function public.get_my_creator_stripe_live_connect_status()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
  v_state text := 'not_started';
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if not cosign_private.creator_stripe_live_connect_eligible(v_actor) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;
  select * into v_account from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = v_actor;
  if found then
    v_state := case
      when v_account.stripe_account_id is null or v_account.last_checked_at is null then 'setup_started'
      when v_account.details_submitted and v_account.payouts_enabled and v_account.transfers_active
        and v_account.currently_due_count = 0 and not v_account.review_pending and not v_account.restricted then 'verified'
      when v_account.currently_due_count > 0 or (v_account.restricted and not v_account.review_pending) then 'action_required'
      when v_account.review_pending or v_account.details_submitted then 'under_review'
      else 'setup_started'
    end;
  end if;

  return pg_catalog.jsonb_build_object(
    'state', v_state, 'details_submitted', coalesce(v_account.details_submitted, false),
    'payouts_enabled', coalesce(v_account.payouts_enabled, false),
    'transfers_active', coalesce(v_account.transfers_active, false),
    'currently_due_count', coalesce(v_account.currently_due_count, 0),
    'last_checked_at', v_account.last_checked_at
  );
end;
$$;
revoke all on function public.get_my_creator_stripe_live_connect_status() from public, anon, service_role;
grant execute on function public.get_my_creator_stripe_live_connect_status() to authenticated;

create function public.begin_creator_stripe_live_connect_handoff(p_creator_user_id uuid, p_stripe_account_id text)
returns table (handoff_id uuid, refresh_token uuid, return_token uuid, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  v_account_id uuid;
  v_handoff_id uuid := pg_catalog.gen_random_uuid();
  v_refresh_token uuid := pg_catalog.gen_random_uuid();
  v_return_token uuid := pg_catalog.gen_random_uuid();
  v_expires_at timestamptz := pg_catalog.clock_timestamp() + interval '30 minutes';
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if not cosign_private.creator_stripe_live_connect_eligible(p_creator_user_id) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;
  select account.id into v_account_id from cosign_private.creator_stripe_live_connect_accounts account
    where account.creator_user_id = p_creator_user_id and account.stripe_account_id = p_stripe_account_id;
  if v_account_id is null then raise exception 'stripe_connect_account_conflict' using errcode = '55000'; end if;

  insert into cosign_private.creator_stripe_live_connect_handoffs (
    connect_account_id, handoff_id, refresh_token_sha256, return_token_sha256, expires_at
  ) values (
    v_account_id, v_handoff_id, pg_catalog.sha256(pg_catalog.convert_to(v_refresh_token::text, 'UTF8')),
    pg_catalog.sha256(pg_catalog.convert_to(v_return_token::text, 'UTF8')), v_expires_at
  ) on conflict (connect_account_id) do update set
    handoff_id = excluded.handoff_id, refresh_token_sha256 = excluded.refresh_token_sha256,
    return_token_sha256 = excluded.return_token_sha256, expires_at = excluded.expires_at, completed_at = null;
  return query select v_handoff_id, v_refresh_token, v_return_token, v_expires_at;
end;
$$;
revoke all on function public.begin_creator_stripe_live_connect_handoff(uuid, text) from public, anon, authenticated;
grant execute on function public.begin_creator_stripe_live_connect_handoff(uuid, text) to service_role;

create function public.consume_creator_stripe_live_connect_handoff(p_token uuid, p_purpose text)
returns table (
  creator_user_id uuid, stripe_account_id text, idempotency_key text,
  handoff_id uuid, refresh_token uuid, return_token uuid, expires_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_hash bytea;
  v_handoff cosign_private.creator_stripe_live_connect_handoffs%rowtype;
  v_account cosign_private.creator_stripe_live_connect_accounts%rowtype;
  v_refresh_token uuid;
  v_return_token uuid;
begin
  perform cosign_private.require_creator_stripe_live_connect_service_role();
  if p_token is null or p_purpose is null or p_purpose not in ('refresh', 'return') then return; end if;
  v_hash := pg_catalog.sha256(pg_catalog.convert_to(p_token::text, 'UTF8'));

  select * into v_handoff from cosign_private.creator_stripe_live_connect_handoffs handoff
    where ((p_purpose = 'refresh' and handoff.refresh_token_sha256 = v_hash)
      or (p_purpose = 'return' and handoff.return_token_sha256 = v_hash))
      and handoff.completed_at is null for update;
  if not found or v_handoff.expires_at <= pg_catalog.clock_timestamp() then return; end if;
  select * into strict v_account from cosign_private.creator_stripe_live_connect_accounts account
    where account.id = v_handoff.connect_account_id;
  if v_account.stripe_account_id is null or not cosign_private.creator_stripe_live_connect_eligible(v_account.creator_user_id) then
    return;
  end if;

  if p_purpose = 'refresh' then
    v_refresh_token := pg_catalog.gen_random_uuid();
    v_return_token := pg_catalog.gen_random_uuid();
    update cosign_private.creator_stripe_live_connect_handoffs handoff set
      refresh_token_sha256 = pg_catalog.sha256(pg_catalog.convert_to(v_refresh_token::text, 'UTF8')),
      return_token_sha256 = pg_catalog.sha256(pg_catalog.convert_to(v_return_token::text, 'UTF8'))
    where handoff.connect_account_id = v_account.id;
  else
    update cosign_private.creator_stripe_live_connect_handoffs handoff
      set completed_at = pg_catalog.clock_timestamp() where handoff.connect_account_id = v_account.id;
  end if;

  return query select v_account.creator_user_id, v_account.stripe_account_id, v_account.creation_idempotency_key,
    v_handoff.handoff_id, v_refresh_token, v_return_token, v_handoff.expires_at;
end;
$$;
revoke all on function public.consume_creator_stripe_live_connect_handoff(uuid, text) from public, anon, authenticated;
grant execute on function public.consume_creator_stripe_live_connect_handoff(uuid, text) to service_role;

commit;

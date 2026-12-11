-- Build the referral dashboard and internal claim ledger. This is a source
-- implementation only: the program remains disabled until an operator sets a
-- launch date and refund/dispute window. This migration never moves money.

-- Account erasure may anonymize the two user references while retaining an
-- immutable attribution snapshot. Other attribution fields stay locked.
create or replace function cosign_private.guard_referral_attribution()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then return old; end if;
  if new.id is distinct from old.id
      or new.referral_code is distinct from old.referral_code
      or new.attributed_at is distinct from old.attributed_at
      or (new.referrer_user_id is distinct from old.referrer_user_id
        and new.referrer_user_id is not null)
      or (new.referred_user_id is distinct from old.referred_user_id
        and new.referred_user_id is not null)
      or (old.qualified_at is not null and new.qualified_at is distinct from old.qualified_at) then
    raise exception 'referral_attribution_is_locked' using errcode = '55000';
  end if;
  return new;
end;
$$;

create table cosign_private.referral_rewards (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  receiver_user_id uuid references auth.users(id) on delete set null,
  attribution_id uuid references cosign_private.referral_attributions(id) on delete set null,
  deal_id uuid references public.deals(id) on delete restrict,
  idempotency_key text not null unique check (
    idempotency_key = pg_catalog.btrim(idempotency_key)
    and pg_catalog.char_length(idempotency_key) between 8 and 200
  ),
  reward_type text not null check (reward_type in (
    'transaction_commission', 'creator_earnings_100',
    'creator_earnings_1000', 'creator_earnings_5000',
    'brand_first_paid_campaign', 'brand_creator_payouts_10000',
    'creator_subscription_share', 'brand_subscription_share',
    'subscription_month_6', 'subscription_month_12'
  )),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  status text not null default 'pending'
    check (status in ('pending', 'available', 'claimed', 'reversed')),
  eligible_at timestamptz not null,
  created_at timestamptz not null default pg_catalog.now(),
  available_at timestamptz,
  claimed_at timestamptz,
  reversed_at timestamptz,
  check ((status in ('pending', 'reversed') and claimed_at is null)
    or (status = 'available' and available_at is not null and claimed_at is null)
    or (status = 'claimed' and available_at is not null and claimed_at is not null)),
  check ((status = 'reversed') = (reversed_at is not null))
);
create index referral_rewards_owner_status_idx
  on cosign_private.referral_rewards (receiver_user_id, currency_code, status, eligible_at);
create index referral_rewards_deal_idx
  on cosign_private.referral_rewards (deal_id, created_at desc);
alter table cosign_private.referral_rewards enable row level security;
revoke all on cosign_private.referral_rewards from public, anon, authenticated;

create table cosign_private.referral_claims (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  request_id uuid not null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  created_at timestamptz not null default pg_catalog.now(),
  unique (user_id, request_id)
);
create index referral_claims_owner_idx
  on cosign_private.referral_claims (user_id, created_at desc);
alter table cosign_private.referral_claims enable row level security;
revoke all on cosign_private.referral_claims from public, anon, authenticated;

-- A claim is an internal balance credit. This ledger is the shared monetary
-- balance source that later payment and withdrawal entries can use; it never
-- initiates a processor transfer by itself.
create table cosign_private.creator_wallet_ledger_entries (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  owner_user_id uuid references auth.users(id) on delete set null,
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  amount_minor bigint not null check (
    amount_minor <> 0 and amount_minor between -9007199254740991 and 9007199254740991
  ),
  entry_type text not null check (entry_type in (
    'referral_claim', 'referral_reversal', 'creator_payment',
    'creator_withdrawal', 'adjustment'
  )),
  source_key text not null unique check (
    source_key = pg_catalog.btrim(source_key)
    and pg_catalog.char_length(source_key) between 8 and 200
  ),
  referral_claim_id uuid references cosign_private.referral_claims(id) on delete restrict,
  deal_id uuid references public.deals(id) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  check ((entry_type in ('referral_claim', 'referral_reversal')) = (referral_claim_id is not null))
);
create index creator_wallet_ledger_owner_idx
  on cosign_private.creator_wallet_ledger_entries (owner_user_id, currency_code, created_at desc);
alter table cosign_private.creator_wallet_ledger_entries enable row level security;
revoke all on cosign_private.creator_wallet_ledger_entries from public, anon, authenticated;

create function cosign_private.guard_creator_wallet_ledger_entry()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_ledger_is_immutable' using errcode = '55000';
  end if;
  if new.id is distinct from old.id
      or (new.owner_user_id is distinct from old.owner_user_id and new.owner_user_id is not null)
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.entry_type is distinct from old.entry_type
      or new.source_key is distinct from old.source_key
      or new.referral_claim_id is distinct from old.referral_claim_id
      or new.deal_id is distinct from old.deal_id
      or new.created_at is distinct from old.created_at then
    raise exception 'creator_wallet_ledger_is_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_ledger_entry() from public, anon, authenticated;
create trigger creator_wallet_ledger_entries_immutable
  before update or delete on cosign_private.creator_wallet_ledger_entries
  for each row execute function cosign_private.guard_creator_wallet_ledger_entry();

create table cosign_private.referral_claim_items (
  claim_id uuid not null references cosign_private.referral_claims(id) on delete restrict,
  reward_id uuid not null references cosign_private.referral_rewards(id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0),
  primary key (claim_id, reward_id),
  unique (reward_id)
);
alter table cosign_private.referral_claim_items enable row level security;
revoke all on cosign_private.referral_claim_items from public, anon, authenticated;

create function cosign_private.ensure_referral_code_for_user(p_user_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text;
begin
  if p_user_id is null or not exists (select 1 from auth.users account where account.id = p_user_id) then
    raise exception 'referral_account_unavailable' using errcode = '22023';
  end if;
  select code.code into v_code from cosign_private.referral_codes code
    where code.owner_user_id = p_user_id;
  if v_code is not null then return v_code; end if;
  loop
    v_code := pg_catalog.substr(
      pg_catalog.upper(pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '')),
      1, 10
    );
    insert into cosign_private.referral_codes(owner_user_id, code)
    values (p_user_id, v_code) on conflict do nothing;
    select code.code into v_code from cosign_private.referral_codes code
      where code.owner_user_id = p_user_id;
    exit when v_code is not null;
  end loop;
  return v_code;
end;
$$;
revoke all on function cosign_private.ensure_referral_code_for_user(uuid)
  from public, anon, authenticated;

create function cosign_private.create_referral_code_for_role_profile()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform cosign_private.ensure_referral_code_for_user(new.owner_user_id);
  return new;
end;
$$;
revoke all on function cosign_private.create_referral_code_for_role_profile()
  from public, anon, authenticated;
create trigger referral_role_profile_code_after_create
  after insert on public.profiles
  for each row execute function cosign_private.create_referral_code_for_role_profile();

create or replace function cosign_private.capture_referral_signup()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_code text := pg_catalog.upper(pg_catalog.btrim(
    coalesce(new.raw_user_meta_data ->> 'cosign_referral_code', '')
  ));
  v_referrer uuid;
  v_enabled boolean;
  v_launch_at timestamptz;
begin
  if v_code !~ '^[A-Z0-9]{10}$' then return new; end if;
  select configuration.program_enabled, configuration.launch_at
    into v_enabled, v_launch_at
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not coalesce(v_enabled, false) or v_launch_at is null
      or new.created_at < v_launch_at then return new; end if;
  select code.owner_user_id into v_referrer
  from cosign_private.referral_codes code
  where code.code = v_code and code.disabled_at is null
    and code.owner_user_id <> new.id
    and exists (
      select 1 from public.profiles profile
      where profile.owner_user_id = code.owner_user_id and profile.kind in ('creator', 'brand')
    )
    and (new.email is null or not exists (
      select 1 from auth.users account
      where account.id = code.owner_user_id
        and pg_catalog.lower(account.email) = pg_catalog.lower(new.email)
    ));
  if v_referrer is null then return new; end if;
  insert into cosign_private.referral_attributions(
    referrer_user_id, referred_user_id, referral_code
  ) values (v_referrer, new.id, v_code)
  on conflict (referred_user_id) do nothing;
  return new;
end;
$$;

create function public.ensure_referral_code()
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_user_id and profile.kind in ('creator', 'brand')
  ) then
    raise exception 'referral_profile_required' using errcode = '42501';
  end if;
  return cosign_private.ensure_referral_code_for_user(v_user_id);
end;
$$;
revoke all on function public.ensure_referral_code() from public, anon;
grant execute on function public.ensure_referral_code() to authenticated;

-- OAuth callback attribution is allowed only for a newly created, verified
-- account. Email signup attribution is captured directly from signup metadata.
create function public.attribute_referral_from_signup(p_code text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_referrer_id uuid;
  v_launch_at timestamptz;
  v_enabled boolean;
  v_user_created_at timestamptz;
  v_verified_at timestamptz;
  v_email text;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_code is null or pg_catalog.upper(pg_catalog.btrim(p_code)) !~ '^[A-Z0-9]{10}$' then
    return false;
  end if;
  select configuration.program_enabled, configuration.launch_at
    into v_enabled, v_launch_at
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not coalesce(v_enabled, false) or v_launch_at is null then return false; end if;
  select account.created_at, account.email_confirmed_at, account.email
    into v_user_created_at, v_verified_at, v_email
  from auth.users account where account.id = v_user_id;
  if v_user_created_at is null or v_verified_at is null
      or v_user_created_at < v_launch_at
      or v_user_created_at < pg_catalog.now() - interval '7 days' then
    return false;
  end if;
  select code.owner_user_id into v_referrer_id
  from cosign_private.referral_codes code
  join auth.users account on account.id = code.owner_user_id
  where code.code = pg_catalog.upper(pg_catalog.btrim(p_code))
    and code.disabled_at is null
    and code.owner_user_id <> v_user_id
    and exists (
      select 1 from public.profiles profile
      where profile.owner_user_id = code.owner_user_id and profile.kind in ('creator', 'brand')
    )
    and (v_email is null or account.email is null
      or pg_catalog.lower(account.email) <> pg_catalog.lower(v_email));
  if v_referrer_id is null then return false; end if;
  insert into cosign_private.referral_attributions(
    referrer_user_id, referred_user_id, referral_code
  ) values (v_referrer_id, v_user_id, pg_catalog.upper(pg_catalog.btrim(p_code)))
  on conflict (referred_user_id) do nothing;
  return found;
end;
$$;
revoke all on function public.attribute_referral_from_signup(text) from public, anon;
grant execute on function public.attribute_referral_from_signup(text) to authenticated;

create function cosign_private.release_eligible_referral_rewards(p_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_user_id is null then return; end if;
  update cosign_private.referral_rewards reward
    set status = 'available', available_at = pg_catalog.now()
    where reward.receiver_user_id = p_user_id
      and reward.status = 'pending'
      and reward.eligible_at <= pg_catalog.now();
end;
$$;
revoke all on function cosign_private.release_eligible_referral_rewards(uuid)
  from public, anon, authenticated;

create function public.get_referral_dashboard()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_code text;
  v_config record;
  v_summary jsonb;
  v_recent jsonb;
  v_referrals jsonb;
  v_referral_access_enabled boolean;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_user_id and profile.kind in ('creator', 'brand')
  ) then
    raise exception 'referral_profile_required' using errcode = '42501';
  end if;
  v_code := public.ensure_referral_code();
  select exists (
    select 1 from cosign_private.referral_codes code
    where code.owner_user_id = v_user_id and code.disabled_at is null
  ) into v_referral_access_enabled;
  perform cosign_private.release_eligible_referral_rewards(v_user_id);
  select configuration.program_enabled, configuration.launch_at,
      configuration.refund_dispute_window_days,
      configuration.subscription_rewards_enabled
    into v_config
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  select pg_catalog.jsonb_build_object(
      'signups', (select pg_catalog.count(*) from cosign_private.referral_attributions attribution
        where attribution.referrer_user_id = v_user_id),
      'qualified', (select pg_catalog.count(*) from cosign_private.referral_attributions attribution
        where attribution.referrer_user_id = v_user_id and attribution.qualified_at is not null),
      'pending', coalesce((select pg_catalog.jsonb_object_agg(t.currency_code, t.amount_minor)
        from (select reward.currency_code, sum(reward.amount_minor)::bigint amount_minor
          from cosign_private.referral_rewards reward
          where reward.receiver_user_id = v_user_id and reward.status = 'pending'
          group by reward.currency_code) t), '{}'::jsonb),
      'available', coalesce((select pg_catalog.jsonb_object_agg(t.currency_code, t.amount_minor)
        from (select reward.currency_code, sum(reward.amount_minor)::bigint amount_minor
          from cosign_private.referral_rewards reward
          where reward.receiver_user_id = v_user_id and reward.status = 'available'
          group by reward.currency_code) t), '{}'::jsonb),
      'claimed', coalesce((select pg_catalog.jsonb_object_agg(t.currency_code, t.amount_minor)
        from (select entry.currency_code, sum(entry.amount_minor)::bigint amount_minor
          from cosign_private.creator_wallet_ledger_entries entry
          where entry.owner_user_id = v_user_id
            and entry.entry_type in ('referral_claim', 'referral_reversal')
          group by entry.currency_code having sum(entry.amount_minor) > 0) t), '{}'::jsonb),
      'balance', coalesce((select pg_catalog.jsonb_object_agg(t.currency_code, t.amount_minor)
        from (select entry.currency_code, sum(entry.amount_minor)::bigint amount_minor
          from cosign_private.creator_wallet_ledger_entries entry
          where entry.owner_user_id = v_user_id
          group by entry.currency_code having sum(entry.amount_minor) <> 0) t), '{}'::jsonb)
    ) into v_summary;
  select coalesce(pg_catalog.jsonb_agg(row_data.value order by row_data.created_at desc), '[]'::jsonb)
    into v_recent
  from (
    select reward.created_at,
      pg_catalog.jsonb_build_object(
        'id', reward.id, 'type', reward.reward_type, 'currency', reward.currency_code,
        'amount_minor', reward.amount_minor, 'status', reward.status,
        'eligible_at', reward.eligible_at, 'created_at', reward.created_at
      ) as value
    from cosign_private.referral_rewards reward
    where reward.receiver_user_id = v_user_id
    order by reward.created_at desc limit 30
  ) row_data;
  select coalesce(pg_catalog.jsonb_agg(row_data.value order by row_data.attributed_at desc), '[]'::jsonb)
    into v_referrals
  from (
    select attribution.attributed_at,
      pg_catalog.jsonb_build_object(
        'id', attribution.id,
        'display_name', coalesce(profile.display_name, 'New Cosign member'),
        'role', profile.kind,
        'status', case when attribution.qualified_at is null then 'signed_up' else 'qualified' end,
        'attributed_at', attribution.attributed_at,
        'qualified_at', attribution.qualified_at
      ) as value
    from cosign_private.referral_attributions attribution
    left join lateral (
      select candidate.display_name, candidate.kind
      from public.profiles candidate
      where candidate.owner_user_id = attribution.referred_user_id
      order by candidate.created_at desc
      limit 1
    ) profile on true
    where attribution.referrer_user_id = v_user_id
      and attribution.referred_user_id is not null
    order by attribution.attributed_at desc limit 50
  ) row_data;
  return pg_catalog.jsonb_build_object(
    'code', v_code,
    'program_enabled', coalesce(v_config.program_enabled, false)
      and v_config.launch_at <= pg_catalog.now()
      and v_config.refund_dispute_window_days is not null,
    'referral_access_enabled', v_referral_access_enabled
      and coalesce(v_config.program_enabled, false)
      and v_config.launch_at <= pg_catalog.now()
      and v_config.refund_dispute_window_days is not null,
    'launch_at', v_config.launch_at,
    'refund_dispute_window_days', v_config.refund_dispute_window_days,
    'subscription_rewards_enabled', coalesce(v_config.subscription_rewards_enabled, false),
    'summary', coalesce(v_summary, '{}'::jsonb),
    'rewards', coalesce(v_recent, '[]'::jsonb),
    'referrals', coalesce(v_referrals, '[]'::jsonb)
  );
end;
$$;
revoke all on function public.get_referral_dashboard() from public, anon;
grant execute on function public.get_referral_dashboard() to authenticated;

create function public.claim_referral_rewards(p_request_id uuid, p_currency_code text)
returns table (claim_id uuid, amount_minor bigint, currency_code text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_enabled boolean;
  v_launch_at timestamptz;
  v_window integer;
  v_claim_id uuid;
  v_amount bigint;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_user_id and profile.kind in ('creator', 'brand')
  ) then
    raise exception 'referral_profile_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_currency_code is null
      or p_currency_code !~ '^[A-Z]{3}$' then
    raise exception 'invalid_referral_claim_request' using errcode = '22023';
  end if;
  -- Serialize claims for one account so two devices cannot claim the same
  -- reward rows at once. This lock is held only through this transaction.
  perform 1 from auth.users account where account.id = v_user_id for update;
  select claim.id, claim.amount_minor into v_claim_id, v_amount
    from cosign_private.referral_claims claim
    where claim.user_id = v_user_id and claim.request_id = p_request_id;
  if v_claim_id is not null then
    if not exists (
      select 1 from cosign_private.referral_claims claim
      where claim.id = v_claim_id and claim.currency_code = p_currency_code
    ) then
      raise exception 'referral_claim_request_reused' using errcode = '22023';
    end if;
    return query select v_claim_id, v_amount, p_currency_code;
    return;
  end if;
  select configuration.program_enabled, configuration.launch_at,
      configuration.refund_dispute_window_days
    into v_enabled, v_launch_at, v_window
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not coalesce(v_enabled, false) or v_launch_at is null
      or v_launch_at > pg_catalog.now() or v_window is null then
    raise exception 'referral_program_not_available' using errcode = '55000';
  end if;
  if not exists (
    select 1 from cosign_private.referral_codes code
    where code.owner_user_id = v_user_id and code.disabled_at is null
  ) then
    raise exception 'referral_access_disabled' using errcode = '42501';
  end if;
  perform 1 from cosign_private.referral_rewards reward
    where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
      and reward.status in ('pending', 'available')
    for update;
  perform cosign_private.release_eligible_referral_rewards(v_user_id);
  select coalesce(sum(reward.amount_minor), 0)::bigint into v_amount
    from cosign_private.referral_rewards reward
    where reward.receiver_user_id = v_user_id
      and reward.currency_code = p_currency_code and reward.status = 'available';
  if v_amount <= 0 then
    raise exception 'no_referral_rewards_available' using errcode = '55000';
  end if;
  insert into cosign_private.referral_claims(user_id, request_id, currency_code, amount_minor)
    values (v_user_id, p_request_id, p_currency_code, v_amount)
    returning id into v_claim_id;
  insert into cosign_private.referral_claim_items(claim_id, reward_id, amount_minor)
    select v_claim_id, reward.id, reward.amount_minor
    from cosign_private.referral_rewards reward
    where reward.receiver_user_id = v_user_id
      and reward.currency_code = p_currency_code and reward.status = 'available';
  update cosign_private.referral_rewards reward
    set status = 'claimed', claimed_at = pg_catalog.now()
    where reward.receiver_user_id = v_user_id
      and reward.currency_code = p_currency_code and reward.status = 'available';
  insert into cosign_private.creator_wallet_ledger_entries(
    owner_user_id, currency_code, amount_minor, entry_type, source_key, referral_claim_id
  ) values (
    v_user_id, p_currency_code, v_amount, 'referral_claim',
    'referral-claim:' || v_claim_id::text, v_claim_id
  ) on conflict (source_key) do nothing;
  return query select v_claim_id, v_amount, p_currency_code;
end;
$$;
revoke all on function public.claim_referral_rewards(uuid, text) from public, anon;
grant execute on function public.claim_referral_rewards(uuid, text) to authenticated;

-- Referral work only accrues after verified settlement, completed work, and a
-- configured refund window. Only server-confirmed, non-test provider events
-- can create commission rows. Payout/withdrawal is intentionally not here.
create function cosign_private.refresh_referral_reward_for_deal(p_deal_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_program_enabled boolean;
  v_launch_at timestamptz;
  v_window integer;
  v_deal public.deals%rowtype;
  v_payment public.deal_payment_obligations%rowtype;
  v_event cosign_private.deal_payment_events%rowtype;
  v_creator_attribution cosign_private.referral_attributions%rowtype;
  v_brand_attribution cosign_private.referral_attributions%rowtype;
  v_brand_user_id uuid;
  v_creator_reward bigint;
  v_creator_earnings_usd bigint;
  v_brand_payouts_usd bigint;
  v_brand_paid_deals bigint;
  v_eligible_at timestamptz;
begin
  select configuration.program_enabled, configuration.launch_at,
      configuration.refund_dispute_window_days
    into v_program_enabled, v_launch_at, v_window
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not coalesce(v_program_enabled, false) or v_launch_at is null
      or v_launch_at > pg_catalog.now() or v_window is null then return; end if;
  select deal.* into v_deal from public.deals deal where deal.id = p_deal_id;
  if not found or v_deal.stage <> 'completed' then return; end if;
  select payment.* into v_payment from public.deal_payment_obligations payment
    where payment.deal_id = v_deal.id and payment.funding_status = 'cleared';
  if not found or v_payment.processor_funds_cleared_at is null then return; end if;
  select event.* into v_event from cosign_private.deal_payment_events event
    join cosign_private.deal_payment_provider_adapters adapter
      on adapter.provider_code = event.provider_code
  where event.obligation_id = v_payment.id and event.event_type = 'funds_cleared'
    and adapter.verified_events_enabled
    and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
  order by event.recorded_at desc limit 1;
  if not found or v_event.amount_minor is distinct from v_payment.amount_minor
      or v_event.currency_code is distinct from v_payment.currency_code
      or v_event.occurred_at < v_launch_at then return; end if;
  v_eligible_at := greatest(v_deal.updated_at, v_payment.processor_funds_cleared_at)
    + pg_catalog.make_interval(days => v_window);
  select attribution.* into v_creator_attribution
  from cosign_private.referral_attributions attribution
  join auth.users referred on referred.id = attribution.referred_user_id
  where referred.id = v_deal.creator_user_id
    and referred.email_confirmed_at is not null
    and attribution.referrer_user_id is not null
    and referred.created_at >= v_launch_at
    and pg_catalog.clock_timestamp() < referred.created_at + interval '12 months';
  if found then
    update cosign_private.referral_attributions attribution
      set qualified_at = coalesce(attribution.qualified_at, v_event.occurred_at)
      where attribution.id = v_creator_attribution.id;
    v_creator_reward := pg_catalog.floor(
      pg_catalog.floor(v_payment.amount_minor::numeric * 50 / 10000) * 25 / 100
    )::bigint;
    if v_creator_reward > 0 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (
        v_creator_attribution.referrer_user_id, v_creator_attribution.id,
        v_deal.id, 'deal:' || v_deal.id::text || ':creator-referral:' || v_creator_attribution.id::text,
        'transaction_commission', v_payment.currency_code, v_creator_reward, v_eligible_at
      ) on conflict (idempotency_key) do nothing;
    end if;

    -- Dollar milestones use only verified, completed USD payouts. The source
    -- events are provider-confirmed and non-test; no client-submitted totals
    -- or test-mode transfers can qualify.
    select coalesce(sum(payment.amount_minor), 0)::bigint
      into v_creator_earnings_usd
    from public.deals settled_deal
    join public.deal_payment_obligations payment
      on payment.deal_id = settled_deal.id
    where settled_deal.creator_user_id = v_deal.creator_user_id
      and settled_deal.stage = 'completed'
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events settled_event
        join cosign_private.deal_payment_provider_adapters adapter
          on adapter.provider_code = settled_event.provider_code
        where settled_event.obligation_id = payment.id
          and settled_event.event_type = 'funds_cleared'
          and adapter.verified_events_enabled
          and settled_event.provider_code !~* '(^|_)(test|sandbox)($|_)'
          and settled_event.amount_minor = payment.amount_minor
          and settled_event.currency_code = payment.currency_code
      );
    if v_creator_earnings_usd >= 10000 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (v_creator_attribution.referrer_user_id, v_creator_attribution.id,
        v_deal.id, 'creator-milestone:' || v_creator_attribution.id::text || ':100',
        'creator_earnings_100', 'USD', 500, v_eligible_at)
      on conflict (idempotency_key) do nothing;
    end if;
    if v_creator_earnings_usd >= 100000 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (v_creator_attribution.referrer_user_id, v_creator_attribution.id,
        v_deal.id, 'creator-milestone:' || v_creator_attribution.id::text || ':1000',
        'creator_earnings_1000', 'USD', 1000, v_eligible_at)
      on conflict (idempotency_key) do nothing;
    end if;
    if v_creator_earnings_usd >= 500000 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (v_creator_attribution.referrer_user_id, v_creator_attribution.id,
        v_deal.id, 'creator-milestone:' || v_creator_attribution.id::text || ':5000',
        'creator_earnings_5000', 'USD', 2500, v_eligible_at)
      on conflict (idempotency_key) do nothing;
    end if;
  end if;
  select workspace.created_by_user_id into v_brand_user_id
  from public.brand_workspaces workspace where workspace.id = v_deal.brand_workspace_id;
  select attribution.* into v_brand_attribution
  from cosign_private.referral_attributions attribution
  join auth.users referred on referred.id = attribution.referred_user_id
  where referred.id = v_brand_user_id
    and referred.email_confirmed_at is not null
    and attribution.referrer_user_id is not null
    and referred.created_at >= v_launch_at
    and pg_catalog.clock_timestamp() < referred.created_at + interval '12 months';
  if found then
    update cosign_private.referral_attributions attribution
      set qualified_at = coalesce(attribution.qualified_at, v_event.occurred_at)
      where attribution.id = v_brand_attribution.id;
    v_creator_reward := pg_catalog.floor(
      pg_catalog.floor(v_payment.amount_minor::numeric * 50 / 10000) * 25 / 100
    )::bigint;
    if v_creator_reward > 0 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (
        v_brand_attribution.referrer_user_id, v_brand_attribution.id,
        v_deal.id, 'deal:' || v_deal.id::text || ':brand-referral:' || v_brand_attribution.id::text,
        'transaction_commission', v_payment.currency_code, v_creator_reward, v_eligible_at
      ) on conflict (idempotency_key) do nothing;
    end if;

    select count(*)::bigint, coalesce(sum(payment.amount_minor), 0)::bigint
      into v_brand_paid_deals, v_brand_payouts_usd
    from public.deals settled_deal
    join public.deal_payment_obligations payment
      on payment.deal_id = settled_deal.id
    where settled_deal.brand_workspace_id = v_deal.brand_workspace_id
      and settled_deal.stage = 'completed'
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events settled_event
        join cosign_private.deal_payment_provider_adapters adapter
          on adapter.provider_code = settled_event.provider_code
        where settled_event.obligation_id = payment.id
          and settled_event.event_type = 'funds_cleared'
          and adapter.verified_events_enabled
          and settled_event.provider_code !~* '(^|_)(test|sandbox)($|_)'
          and settled_event.amount_minor = payment.amount_minor
          and settled_event.currency_code = payment.currency_code
      );
    if v_brand_paid_deals > 0 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (v_brand_attribution.referrer_user_id, v_brand_attribution.id,
        v_deal.id, 'brand-milestone:' || v_brand_attribution.id::text || ':first',
        'brand_first_paid_campaign', 'USD', 1000, v_eligible_at)
      on conflict (idempotency_key) do nothing;
    end if;
    if v_brand_payouts_usd >= 1000000 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (v_brand_attribution.referrer_user_id, v_brand_attribution.id,
        v_deal.id, 'brand-milestone:' || v_brand_attribution.id::text || ':10000',
        'brand_creator_payouts_10000', 'USD', 10000, v_eligible_at)
      on conflict (idempotency_key) do nothing;
    end if;
  end if;
end;
$$;
revoke all on function cosign_private.refresh_referral_reward_for_deal(uuid)
  from public, anon, authenticated;

create function cosign_private.refresh_referral_reward_for_deal_trigger()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_deal_id uuid;
begin
  if tg_table_name = 'deals' then
    v_deal_id := new.id;
  else
    select payment.deal_id into v_deal_id
    from public.deal_payment_obligations payment
    where payment.id = new.obligation_id;
  end if;
  if v_deal_id is not null then
    perform cosign_private.refresh_referral_reward_for_deal(v_deal_id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.refresh_referral_reward_for_deal_trigger()
  from public, anon, authenticated;
create trigger referral_reward_after_deal_completion
  after update of stage on public.deals
  for each row when (new.stage = 'completed')
  execute function cosign_private.refresh_referral_reward_for_deal_trigger();
create trigger referral_reward_after_payment_event
  after insert on cosign_private.deal_payment_events
  for each row when (new.event_type = 'funds_cleared')
  execute function cosign_private.refresh_referral_reward_for_deal_trigger();

-- Staff can disable referral access and void rewards that have not yet been
-- claimed. This is an audited safety action, not a payment reversal or a
-- claimed-balance clawback. Require the existing MFA-backed staff capability.
alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review',
    'support_tickets:review',
    'product_analytics:read',
    'account_deletion:review',
    'referral_program:review'
  ));

create table cosign_private.referral_staff_actions (
  request_id uuid primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  subject_user_id uuid references auth.users(id) on delete set null,
  action text not null check (action = 'disable_referrals'),
  reason text not null check (
    reason = pg_catalog.btrim(reason)
    and pg_catalog.char_length(reason) between 10 and 500
  ),
  voided_reward_count integer not null check (voided_reward_count >= 0),
  created_at timestamptz not null default pg_catalog.now(),
  unique (actor_user_id, request_id)
);
alter table cosign_private.referral_staff_actions enable row level security;
revoke all on cosign_private.referral_staff_actions from public, anon, authenticated;

create function public.disable_referral_access(
  p_subject_user_id uuid,
  p_request_id uuid,
  p_reason text
)
returns table (subject_user_id uuid, disabled boolean, voided_reward_count integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('referral_program:review');
  v_reason text := pg_catalog.btrim(coalesce(p_reason, ''));
  v_prior cosign_private.referral_staff_actions%rowtype;
  v_voided integer := 0;
begin
  if p_subject_user_id is null or p_request_id is null
      or pg_catalog.char_length(v_reason) < 10
      or pg_catalog.char_length(v_reason) > 500 then
    raise exception 'invalid_referral_staff_action' using errcode = '22023';
  end if;

  -- Serialize against claims on this subject so the same reward cannot be
  -- both claimed and voided by concurrent requests.
  perform 1 from auth.users account
    where account.id = p_subject_user_id for update;
  if not found then
    raise exception 'referral_subject_unavailable' using errcode = '55000';
  end if;

  select action.* into v_prior
  from cosign_private.referral_staff_actions action
  where action.request_id = p_request_id;
  if found then
    if v_prior.actor_user_id is distinct from v_actor
        or v_prior.subject_user_id is distinct from p_subject_user_id
        or v_prior.action is distinct from 'disable_referrals'
        or v_prior.reason is distinct from v_reason then
      raise exception 'referral_staff_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.subject_user_id, true, v_prior.voided_reward_count;
    return;
  end if;

  update cosign_private.referral_codes code
    set disabled_at = coalesce(code.disabled_at, pg_catalog.now())
    where code.owner_user_id = p_subject_user_id;
  if not found then
    raise exception 'referral_subject_unavailable' using errcode = '55000';
  end if;

  update cosign_private.referral_rewards reward
    set status = 'reversed', reversed_at = pg_catalog.now()
    where reward.receiver_user_id = p_subject_user_id
      and reward.status in ('pending', 'available');
  get diagnostics v_voided = row_count;

  insert into cosign_private.referral_staff_actions(
    actor_user_id, request_id, subject_user_id, action, reason, voided_reward_count
  ) values (
    v_actor, p_request_id, p_subject_user_id, 'disable_referrals', v_reason, v_voided
  );
  insert into public.audit_events(
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'referral_access_disabled', 'referral_account', p_subject_user_id,
    p_request_id,
    pg_catalog.jsonb_build_object('voided_unclaimed_rewards', v_voided)
  );
  return query select p_subject_user_id, true, v_voided;
end;
$$;
revoke all on function public.disable_referral_access(uuid, uuid, text) from public, anon;
grant execute on function public.disable_referral_access(uuid, uuid, text) to authenticated;
comment on function public.disable_referral_access(uuid, uuid, text) is
  'MFA-protected staff action that disables one referral code and voids only unclaimed rewards; it never debits a claimed balance or moves money.';


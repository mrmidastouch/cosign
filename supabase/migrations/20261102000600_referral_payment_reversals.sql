-- Provider-confirmed post-clear refunds and chargebacks reduce referral
-- earnings. This migration records immutable evidence and internal-ledger
-- adjustments only; it never sends or recovers money through a processor.

alter table cosign_private.referral_rewards
  add column reversed_amount_minor bigint not null default 0
  check (reversed_amount_minor >= 0 and reversed_amount_minor <= amount_minor);

-- Rewards previously voided by the staff abuse control are fully reversed.
update cosign_private.referral_rewards
  set reversed_amount_minor = amount_minor
  where status = 'reversed' and reversed_amount_minor = 0;

create function cosign_private.guard_referral_reward_reversal_amount()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.reversed_amount_minor < old.reversed_amount_minor then
    raise exception 'referral_reward_reversal_cannot_decrease' using errcode = '55000';
  end if;
  if old.status = 'reversed' and new.status <> 'reversed' then
    raise exception 'referral_reward_reversal_is_final' using errcode = '55000';
  end if;
  -- The pre-existing staff action voids unclaimed rewards by changing status.
  -- Keep that existing action consistent with the new explicit amount field.
  if new.status = 'reversed' then
    new.reversed_amount_minor := new.amount_minor;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_referral_reward_reversal_amount()
  from public, anon, authenticated, service_role;
create trigger referral_rewards_reversal_amount_guard
  before update on cosign_private.referral_rewards
  for each row execute function cosign_private.guard_referral_reward_reversal_amount();

create table cosign_private.deal_payment_adjustment_events (
  event_id bigint generated always as identity primary key,
  obligation_id uuid not null references public.deal_payment_obligations(id) on delete restrict,
  event_type text not null check (event_type in ('refund', 'chargeback')),
  provider_code text not null check (
    provider_code = pg_catalog.lower(provider_code)
    and provider_code ~ '^[a-z][a-z0-9_]{0,39}$'
  ),
  provider_event_id text not null check (
    pg_catalog.char_length(provider_event_id) between 1 and 255
    and provider_event_id !~ '[[:cntrl:]]'
  ),
  provider_object_id text,
  provider_adjustment_id text check (
    provider_adjustment_id is null
      or provider_adjustment_id ~ '^(re|dp)_[A-Za-z0-9]+$'
  ),
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 9007199254740991),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (provider_code, provider_event_id),
  check ((provider_code = 'stripe_test' and provider_object_id is not null
      and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
    or (provider_code <> 'stripe_test' and provider_object_id is null))
);
create unique index deal_payment_adjustment_provider_object_idx
  on cosign_private.deal_payment_adjustment_events (
    provider_code, event_type, provider_adjustment_id
  ) where provider_adjustment_id is not null;
create index deal_payment_adjustment_obligation_idx
  on cosign_private.deal_payment_adjustment_events(obligation_id, event_id);
alter table cosign_private.deal_payment_adjustment_events enable row level security;
revoke all on cosign_private.deal_payment_adjustment_events
  from public, anon, authenticated, service_role;

create table cosign_private.referral_reward_reversals (
  id bigint generated always as identity primary key,
  adjustment_event_id bigint not null
    references cosign_private.deal_payment_adjustment_events(event_id) on delete restrict,
  reward_id uuid not null references cosign_private.referral_rewards(id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0),
  wallet_recovered_minor bigint not null check (wallet_recovered_minor >= 0),
  cosign_absorbed_minor bigint not null check (cosign_absorbed_minor >= 0),
  voided_minor bigint not null check (voided_minor >= 0),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (adjustment_event_id, reward_id),
  check (wallet_recovered_minor + cosign_absorbed_minor + voided_minor = amount_minor)
);
alter table cosign_private.referral_reward_reversals enable row level security;
revoke all on cosign_private.referral_reward_reversals
  from public, anon, authenticated, service_role;

create function cosign_private.guard_referral_reward_reversal_history()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'referral_reversal_history_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_referral_reward_reversal_history()
  from public, anon, authenticated, service_role;
create trigger deal_payment_adjustment_events_immutable
  before update or delete on cosign_private.deal_payment_adjustment_events
  for each row execute function cosign_private.guard_referral_reward_reversal_history();
create trigger referral_reward_reversals_immutable
  before update or delete on cosign_private.referral_reward_reversals
  for each row execute function cosign_private.guard_referral_reward_reversal_history();

create or replace function cosign_private.reconcile_referral_rewards_for_deal(
  p_deal_id uuid,
  p_adjustment_event_id bigint
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_deal public.deals%rowtype;
  v_payment public.deal_payment_obligations%rowtype;
  v_adjustment cosign_private.deal_payment_adjustment_events%rowtype;
  v_creator_attribution cosign_private.referral_attributions%rowtype;
  v_brand_attribution cosign_private.referral_attributions%rowtype;
  v_reward cosign_private.referral_rewards%rowtype;
  v_claim_id uuid;
  v_net_payment bigint;
  v_current_reward bigint;
  v_expected_reward bigint;
  v_reversal bigint;
  v_wallet_balance bigint;
  v_recovered bigint;
  v_voided bigint;
  v_creator_earnings numeric;
  v_brand_payouts numeric;
  v_brand_paid_deals bigint;
  v_threshold numeric;
begin
  select event.* into v_adjustment
  from cosign_private.deal_payment_adjustment_events event
  where event.event_id = p_adjustment_event_id;
  if not found then return; end if;

  select deal.* into v_deal from public.deals deal where deal.id = p_deal_id;
  select payment.* into v_payment
  from public.deal_payment_obligations payment
  where payment.deal_id = p_deal_id;
  if v_deal.id is null or v_payment.id is null
      or v_adjustment.obligation_id <> v_payment.id then return; end if;

  select greatest(v_payment.amount_minor - coalesce(sum(event.amount_minor), 0), 0)::bigint
    into v_net_payment
  from cosign_private.deal_payment_adjustment_events event
  where event.obligation_id = v_payment.id;

  select attribution.* into v_creator_attribution
  from cosign_private.referral_attributions attribution
  where attribution.referred_user_id = v_deal.creator_user_id;
  select attribution.* into v_brand_attribution
  from public.brand_workspaces workspace
  join cosign_private.referral_attributions attribution
    on attribution.referred_user_id = workspace.created_by_user_id
  where workspace.id = v_deal.brand_workspace_id;

  -- Milestones are reconciled from verified completed USD payments after all
  -- recorded refunds/chargebacks. A reversed one-time milestone is never
  -- reissued automatically if later activity crosses its threshold again.
  if v_creator_attribution.id is not null then
    select coalesce(sum(greatest(payment.amount_minor - coalesce(adjustments.amount_minor, 0), 0)), 0)
      into v_creator_earnings
    from public.deals settled_deal
    join public.deal_payment_obligations payment on payment.deal_id = settled_deal.id
    left join lateral (
      select sum(event.amount_minor)::numeric as amount_minor
      from cosign_private.deal_payment_adjustment_events event
      where event.obligation_id = payment.id
    ) adjustments on true
    where settled_deal.creator_user_id = v_creator_attribution.referred_user_id
      and settled_deal.stage = 'completed'
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        where event.obligation_id = payment.id and event.event_type = 'funds_cleared'
          and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
      );
  end if;

  if v_brand_attribution.id is not null then
    select coalesce(sum(net.amount_minor), 0),
      count(*) filter (where net.amount_minor > 0)::bigint
      into v_brand_payouts, v_brand_paid_deals
    from public.deals settled_deal
    join public.brand_workspaces workspace on workspace.id = settled_deal.brand_workspace_id
    join public.deal_payment_obligations payment on payment.deal_id = settled_deal.id
    left join lateral (
      select sum(event.amount_minor)::numeric as amount_minor
      from cosign_private.deal_payment_adjustment_events event
      where event.obligation_id = payment.id
    ) adjustments on true
    cross join lateral (
      select greatest(payment.amount_minor - coalesce(adjustments.amount_minor, 0), 0)::numeric amount_minor
    ) net
    where workspace.created_by_user_id = v_brand_attribution.referred_user_id
      and settled_deal.stage = 'completed'
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        where event.obligation_id = payment.id and event.event_type = 'funds_cleared'
          and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
      );
  end if;

  for v_reward in
    select reward.*
    from cosign_private.referral_rewards reward
    where reward.status in ('pending', 'available', 'claimed')
      and (
        (reward.reward_type = 'transaction_commission' and reward.deal_id = p_deal_id)
        or (reward.attribution_id = v_creator_attribution.id and reward.reward_type in (
          'creator_earnings_100', 'creator_earnings_1000', 'creator_earnings_5000'))
        or (reward.attribution_id = v_brand_attribution.id and reward.reward_type in (
          'brand_first_paid_campaign', 'brand_creator_payouts_10000'))
      )
    order by reward.receiver_user_id nulls last, reward.id
    for update
  loop
    if v_reward.reward_type = 'transaction_commission' then
      v_expected_reward := pg_catalog.floor(
        pg_catalog.floor(v_net_payment::numeric * 50 / 10000) * 25 / 100
      )::bigint;
    else
      v_threshold := case v_reward.reward_type
        when 'creator_earnings_100' then 10000
        when 'creator_earnings_1000' then 100000
        when 'creator_earnings_5000' then 500000
        when 'brand_first_paid_campaign' then 1
        when 'brand_creator_payouts_10000' then 1000000
        else null end;
      if v_reward.reward_type like 'creator_earnings_%' then
        v_expected_reward := case when coalesce(v_creator_earnings, 0) >= v_threshold
          then v_reward.amount_minor else 0 end;
      else
        v_expected_reward := case when
          (v_reward.reward_type = 'brand_first_paid_campaign'
            and coalesce(v_brand_paid_deals, 0) >= 1)
          or (v_reward.reward_type = 'brand_creator_payouts_10000'
            and coalesce(v_brand_payouts, 0) >= v_threshold)
          then v_reward.amount_minor else 0 end;
      end if;
    end if;

    v_current_reward := greatest(v_reward.amount_minor - v_reward.reversed_amount_minor, 0);
    v_reversal := greatest(v_current_reward - v_expected_reward, 0);
    if v_reversal <= 0 or exists (
      select 1 from cosign_private.referral_reward_reversals reversal
      where reversal.adjustment_event_id = v_adjustment.event_id
        and reversal.reward_id = v_reward.id
    ) then
      continue;
    end if;

    v_claim_id := null;
    v_recovered := 0;
    v_voided := 0;
    if v_reward.claimed_at is null then
      v_voided := v_reversal;
    end if;
    if v_reward.claimed_at is not null and v_reward.receiver_user_id is not null then
      select item.claim_id into v_claim_id
      from cosign_private.referral_claim_items item where item.reward_id = v_reward.id;
      if v_claim_id is not null then
        -- Serialize all credits/debits for this account before determining
        -- what can be recovered without driving its Cosign balance negative.
        perform 1 from auth.users account
          where account.id = v_reward.receiver_user_id for update;
        select coalesce(sum(entry.amount_minor), 0)::bigint into v_wallet_balance
        from cosign_private.creator_wallet_ledger_entries entry
        where entry.owner_user_id = v_reward.receiver_user_id
          and entry.currency_code = v_reward.currency_code;
        v_recovered := least(v_reversal, greatest(coalesce(v_wallet_balance, 0), 0));
        if v_recovered > 0 then
          insert into cosign_private.creator_wallet_ledger_entries(
            owner_user_id, currency_code, amount_minor, entry_type, source_key,
            referral_claim_id, deal_id
          ) values (
            v_reward.receiver_user_id, v_reward.currency_code, -v_recovered,
            'referral_reversal', 'referral-reversal:' || v_adjustment.event_id::text || ':' || v_reward.id::text,
            v_claim_id, v_reward.deal_id
          );
        end if;
      end if;
    end if;

    insert into cosign_private.referral_reward_reversals(
      adjustment_event_id, reward_id, amount_minor,
      wallet_recovered_minor, cosign_absorbed_minor, voided_minor
    ) values (
      v_adjustment.event_id, v_reward.id, v_reversal,
      v_recovered, v_reversal - v_recovered - v_voided, v_voided
    );
    update cosign_private.referral_rewards reward set
      reversed_amount_minor = reward.reversed_amount_minor + v_reversal,
      status = case
        when reward.claimed_at is null
          and reward.reversed_amount_minor + v_reversal = reward.amount_minor
          then 'reversed'
        else reward.status end,
      reversed_at = case
        when reward.claimed_at is null
          and reward.reversed_amount_minor + v_reversal = reward.amount_minor
          then pg_catalog.clock_timestamp()
        else reward.reversed_at end
    where reward.id = v_reward.id;
  end loop;
end;
$$;
revoke all on function cosign_private.reconcile_referral_rewards_for_deal(uuid, bigint)
  from public, anon, authenticated, service_role;

create function cosign_private.reconcile_late_referral_reward()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_obligation_id uuid;
  v_adjustment_event_id bigint;
begin
  if new.deal_id is null then return new; end if;
  select payment.id into v_obligation_id
  from public.deal_payment_obligations payment where payment.deal_id = new.deal_id;
  select event.event_id into v_adjustment_event_id
  from cosign_private.deal_payment_adjustment_events event
  where event.obligation_id = v_obligation_id
  order by event.event_id desc limit 1;
  if v_adjustment_event_id is not null then
    perform cosign_private.reconcile_referral_rewards_for_deal(new.deal_id, v_adjustment_event_id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.reconcile_late_referral_reward()
  from public, anon, authenticated, service_role;
create trigger referral_rewards_reconcile_after_insert
  after insert on cosign_private.referral_rewards
  for each row execute function cosign_private.reconcile_late_referral_reward();

create function public.apply_verified_deal_payment_adjustment_provider_event(
  p_obligation_id uuid,
  p_provider_code text,
  p_provider_event_id text,
  p_event_type text,
  p_occurred_at timestamptz,
  p_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text,
  p_provider_object_id text default null,
  p_provider_adjustment_id text default null
)
returns table (adjustment_event_id bigint, duplicate boolean, total_adjusted_minor bigint)
language plpgsql security definer set search_path = '' as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_adjustment_events%rowtype;
  v_event_id bigint;
  v_total bigint;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'verified_payment_adjustment_service_role_required' using errcode = '42501';
  end if;
  if p_obligation_id is null
      or p_provider_code is null or p_provider_code !~ '^[a-z][a-z0-9_]{0,39}$'
      or p_provider_event_id is null or pg_catalog.char_length(p_provider_event_id) not between 1 and 255
      or p_provider_event_id ~ '[[:cntrl:]]'
      or p_event_type not in ('refund', 'chargeback') or p_event_type is null
      or p_occurred_at is null or p_occurred_at > v_now + interval '5 minutes'
      or p_amount_minor is null or p_amount_minor <= 0
      or p_amount_minor > 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$'
      or (p_provider_code = 'stripe_test'
        and (p_provider_object_id is null or p_provider_object_id !~ '^pi_[A-Za-z0-9]+$'
          or p_provider_adjustment_id is null
          or (p_event_type = 'refund' and p_provider_adjustment_id !~ '^re_[A-Za-z0-9]+$')
          or (p_event_type = 'chargeback' and p_provider_adjustment_id !~ '^dp_[A-Za-z0-9]+$')))
      or (p_provider_code <> 'stripe_test'
        and (p_provider_object_id is not null or p_provider_adjustment_id is not null)) then
    raise exception 'invalid_verified_payment_adjustment' using errcode = '22023';
  end if;

  select * into v_obligation from public.deal_payment_obligations obligation
  where obligation.id = p_obligation_id for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
  end if;
  select * into v_prior from cosign_private.deal_payment_adjustment_events event
  where event.provider_code = p_provider_code and event.provider_event_id = p_provider_event_id;
  if v_prior.event_id is not null then
    if v_prior.obligation_id <> p_obligation_id
        or v_prior.event_type <> p_event_type
        or v_prior.occurred_at <> p_occurred_at
        or v_prior.amount_minor <> p_amount_minor
        or v_prior.currency_code <> p_currency_code
        or v_prior.payload_sha256 <> p_payload_sha256
        or v_prior.provider_object_id is distinct from p_provider_object_id
        or v_prior.provider_adjustment_id is distinct from p_provider_adjustment_id then
      raise exception 'verified_payment_adjustment_conflict' using errcode = '23505';
    end if;
    select coalesce(sum(event.amount_minor), 0)::bigint into v_total
      from cosign_private.deal_payment_adjustment_events event
      where event.obligation_id = p_obligation_id;
    return query select v_prior.event_id, true, v_total;
    return;
  end if;
  if p_provider_adjustment_id is not null then
    select * into v_prior from cosign_private.deal_payment_adjustment_events event
      where event.provider_code = p_provider_code
        and event.event_type = p_event_type
        and event.provider_adjustment_id = p_provider_adjustment_id;
    if v_prior.event_id is not null then
      if v_prior.obligation_id <> p_obligation_id
          or v_prior.amount_minor <> p_amount_minor
          or v_prior.currency_code <> p_currency_code
          or v_prior.payload_sha256 <> p_payload_sha256
          or v_prior.provider_object_id is distinct from p_provider_object_id then
        raise exception 'verified_payment_adjustment_conflict' using errcode = '23505';
      end if;
      select coalesce(sum(event.amount_minor), 0)::bigint into v_total
        from cosign_private.deal_payment_adjustment_events event
        where event.obligation_id = p_obligation_id;
      return query select v_prior.event_id, true, v_total;
      return;
    end if;
  end if;
  if not exists (
    select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = p_provider_code and adapter.verified_events_enabled
  ) then
    raise exception 'verified_payment_provider_not_configured' using errcode = '55000';
  end if;
  if v_obligation.funding_status <> 'cleared'
      or v_obligation.processor_funds_cleared_at is null
      or p_occurred_at < v_obligation.processor_funds_cleared_at
      or p_currency_code <> v_obligation.currency_code then
    raise exception 'verified_payment_adjustment_out_of_order' using errcode = '55000';
  end if;
  if p_provider_code = 'stripe_test' and not exists (
    select 1 from cosign_private.stripe_test_payment_intents intent
    where intent.obligation_id = p_obligation_id
      and intent.payment_intent_id = p_provider_object_id
  ) then
    raise exception 'verified_payment_adjustment_intent_unbound' using errcode = '55000';
  end if;
  select coalesce(sum(event.amount_minor), 0)::bigint into v_total
    from cosign_private.deal_payment_adjustment_events event
    where event.obligation_id = p_obligation_id;
  if v_total > v_obligation.amount_minor - p_amount_minor then
    raise exception 'verified_payment_adjustment_exceeds_obligation' using errcode = '55000';
  end if;

  insert into cosign_private.deal_payment_adjustment_events(
    obligation_id, event_type, provider_code, provider_event_id, provider_object_id,
    provider_adjustment_id, amount_minor, currency_code, payload_sha256,
    occurred_at, recorded_at
  ) values (
    p_obligation_id, p_event_type, p_provider_code, p_provider_event_id, p_provider_object_id,
    p_provider_adjustment_id, p_amount_minor, p_currency_code, p_payload_sha256,
    p_occurred_at, v_now
  ) returning event_id into v_event_id;
  perform cosign_private.reconcile_referral_rewards_for_deal(v_obligation.deal_id, v_event_id);
  select coalesce(sum(event.amount_minor), 0)::bigint into v_total
    from cosign_private.deal_payment_adjustment_events event
    where event.obligation_id = p_obligation_id;
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
  values (null, 'deal_payment_adjustment_provider_event_applied',
    'deal_payment_obligation', p_obligation_id,
    pg_catalog.jsonb_build_object('provider_code', p_provider_code,
      'event_type', p_event_type, 'total_adjusted_minor', v_total));
  return query select v_event_id, false, v_total;
end;
$$;
revoke all on function public.apply_verified_deal_payment_adjustment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_deal_payment_adjustment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text, text, text
) to service_role;

create function public.apply_verified_stripe_test_payment_adjustment_provider_event(
  p_provider_event_id text,
  p_event_type text,
  p_occurred_at timestamptz,
  p_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text,
  p_provider_object_id text,
  p_provider_adjustment_id text
)
returns table (adjustment_event_id bigint, duplicate boolean, total_adjusted_minor bigint)
language plpgsql security definer set search_path = '' as $$
declare
  v_obligation_id uuid;
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'verified_payment_adjustment_service_role_required' using errcode = '42501';
  end if;
  if p_provider_object_id is null or p_provider_object_id !~ '^pi_[A-Za-z0-9]+$' then
    raise exception 'invalid_verified_payment_adjustment' using errcode = '22023';
  end if;
  select intent.obligation_id into v_obligation_id
    from cosign_private.stripe_test_payment_intents intent
    where intent.payment_intent_id = p_provider_object_id;
  if v_obligation_id is null then
    raise exception 'verified_payment_adjustment_intent_unbound' using errcode = '55000';
  end if;
  return query select * from public.apply_verified_deal_payment_adjustment_provider_event(
    v_obligation_id, 'stripe_test', p_provider_event_id, p_event_type,
    p_occurred_at, p_amount_minor, p_currency_code, p_payload_sha256,
    p_provider_object_id, p_provider_adjustment_id
  );
end;
$$;
revoke all on function public.apply_verified_stripe_test_payment_adjustment_provider_event(
  text, text, timestamptz, bigint, text, text, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_stripe_test_payment_adjustment_provider_event(
  text, text, timestamptz, bigint, text, text, text, text
) to service_role;

create or replace function public.get_referral_dashboard()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user_id uuid := auth.uid();
  v_code text;
  v_config record;
  v_summary jsonb;
  v_recent jsonb;
  v_referrals jsonb;
  v_referral_access_enabled boolean;
begin
  if v_user_id is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if not exists (select 1 from public.profiles profile
      where profile.owner_user_id = v_user_id and profile.kind in ('creator', 'brand')) then
    raise exception 'referral_profile_required' using errcode = '42501';
  end if;
  v_code := public.ensure_referral_code();
  select exists (select 1 from cosign_private.referral_codes code
    where code.owner_user_id = v_user_id and code.disabled_at is null)
    into v_referral_access_enabled;
  perform cosign_private.release_eligible_referral_rewards(v_user_id);
  select configuration.program_enabled, configuration.launch_at,
      configuration.refund_dispute_window_days, configuration.subscription_rewards_enabled
    into v_config
  from cosign_private.referral_program_configuration configuration where configuration.singleton;

  select pg_catalog.jsonb_build_object(
    'signups', (select count(*) from cosign_private.referral_attributions attribution
      where attribution.referrer_user_id = v_user_id),
    'qualified', (select count(*) from cosign_private.referral_attributions attribution
      where attribution.referrer_user_id = v_user_id and attribution.qualified_at is not null),
    'pending', coalesce((select jsonb_object_agg(t.currency_code, t.amount_minor) from (
      select reward.currency_code, sum(reward.amount_minor - reward.reversed_amount_minor)::bigint amount_minor
      from cosign_private.referral_rewards reward where reward.receiver_user_id = v_user_id
        and reward.status = 'pending' and reward.amount_minor > reward.reversed_amount_minor
      group by reward.currency_code) t), '{}'::jsonb),
    'available', coalesce((select jsonb_object_agg(t.currency_code, t.amount_minor) from (
      select reward.currency_code, sum(reward.amount_minor - reward.reversed_amount_minor)::bigint amount_minor
      from cosign_private.referral_rewards reward where reward.receiver_user_id = v_user_id
        and reward.status = 'available' and reward.amount_minor > reward.reversed_amount_minor
      group by reward.currency_code) t), '{}'::jsonb),
    'claimed', coalesce((select jsonb_object_agg(t.currency_code, t.amount_minor) from (
      select reward.currency_code, sum(reward.amount_minor - reward.reversed_amount_minor)::bigint amount_minor
      from cosign_private.referral_rewards reward where reward.receiver_user_id = v_user_id
        and reward.status = 'claimed' and reward.amount_minor > reward.reversed_amount_minor
      group by reward.currency_code) t), '{}'::jsonb),
    'balance', coalesce((select jsonb_object_agg(t.currency_code, t.amount_minor) from (
      select entry.currency_code, sum(entry.amount_minor)::bigint amount_minor
      from cosign_private.creator_wallet_ledger_entries entry where entry.owner_user_id = v_user_id
      group by entry.currency_code having sum(entry.amount_minor) <> 0) t), '{}'::jsonb)
  ) into v_summary;

  select coalesce(jsonb_agg(row_data.value order by row_data.created_at desc), '[]'::jsonb)
    into v_recent
  from (
    select reward.created_at, jsonb_build_object(
      'id', reward.id, 'type', reward.reward_type, 'currency', reward.currency_code,
      'amount_minor', reward.amount_minor, 'reversed_amount_minor', reward.reversed_amount_minor,
      'net_amount_minor', reward.amount_minor - reward.reversed_amount_minor,
      'status', reward.status, 'eligible_at', reward.eligible_at, 'created_at', reward.created_at
    ) as value
    from cosign_private.referral_rewards reward where reward.receiver_user_id = v_user_id
    order by reward.created_at desc limit 30
  ) row_data;
  select coalesce(jsonb_agg(row_data.value order by row_data.attributed_at desc), '[]'::jsonb)
    into v_referrals
  from (
    select attribution.attributed_at, jsonb_build_object(
      'id', attribution.id,
      'display_name', coalesce(profile.display_name, 'New Cosign member'),
      'role', profile.kind,
      'status', case when attribution.qualified_at is null then 'signed_up' else 'qualified' end,
      'attributed_at', attribution.attributed_at, 'qualified_at', attribution.qualified_at
    ) as value
    from cosign_private.referral_attributions attribution
    left join lateral (
      select candidate.display_name, candidate.kind from public.profiles candidate
      where candidate.owner_user_id = attribution.referred_user_id
      order by candidate.created_at desc limit 1
    ) profile on true
    where attribution.referrer_user_id = v_user_id and attribution.referred_user_id is not null
    order by attribution.attributed_at desc limit 50
  ) row_data;
  return jsonb_build_object(
    'code', v_code,
    'program_enabled', coalesce(v_config.program_enabled, false)
      and v_config.launch_at <= now() and v_config.refund_dispute_window_days is not null,
    'referral_access_enabled', v_referral_access_enabled
      and coalesce(v_config.program_enabled, false)
      and v_config.launch_at <= now() and v_config.refund_dispute_window_days is not null,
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

create or replace function public.claim_referral_rewards(p_request_id uuid, p_currency_code text)
returns table (claim_id uuid, amount_minor bigint, currency_code text)
language plpgsql security definer set search_path = '' as $$
declare
  v_user_id uuid := auth.uid();
  v_enabled boolean;
  v_launch_at timestamptz;
  v_window integer;
  v_claim_id uuid;
  v_amount bigint;
begin
  if v_user_id is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  if not exists (select 1 from public.profiles profile
      where profile.owner_user_id = v_user_id and profile.kind in ('creator', 'brand')) then
    raise exception 'referral_profile_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$' then
    raise exception 'invalid_referral_claim_request' using errcode = '22023';
  end if;
  perform 1 from auth.users account where account.id = v_user_id for update;
  select claim.id, claim.amount_minor into v_claim_id, v_amount
  from cosign_private.referral_claims claim
  where claim.user_id = v_user_id and claim.request_id = p_request_id;
  if v_claim_id is not null then
    if not exists (select 1 from cosign_private.referral_claims claim
        where claim.id = v_claim_id and claim.currency_code = p_currency_code) then
      raise exception 'referral_claim_request_reused' using errcode = '22023';
    end if;
    return query select v_claim_id, v_amount, p_currency_code;
    return;
  end if;
  select configuration.program_enabled, configuration.launch_at,
      configuration.refund_dispute_window_days into v_enabled, v_launch_at, v_window
  from cosign_private.referral_program_configuration configuration where configuration.singleton;
  if not coalesce(v_enabled, false) or v_launch_at is null or v_launch_at > now() or v_window is null then
    raise exception 'referral_program_not_available' using errcode = '55000';
  end if;
  if not exists (select 1 from cosign_private.referral_codes code
      where code.owner_user_id = v_user_id and code.disabled_at is null) then
    raise exception 'referral_access_disabled' using errcode = '42501';
  end if;
  perform 1 from cosign_private.referral_rewards reward
  where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
    and reward.status in ('pending', 'available') for update;
  perform cosign_private.release_eligible_referral_rewards(v_user_id);
  select coalesce(sum(reward.amount_minor - reward.reversed_amount_minor), 0)::bigint into v_amount
  from cosign_private.referral_rewards reward
  where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
    and reward.status = 'available' and reward.amount_minor > reward.reversed_amount_minor;
  if v_amount <= 0 then raise exception 'no_referral_rewards_available' using errcode = '55000'; end if;
  insert into cosign_private.referral_claims(user_id, request_id, currency_code, amount_minor)
  values (v_user_id, p_request_id, p_currency_code, v_amount) returning id into v_claim_id;
  insert into cosign_private.referral_claim_items(claim_id, reward_id, amount_minor)
  select v_claim_id, reward.id, reward.amount_minor - reward.reversed_amount_minor
  from cosign_private.referral_rewards reward
  where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
    and reward.status = 'available' and reward.amount_minor > reward.reversed_amount_minor;
  update cosign_private.referral_rewards reward
    set status = 'claimed', claimed_at = now()
  where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
    and reward.status = 'available' and reward.amount_minor > reward.reversed_amount_minor;
  insert into cosign_private.creator_wallet_ledger_entries(
    owner_user_id, currency_code, amount_minor, entry_type, source_key, referral_claim_id
  ) values (v_user_id, p_currency_code, v_amount, 'referral_claim', 'referral-claim:' || v_claim_id::text, v_claim_id)
  on conflict (source_key) do nothing;
  return query select v_claim_id, v_amount, p_currency_code;
end;
$$;
revoke all on function public.claim_referral_rewards(uuid, text) from public, anon;
grant execute on function public.claim_referral_rewards(uuid, text) to authenticated;

comment on function public.apply_verified_deal_payment_adjustment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text, text, text
) is 'Service-role-only immutable refund/chargeback reducer. Accepts incremental verified provider events after funds cleared; chargeback events represent finalized losses, not an open dispute. Reconciles referral earnings through the append-only internal ledger and records any shortfall borne by Cosign. It does not move money.';
comment on function public.apply_verified_stripe_test_payment_adjustment_provider_event(
  text, text, timestamptz, bigint, text, text, text, text
) is 'Staging-only Stripe Test-mode refund/final-loss adapter. Resolves the obligation from a previously bound PaymentIntent, deduplicates by Stripe refund/dispute object ID, and does not move money.';

-- Preserve the account owner's new reversal amounts and history in the
-- existing allowlisted export, without exposing provider event IDs or payloads.
alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_referral_base;
revoke all on function public.export_my_account_data_referral_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_data jsonb;
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  v_export := public.export_my_account_data_referral_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);
  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-02.v3',
    'data', v_data || pg_catalog.jsonb_build_object(
      'referral_rewards', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'reward_type', reward.reward_type,
          'currency_code', reward.currency_code,
          'amount_minor', reward.amount_minor,
          'reversed_amount_minor', reward.reversed_amount_minor,
          'net_amount_minor', reward.amount_minor - reward.reversed_amount_minor,
          'status', reward.status,
          'eligible_at', reward.eligible_at,
          'created_at', reward.created_at,
          'available_at', reward.available_at,
          'claimed_at', reward.claimed_at,
          'reversed_at', reward.reversed_at,
          'deal_id', reward.deal_id
        ) order by reward.created_at)
        from cosign_private.referral_rewards reward
        where reward.receiver_user_id = v_actor
      ), '[]'::jsonb),
      'referral_reward_reversals', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'reward_type', reward.reward_type,
          'amount_minor', reversal.amount_minor,
          'wallet_recovered_minor', reversal.wallet_recovered_minor,
          'cosign_absorbed_minor', reversal.cosign_absorbed_minor,
          'voided_minor', reversal.voided_minor,
          'event_type', event.event_type,
          'occurred_at', event.occurred_at,
          'created_at', reversal.created_at
        ) order by reversal.created_at)
        from cosign_private.referral_reward_reversals reversal
        join cosign_private.referral_rewards reward on reward.id = reversal.reward_id
        join cosign_private.deal_payment_adjustment_events event
          on event.event_id = reversal.adjustment_event_id
        where reward.receiver_user_id = v_actor
      ), '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.export_my_account_data(uuid) from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;

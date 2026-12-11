-- Referral commission and reversal calculations operate on a deal's verified
-- payment cycles as a whole. A deal remains incomplete until every cycle is
-- provider-cleared, so transaction rewards are created once from the final
-- cycle set and later adjustments reconcile the aggregate reward safely.

begin;

create or replace function cosign_private.refresh_referral_reward_for_deal(p_deal_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_program_enabled boolean;
  v_launch_at timestamptz;
  v_window integer;
  v_deal public.deals%rowtype;
  v_creator_attribution cosign_private.referral_attributions%rowtype;
  v_brand_attribution cosign_private.referral_attributions%rowtype;
  v_brand_user_id uuid;
  v_cycle_count integer;
  v_obligation_count integer;
  v_verified_cycle_count integer;
  v_currency text;
  v_creator_reward bigint;
  v_creator_earnings_usd bigint;
  v_brand_payouts_usd bigint;
  v_brand_paid_deals bigint;
  v_latest_event_at timestamptz;
  v_latest_cleared_at timestamptz;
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
  if not found or v_deal.stage <> 'completed'::public.cosign_deal_stage then return; end if;

  select count(*)::integer into v_cycle_count
  from cosign_private.resolve_supported_deal_payment_cycles(
    (select contract.commercial_terms from public.contract_versions contract
      where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version),
    v_deal.id
  );
  if coalesce(v_cycle_count, 0) = 0 then return; end if;

  select count(payment.id)::integer,
      (count(payment.id) filter (where payment.funding_status = 'cleared'
        and payment.processor_funds_cleared_at is not null
        and verified.occurred_at is not null))::integer,
      min(payment.currency_code),
      max(verified.occurred_at),
      max(payment.processor_funds_cleared_at)
    into v_obligation_count, v_verified_cycle_count, v_currency,
      v_latest_event_at, v_latest_cleared_at
  from public.deal_payment_obligations payment
  left join lateral (
    select event.occurred_at
    from cosign_private.deal_payment_events event
    join cosign_private.deal_payment_provider_adapters adapter
      on adapter.provider_code = event.provider_code
    where event.obligation_id = payment.id
      and event.event_type = 'funds_cleared'
      and adapter.verified_events_enabled
      and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
      and event.amount_minor = payment.amount_minor
      and event.currency_code = payment.currency_code
      and event.occurred_at >= payment.processor_funds_cleared_at
    order by event.recorded_at desc limit 1
  ) verified on true
  where payment.deal_id = v_deal.id
    and payment.contract_version = v_deal.current_contract_version;
  if v_obligation_count <> v_cycle_count
      or v_verified_cycle_count <> v_cycle_count
      or v_currency is null or v_latest_event_at is null
      or v_latest_cleared_at is null then return; end if;

  v_eligible_at := greatest(v_deal.updated_at, v_latest_cleared_at)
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
      set qualified_at = coalesce(attribution.qualified_at, v_latest_event_at)
      where attribution.id = v_creator_attribution.id;

    select pg_catalog.floor(pg_catalog.floor(
        coalesce(sum(payment.amount_minor), 0)::numeric * 50 / 10000
      ) * 25 / 100)::bigint
      into v_creator_reward
    from public.deal_payment_obligations payment
    where payment.deal_id = v_deal.id
      and payment.contract_version = v_deal.current_contract_version;
    if v_creator_reward > 0 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (
        v_creator_attribution.referrer_user_id, v_creator_attribution.id,
        v_deal.id, 'deal:' || v_deal.id::text || ':creator-referral:' || v_creator_attribution.id::text,
        'transaction_commission', v_currency, v_creator_reward, v_eligible_at
      ) on conflict (idempotency_key) do nothing;
    end if;

    select coalesce(sum(payment.amount_minor), 0)::bigint
      into v_creator_earnings_usd
    from public.deals settled_deal
    join public.deal_payment_obligations payment
      on payment.deal_id = settled_deal.id
    where settled_deal.creator_user_id = v_deal.creator_user_id
      and settled_deal.stage = 'completed'::public.cosign_deal_stage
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
          and settled_event.occurred_at >= payment.processor_funds_cleared_at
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
      set qualified_at = coalesce(attribution.qualified_at, v_latest_event_at)
      where attribution.id = v_brand_attribution.id;

    select pg_catalog.floor(pg_catalog.floor(
        coalesce(sum(payment.amount_minor), 0)::numeric * 50 / 10000
      ) * 25 / 100)::bigint
      into v_creator_reward
    from public.deal_payment_obligations payment
    where payment.deal_id = v_deal.id
      and payment.contract_version = v_deal.current_contract_version;
    if v_creator_reward > 0 then
      insert into cosign_private.referral_rewards(
        receiver_user_id, attribution_id, deal_id, idempotency_key,
        reward_type, currency_code, amount_minor, eligible_at
      ) values (
        v_brand_attribution.referrer_user_id, v_brand_attribution.id,
        v_deal.id, 'deal:' || v_deal.id::text || ':brand-referral:' || v_brand_attribution.id::text,
        'transaction_commission', v_currency, v_creator_reward, v_eligible_at
      ) on conflict (idempotency_key) do nothing;
    end if;

    select count(distinct settled_deal.id)::bigint,
      coalesce(sum(payment.amount_minor), 0)::bigint
      into v_brand_paid_deals, v_brand_payouts_usd
    from public.deals settled_deal
    join public.deal_payment_obligations payment
      on payment.deal_id = settled_deal.id
    where settled_deal.brand_workspace_id = v_deal.brand_workspace_id
      and settled_deal.stage = 'completed'::public.cosign_deal_stage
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
          and settled_event.occurred_at >= payment.processor_funds_cleared_at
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
  where payment.id = v_adjustment.obligation_id and payment.deal_id = p_deal_id;
  if v_deal.id is null or v_payment.id is null then return; end if;

  select attribution.* into v_creator_attribution
  from cosign_private.referral_attributions attribution
  where attribution.referred_user_id = v_deal.creator_user_id;
  select attribution.* into v_brand_attribution
  from public.brand_workspaces workspace
  join cosign_private.referral_attributions attribution
    on attribution.referred_user_id = workspace.created_by_user_id
  where workspace.id = v_deal.brand_workspace_id;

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
      and settled_deal.stage = 'completed'::public.cosign_deal_stage
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        join cosign_private.deal_payment_provider_adapters adapter
          on adapter.provider_code = event.provider_code
        where event.obligation_id = payment.id and event.event_type = 'funds_cleared'
          and adapter.verified_events_enabled
          and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
          and event.amount_minor = payment.amount_minor
          and event.currency_code = payment.currency_code
          and event.occurred_at >= payment.processor_funds_cleared_at
      );
  end if;

  if v_brand_attribution.id is not null then
    select coalesce(sum(net.amount_minor), 0),
      (count(distinct settled_deal.id) filter (where net.amount_minor > 0))::bigint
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
      and settled_deal.stage = 'completed'::public.cosign_deal_stage
      and payment.funding_status = 'cleared'
      and payment.currency_code = 'USD'
      and exists (
        select 1 from cosign_private.deal_payment_events event
        join cosign_private.deal_payment_provider_adapters adapter
          on adapter.provider_code = event.provider_code
        where event.obligation_id = payment.id and event.event_type = 'funds_cleared'
          and adapter.verified_events_enabled
          and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
          and event.amount_minor = payment.amount_minor
          and event.currency_code = payment.currency_code
          and event.occurred_at >= payment.processor_funds_cleared_at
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
      select pg_catalog.floor(pg_catalog.floor(
          coalesce(sum(greatest(payment.amount_minor::numeric
            - coalesce(adjustments.amount_minor, 0), 0)), 0) * 50 / 10000
        ) * 25 / 100)::bigint
        into v_expected_reward
      from public.deal_payment_obligations payment
      left join lateral (
        select sum(event.amount_minor)::numeric as amount_minor
        from cosign_private.deal_payment_adjustment_events event
        where event.obligation_id = payment.id
      ) adjustments on true
      where payment.deal_id = p_deal_id
        and payment.contract_version = v_deal.current_contract_version;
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
    if v_reward.claimed_at is null then v_voided := v_reversal; end if;
    if v_reward.claimed_at is not null and v_reward.receiver_user_id is not null then
      select item.claim_id into v_claim_id
      from cosign_private.referral_claim_items item where item.reward_id = v_reward.id;
      if v_claim_id is not null then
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

revoke all on function cosign_private.refresh_referral_reward_for_deal(uuid)
  from public, anon, authenticated, service_role;
revoke all on function cosign_private.reconcile_referral_rewards_for_deal(uuid, bigint)
  from public, anon, authenticated, service_role;

comment on function cosign_private.refresh_referral_reward_for_deal(uuid) is
  'Creates deal-level referral rewards from every exact, verified, non-test payment cycle only after the deal has fully settled.';
comment on function cosign_private.reconcile_referral_rewards_for_deal(uuid, bigint) is
  'Reconciles deal-level referral commission and milestones across all installment obligations after a verified refund or finalized chargeback.';

commit;

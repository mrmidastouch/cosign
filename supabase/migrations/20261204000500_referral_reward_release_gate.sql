-- Serialize new reward availability and claims with the program kill switch.
begin;

create function cosign_private.lock_active_referral_reward_program()
returns boolean language plpgsql set search_path = '' as $$
begin
  perform 1 from cosign_private.referral_program_configuration configuration
    where configuration.singleton and configuration.program_enabled
      and configuration.launch_at <= pg_catalog.now()
      and configuration.refund_dispute_window_days is not null
    for share;
  return found;
end;
$$;
revoke all on function cosign_private.lock_active_referral_reward_program()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.release_eligible_referral_rewards(p_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_user_id is null or not cosign_private.lock_active_referral_reward_program() then
    return;
  end if;
  perform 1 from cosign_private.referral_codes code
    where code.owner_user_id = p_user_id and code.disabled_at is null
    for share;
  if not found then return; end if;

  update cosign_private.referral_rewards reward
    set status = 'available', available_at = pg_catalog.now()
    where reward.receiver_user_id = p_user_id
      and reward.status = 'pending'
      and reward.eligible_at <= pg_catalog.now();
end;
$$;

create or replace function public.claim_referral_rewards(p_request_id uuid, p_currency_code text)
returns table (claim_id uuid, amount_minor bigint, currency_code text)
language plpgsql security definer set search_path = '' as $$
declare
  v_user_id uuid := auth.uid();
  v_program_active boolean;
  v_claim_id uuid;
  v_claim_currency text;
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

  -- Existing receipts remain readable while a staff configuration change is
  -- in progress. New claims recheck idempotency after locking the account.
  select claim.id, claim.currency_code, claim.amount_minor into v_claim_id, v_claim_currency, v_amount
  from cosign_private.referral_claims claim
  where claim.user_id = v_user_id and claim.request_id = p_request_id;
  if v_claim_id is null then
    -- Match the staff configuration path's program-before-account order.
    v_program_active := cosign_private.lock_active_referral_reward_program();
    perform 1 from auth.users account where account.id = v_user_id for update;
    select claim.id, claim.currency_code, claim.amount_minor into v_claim_id, v_claim_currency, v_amount
    from cosign_private.referral_claims claim
    where claim.user_id = v_user_id and claim.request_id = p_request_id;
  end if;
  if v_claim_id is not null then
    if v_claim_currency <> p_currency_code then
      raise exception 'referral_claim_request_reused' using errcode = '22023';
    end if;
    return query select v_claim_id, v_amount, p_currency_code;
    return;
  end if;

  if not v_program_active then
    raise exception 'referral_program_not_available' using errcode = '55000';
  end if;
  perform 1 from cosign_private.referral_codes code
    where code.owner_user_id = v_user_id and code.disabled_at is null
    for share;
  if not found then raise exception 'referral_access_disabled' using errcode = '42501'; end if;

  -- Use the same release order as the dashboard before taking narrower
  -- claim locks, so a dashboard cannot wait on a currency held by a claim
  -- that is itself waiting to release rewards in another currency.
  perform cosign_private.release_eligible_referral_rewards(v_user_id);
  perform 1 from cosign_private.referral_rewards reward
  where reward.receiver_user_id = v_user_id and reward.currency_code = p_currency_code
    and reward.status in ('pending', 'available') for update;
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

commit;

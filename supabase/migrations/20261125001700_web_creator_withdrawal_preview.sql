begin;

-- Project only readiness for the owner. Quote creation and reservation still
-- run the authoritative policy, balance and owner checks under their locks.
create function public.get_my_creator_wallet_withdrawal_preview()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_policy cosign_private.creator_wallet_withdrawal_policy%rowtype;
  v_currencies jsonb;
begin
  perform cosign_private.require_complete_creator(v_owner);
  select * into v_policy from cosign_private.creator_wallet_withdrawal_policy policy where policy.singleton;
  if not coalesce(v_policy.withdrawals_enabled, false) or v_policy.provider_mode <> 'test' then
    return pg_catalog.jsonb_build_object('blocker', 'wallet_withdrawals_unavailable', 'currencies', '[]'::jsonb);
  end if;
  begin
    perform cosign_private.assert_creator_withdrawal_gates(v_owner);
  exception when object_not_in_prerequisite_state then
    if sqlerrm not in ('account_deletion_in_progress', 'stripe_payout_account_not_verified', 'verified_social_accounts_required') then
      raise;
    end if;
    return pg_catalog.jsonb_build_object('blocker', sqlerrm, 'currencies', '[]'::jsonb);
  end;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'currency_code', fee.currency_code, 'minimum_amount_minor', v_policy.minimum_amount_minor
  ) order by fee.currency_code), '[]'::jsonb) into v_currencies
  from cosign_private.creator_wallet_payout_fee_schedules fee
  where fee.verified_at is not null and fee.schedule_reference is not null;
  return pg_catalog.jsonb_build_object('blocker', case when pg_catalog.jsonb_array_length(v_currencies) = 0
    then 'processor_fee_schedule_unverified' end, 'currencies', v_currencies);
end;
$$;
revoke all on function public.get_my_creator_wallet_withdrawal_preview() from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_withdrawal_preview() to authenticated;

-- Read the exact row before retrying a write or asking to cancel a row from
-- the paginated history. Other owners' IDs and erased IDs yield no record.
create function public.get_my_creator_wallet_withdrawal_receipt(
  p_request_id uuid default null, p_withdrawal_id uuid default null
)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_record jsonb;
begin
  perform cosign_private.require_complete_creator(v_owner);
  if (p_request_id is null) = (p_withdrawal_id is null) then
    raise exception 'invalid_withdrawal_request' using errcode = '22023';
  end if;
  select pg_catalog.jsonb_build_object(
    'withdrawal_id', request.withdrawal_id, 'request_id', request.request_id, 'quote_id', request.quote_id,
    'status', request.status, 'payout_state', request.payout_state, 'currency_code', request.currency_code,
    'amount_minor', request.amount_minor, 'cosign_fee_minor', request.cosign_fee_minor,
    'stripe_fee_minor', request.stripe_fee_minor, 'payout_amount_minor', request.payout_amount_minor,
    'requested_at', request.requested_at, 'cancelled_at', request.cancelled_at
  ) into v_record
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.owner_user_id = v_owner
    and ((p_request_id is not null and request.request_id = p_request_id)
      or (p_withdrawal_id is not null and request.withdrawal_id = p_withdrawal_id));
  return v_record;
end;
$$;
revoke all on function public.get_my_creator_wallet_withdrawal_receipt(uuid,uuid) from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_withdrawal_receipt(uuid,uuid) to authenticated;

-- Retained records can lose their former owner after erasure. Use a
-- null-safe owner comparison in the existing idempotent request path.
create or replace function public.request_my_creator_wallet_withdrawal(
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
    if v_existing.owner_user_id is distinct from v_owner_user_id or v_existing.quote_id <> p_quote_id then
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

commit;

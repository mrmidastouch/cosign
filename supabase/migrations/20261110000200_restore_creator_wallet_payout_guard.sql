-- Keep withdrawal facts immutable for account erasure while retaining the
-- payout state transitions installed by 20261103000600. The account-erasure
-- migration must not replace the payout guard with a cancellation-only guard.
begin;

create or replace function cosign_private.guard_creator_wallet_withdrawal_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_valid_transition boolean := false;
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_history_is_immutable'
      using errcode = '55000';
  end if;

  -- Account erasure may detach the former owner, but it cannot alter any
  -- payout, fee, provider, timestamp, or status evidence in the same update.
  if old.owner_user_id is not null and new.owner_user_id is null
      and (
        not exists (
          select 1 from auth.users account where account.id = old.owner_user_id
        )
        or (
          cosign_private.account_deletion_redaction_context()
          and old.owner_user_id = v_erasure_owner
        )
      )
      and (pg_catalog.to_jsonb(new) - 'owner_user_id')
        = (pg_catalog.to_jsonb(old) - 'owner_user_id') then
    return new;
  end if;

  -- The owner cancellation RPC changes status/cancelled_at. Keep the matching
  -- internal payout state update atomic and constrained to an unstarted payout.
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
    raise exception 'creator_wallet_withdrawal_history_is_immutable'
      using errcode = '55000';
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
    raise exception 'creator_wallet_withdrawal_history_is_immutable'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_request()
  from public, anon, authenticated, service_role;

comment on function cosign_private.guard_creator_wallet_withdrawal_request() is
  'Allows only validated cancellation, provider payout state progression/retry, paid settlement, or exact owner detachment during account erasure.';

commit;

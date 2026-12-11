-- Keep the existing owner-bound exact receipt API and bring its projection in
-- line with the recent-history list after payout execution added settled fields.
-- This read stays independent of the list's 20-row page limit.

begin;

create or replace function public.get_my_creator_wallet_withdrawal_receipt(
  p_request_id uuid default null,
  p_withdrawal_id uuid default null
)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_owner uuid := auth.uid();
  v_record jsonb;
begin
  perform cosign_private.require_complete_creator(v_owner);
  if (p_request_id is null) = (p_withdrawal_id is null) then
    raise exception 'invalid_withdrawal_request' using errcode = '22023';
  end if;

  select pg_catalog.jsonb_build_object(
    'withdrawal_id', request.withdrawal_id,
    'request_id', request.request_id,
    'quote_id', request.quote_id,
    'currency_code', request.currency_code,
    'amount_minor', request.amount_minor,
    'cosign_fee_minor', request.cosign_fee_minor,
    'stripe_fee_minor', request.stripe_fee_minor,
    'payout_amount_minor', request.payout_amount_minor,
    'status', request.status,
    'payout_state', request.payout_state,
    'provider_error_code', request.provider_error_code,
    'requested_at', request.requested_at,
    'cancelled_at', request.cancelled_at,
    'paid_at', request.paid_at
  ) into v_record
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.owner_user_id = v_owner
    and ((p_request_id is not null and request.request_id = p_request_id)
      or (p_withdrawal_id is not null
        and request.withdrawal_id = p_withdrawal_id));

  return v_record;
end;
$$;

revoke all on function public.get_my_creator_wallet_withdrawal_receipt(uuid, uuid)
  from public, anon, service_role;
grant execute on function public.get_my_creator_wallet_withdrawal_receipt(uuid, uuid)
  to authenticated;

comment on function public.get_my_creator_wallet_withdrawal_receipt(uuid, uuid) is
  'Read-only owner-bound withdrawal receipt. Uses the same safe monetary, coarse payout-state, provider-error-code, cancellation-time, and payment-time projection as withdrawal history; provider object identifiers are never returned.';

commit;

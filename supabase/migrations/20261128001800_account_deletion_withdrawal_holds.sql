-- Return the same open withdrawal records counted by deletion preflight.
-- Do not require the withdrawal write gate or a completed Creator profile.
create function public.list_my_account_deletion_withdrawal_holds(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 21
)
returns table (
  entry_id uuid,
  occurred_at timestamptz,
  currency_code text,
  amount_minor bigint,
  payout_state text,
  payout_amount_minor bigint,
  cosign_fee_minor bigint,
  stripe_fee_minor bigint
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit not between 1 and 51
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_wallet_activity_page' using errcode = '22023';
  end if;

  return query
  select request.withdrawal_id, request.requested_at, request.currency_code,
    request.amount_minor, request.payout_state, request.payout_amount_minor,
    request.cosign_fee_minor, request.stripe_fee_minor
  from cosign_private.creator_wallet_withdrawal_requests request
  where request.owner_user_id = v_owner and request.status = 'requested'
    and (p_before_at is null or (request.requested_at, request.withdrawal_id) < (p_before_at, p_before_id))
  order by request.requested_at desc, request.withdrawal_id desc
  limit p_limit;
end;
$$;

revoke all on function public.list_my_account_deletion_withdrawal_holds(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_my_account_deletion_withdrawal_holds(timestamptz, uuid, integer)
  to authenticated;

comment on function public.list_my_account_deletion_withdrawal_holds(timestamptz, uuid, integer) is
  'Shows the signed-in owner the open withdrawals blocking deletion without provider identifiers or payout actions.';

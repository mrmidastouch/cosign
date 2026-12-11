begin;

create function public.get_my_referral_claim_receipts(p_request_ids uuid[])
returns table (request_id uuid, claim_id uuid, amount_minor bigint, currency_code text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_ids is null or pg_catalog.cardinality(p_request_ids) not between 1 and 20
      or pg_catalog.array_position(p_request_ids, null::uuid) is not null then
    raise exception 'invalid_referral_claim_receipt_request' using errcode = '22023';
  end if;

  return query
    select claim.request_id, claim.id, claim.amount_minor, claim.currency_code
    from cosign_private.referral_claims claim
    join cosign_private.creator_wallet_ledger_entries credit
      on credit.source_key = 'referral-claim:' || claim.id::text
      and credit.entry_type = 'referral_claim' and credit.referral_claim_id = claim.id
      and credit.owner_user_id = v_actor and credit.amount_minor = claim.amount_minor
      and credit.currency_code = claim.currency_code
    where claim.user_id = v_actor and claim.request_id = any(p_request_ids);
end;
$$;

revoke all on function public.get_my_referral_claim_receipts(uuid[])
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_referral_claim_receipts(uuid[]) to authenticated;

comment on function public.get_my_referral_claim_receipts(uuid[]) is
  'Reads the exact historical internal credit receipt for the authenticated claimant. Never releases or claims rewards.';

commit;

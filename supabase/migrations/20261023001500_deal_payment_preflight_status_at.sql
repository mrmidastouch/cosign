-- Expose the authoritative timestamp for the payment state shown in the
-- Creator Wallet. This adds read-only display data; it does not enable a
-- provider, move funds, create a balance, or authorize withdrawals.
drop function public.get_deal_payment_preflight(uuid);

create function public.get_deal_payment_preflight(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  obligation_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  can_create_obligation boolean,
  reason_code text,
  status_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_is_brand boolean;
  v_amount bigint;
  v_currency text;
  v_terms_supported boolean;
  v_can_create boolean := false;
  v_reason text;
  v_status_at timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_payment_query' using errcode = '22023';
  end if;
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and (
      deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = deal.brand_workspace_id
          and membership.user_id = v_actor and membership.revoked_at is null
      )
    );
  if v_deal.id is null then
    raise exception 'deal_payment_unavailable' using errcode = '42501';
  end if;
  v_is_brand := exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  );
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.deal_id = p_deal_id;
  if v_obligation.id is not null then
    v_status_at := case
      when v_obligation.funding_status = 'cleared'
        then v_obligation.processor_funds_cleared_at
      when v_obligation.funding_status = 'received'
        then v_obligation.processor_funds_received_at
      when v_obligation.funding_status = 'returned'
        then v_obligation.processor_funds_returned_at
      when v_obligation.submission_status = 'brand_reported_cancelled'
        then v_obligation.brand_submission_cancelled_at
      when v_obligation.submission_status = 'brand_reported_sent'
        then v_obligation.brand_submitted_at
      else v_obligation.created_at
    end;
    return query select v_deal.id, v_obligation.contract_version,
      v_obligation.amount_minor, v_obligation.currency_code,
      v_obligation.id, v_obligation.funding_status,
      v_obligation.submission_status, v_obligation.version, false,
      case when v_obligation.funding_status = 'not_received'
        then 'obligation_exists' else null end,
      v_status_at;
    return;
  end if;

  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    v_reason := 'signed_contract_required';
  else
    select terms.is_supported, terms.amount_minor, terms.currency_code
      into v_terms_supported, v_amount, v_currency
      from cosign_private.resolve_supported_deal_payment_terms(
        v_contract.commercial_terms
      ) terms;
  end if;
  if v_reason is null and not coalesce(v_terms_supported, false) then
    v_reason := 'unsupported_contract_payment_terms';
  elsif v_reason is null and v_deal.stage <> 'payment_due'::public.cosign_deal_stage then
    v_reason := 'deal_not_payment_due';
  elsif v_reason is null and not v_is_brand then
    v_reason := 'brand_action_required';
  elsif v_reason is null then
    v_can_create := true;
  end if;
  return query select v_deal.id, v_contract.version,
    case when v_contract.state = 'signed'::public.cosign_contract_state
      and v_contract.signed_at is not null
      and v_contract.legal_template_version is not null then v_amount else null end,
    case when v_contract.state = 'signed'::public.cosign_contract_state
      and v_contract.signed_at is not null
      and v_contract.legal_template_version is not null then v_currency else null end,
    null::uuid, null::text, null::text, null::integer, v_can_create, v_reason,
    null::timestamptz;
end;
$$;

revoke all on function public.get_deal_payment_preflight(uuid)
  from public, anon;
grant execute on function public.get_deal_payment_preflight(uuid)
  to authenticated;

comment on function public.get_deal_payment_preflight(uuid) is
  'Returns a scoped payment preflight and signed-contract amount, including the timestamp for the currently reported payment state, without creating an obligation or accepting client-supplied money values.';

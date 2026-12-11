-- Restore actor/request receipts for installment-aware obligation recording.
-- A historical receipt never creates a cycle or represents money movement.
begin;

create function public.get_my_deal_obligation_receipt(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_request_id uuid
)
returns table (
  request_id uuid,
  obligation_id uuid,
  deal_id uuid,
  contract_version integer
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_contract_version is null
      or p_expected_contract_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
  end if;
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);

  return query
    select receipt.request_id, obligation.id, obligation.deal_id, obligation.contract_version
    from cosign_private.deal_payment_requests receipt
    join public.deal_payment_obligations obligation on obligation.id = receipt.obligation_id
      and obligation.deal_id = receipt.deal_id and obligation.contract_version = receipt.expected_version
      and obligation.installment_sequence = 1
    where receipt.actor_user_id = v_actor and receipt.request_id = p_request_id
      and receipt.operation = 'create_obligation' and receipt.deal_id = p_deal_id
      and receipt.expected_version = p_expected_contract_version;
end;
$$;
revoke all on function public.get_my_deal_obligation_receipt(uuid, integer, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_deal_obligation_receipt(uuid, integer, uuid)
  to authenticated;

create or replace function public.create_deal_payment_obligation(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  funding_status text,
  submission_status text,
  payment_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_cycle record;
  v_obligation public.deal_payment_obligations%rowtype;
  v_first public.deal_payment_obligations%rowtype;
  v_receipt cosign_private.deal_payment_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_contract_version is null
      or p_expected_contract_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
  end if;
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
  where deal.id = p_deal_id for update;
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);

  select * into v_receipt from cosign_private.deal_payment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_receipt.operation <> 'create_obligation'
        or v_receipt.deal_id <> p_deal_id
        or v_receipt.expected_version <> p_expected_contract_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    select obligation.* into v_first from public.deal_payment_obligations obligation
      where obligation.id = v_receipt.obligation_id and obligation.deal_id = p_deal_id
        and obligation.contract_version = p_expected_contract_version
        and obligation.installment_sequence = 1;
    if not found then
      raise exception 'deal_payment_obligation_not_confirmed' using errcode = '55000';
    end if;
    return query select v_first.id, v_first.deal_id, v_first.contract_version,
      v_first.amount_minor, v_first.currency_code, v_first.funding_status,
      v_first.submission_status, v_first.version;
    return;
  end if;

  if v_deal.current_contract_version is distinct from p_expected_contract_version then
    raise exception 'deal_payment_contract_version_changed' using errcode = '40001';
  end if;
  if v_deal.stage not in ('payment_due', 'payment_in_progress') then
    raise exception 'deal_payment_not_due' using errcode = '55000';
  end if;
  if not exists (
    select 1 from cosign_private.deal_completion_requests request
    where request.deal_id = v_deal.id
      and request.operation = 'approve_completion'
      and request.resulting_stage = 'payment_due'
      and request.contract_version = p_expected_contract_version
      and request.payment_blocker is null
  ) then
    raise exception 'deal_completion_approval_required' using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
  where contract.deal_id = p_deal_id and contract.version = p_expected_contract_version
    and contract.state = 'signed'::public.cosign_contract_state
    and contract.signed_at is not null and contract.legal_template_version is not null;
  if v_contract.deal_id is null then
    raise exception 'deal_payment_signed_contract_required' using errcode = '55000';
  end if;
  for v_cycle in
    select cycle.installment_sequence
    from cosign_private.resolve_supported_deal_payment_cycles(
      v_contract.commercial_terms, p_deal_id
    ) cycle order by cycle.installment_sequence
  loop
    select obligation.* into v_obligation
    from cosign_private.create_signed_deal_payment_cycle(
      p_deal_id, p_expected_contract_version, v_cycle.installment_sequence, p_request_id
    ) obligation;
    if v_cycle.installment_sequence = 1 then v_first := v_obligation; end if;
  end loop;
  if v_first.id is null then
    raise exception 'unsupported_contract_payment_terms' using errcode = '55000';
  end if;
  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version
  ) values (
    v_actor, p_request_id, 'create_obligation', p_deal_id, p_expected_contract_version,
    v_first.id, v_first.version
  );
  return query select v_first.id, v_first.deal_id, v_first.contract_version,
    v_first.amount_minor, v_first.currency_code, v_first.funding_status,
    v_first.submission_status, v_first.version;
end;
$$;
revoke all on function public.create_deal_payment_obligation(uuid, integer, uuid)
  from public, anon, service_role;
grant execute on function public.create_deal_payment_obligation(uuid, integer, uuid)
  to authenticated;

commit;

-- Recover only the original party's exact request, and bind new completion
-- actions to the signed version the party reviewed. Existing callers retain
-- the original mark and approve RPCs.
begin;

create function public.get_my_deal_completion_receipt(
  p_deal_id uuid,
  p_operation text,
  p_request_id uuid,
  p_expected_contract_version integer default null
)
returns table (
  request_id uuid,
  operation text,
  deal_id uuid,
  resulting_stage public.cosign_deal_stage,
  current_stage public.cosign_deal_stage,
  contract_version integer,
  obligation_id uuid,
  payment_blocker text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null or p_operation is null
      or p_operation not in ('mark_complete', 'approve_completion')
      or p_expected_contract_version <= 0 then
    raise exception 'invalid_deal_completion_request' using errcode = '22023';
  end if;

  select deal.* into v_deal from public.deals deal where deal.id = p_deal_id;
  if not found or (p_operation = 'mark_complete' and v_deal.creator_user_id is distinct from v_actor)
      or (p_operation = 'approve_completion' and cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
      ) is not true) then
    raise exception 'deal_completion_unavailable' using errcode = '42501';
  end if;

  return query
    select receipt.request_id, receipt.operation, receipt.deal_id, receipt.resulting_stage,
      v_deal.stage, receipt.contract_version, receipt.obligation_id, receipt.payment_blocker
    from cosign_private.deal_completion_requests receipt
    where receipt.actor_user_id = v_actor and receipt.request_id = p_request_id
      and receipt.deal_id = p_deal_id and receipt.operation = p_operation
      and (p_expected_contract_version is null or receipt.contract_version = p_expected_contract_version);
end;
$$;
revoke all on function public.get_my_deal_completion_receipt(uuid, text, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_deal_completion_receipt(uuid, text, uuid, integer)
  to authenticated;

create function public.submit_my_deal_completion_action(
  p_deal_id uuid,
  p_operation text,
  p_request_id uuid,
  p_expected_contract_version integer
)
returns table (
  request_id uuid,
  operation text,
  deal_id uuid,
  resulting_stage public.cosign_deal_stage,
  current_stage public.cosign_deal_stage,
  contract_version integer,
  obligation_id uuid,
  payment_blocker text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_receipt record;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null or p_operation is null
      or p_operation not in ('mark_complete', 'approve_completion')
      or p_expected_contract_version is null or p_expected_contract_version <= 0 then
    raise exception 'invalid_deal_completion_request' using errcode = '22023';
  end if;

  -- Follow the original mutations' lock order. Keep the deal version stable
  -- through their existing stage, deliverable, permission and payment checks.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_receipt from public.get_my_deal_completion_receipt(
    p_deal_id, p_operation, p_request_id, p_expected_contract_version
  );
  if found then
    return query select v_receipt.request_id, v_receipt.operation, v_receipt.deal_id,
      v_receipt.resulting_stage, v_receipt.current_stage, v_receipt.contract_version,
      v_receipt.obligation_id, v_receipt.payment_blocker;
    return;
  end if;
  if exists (
    select 1 from cosign_private.deal_completion_requests receipt
    where receipt.actor_user_id = v_actor and receipt.request_id = p_request_id
  ) then
    raise exception 'deal_completion_request_conflict' using errcode = '23505';
  end if;

  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id for update;
  if not found or v_deal.current_contract_version is distinct from p_expected_contract_version then
    raise exception 'deal_completion_contract_changed' using errcode = '40001';
  end if;

  if p_operation = 'mark_complete' then
    return query select p_request_id, p_operation, result.deal_id, result.resulting_stage,
      result.current_stage, result.contract_version, null::uuid, null::text
    from public.mark_deal_completion(p_deal_id, 'in_progress', p_request_id) result;
  else
    if not exists (
      select 1 from cosign_private.deal_completion_requests receipt
      where receipt.deal_id = p_deal_id and receipt.actor_user_id = v_deal.creator_user_id
        and receipt.operation = 'mark_complete' and receipt.contract_version = p_expected_contract_version
    ) then
      raise exception 'deal_completion_creator_confirmation_required' using errcode = '55000';
    end if;
    return query select p_request_id, p_operation, result.deal_id, result.resulting_stage,
      result.current_stage, result.contract_version, result.obligation_id, result.payment_blocker
    from public.approve_deal_completion(p_deal_id, 'creator_marked_complete', p_request_id) result;
  end if;
end;
$$;
revoke all on function public.submit_my_deal_completion_action(uuid, text, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.submit_my_deal_completion_action(uuid, text, uuid, integer)
  to authenticated;

commit;

-- Project the current signed schedule as work assignments, without exposing
-- the full contract or creating payment obligations.
create function public.list_my_creator_deliverable_installments(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  installment_sequence integer,
  installment_count integer,
  due_on date,
  deliverable_ids uuid[]
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_deliverable_installment_request' using errcode = '22023';
  end if;
  if not exists (select 1 from public.deals deal
      where deal.id = p_deal_id and deal.creator_user_id = v_actor) then
    raise exception 'creator_deal_unavailable' using errcode = '42501';
  end if;

  return query
  select deal.id, contract.version, cycle.installment_sequence,
    pg_catalog.count(*) over ()::integer, cycle.installment_due_on, cycle.deliverable_ids
  from public.deals deal
  join public.contract_versions contract
    on contract.deal_id = deal.id and contract.version = deal.current_contract_version
  cross join lateral cosign_private.resolve_supported_deal_payment_cycles(
    contract.commercial_terms, deal.id) cycle
  where deal.id = p_deal_id and deal.creator_user_id = v_actor
    and contract.state in ('signed', 'completed_archive') and contract.signed_at is not null
    and cycle.installment_due_on is not null
  order by cycle.installment_sequence;
end;
$$;

revoke all on function public.list_my_creator_deliverable_installments(uuid)
  from public, anon, authenticated;
grant execute on function public.list_my_creator_deliverable_installments(uuid) to authenticated;

comment on function public.list_my_creator_deliverable_installments(uuid) is
  'Returns current signed installment dates and exact assigned items to the deal Creator. No prices, payment data, or writes.';

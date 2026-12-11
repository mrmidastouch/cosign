-- Make the signed work labels available under the same budget scope as the
-- payment schedule. Leave signatures and deliverable review history private.
create function public.list_my_deal_payment_cycle_work(
  p_deal_id uuid, p_contract_version integer
)
returns table (
  deal_id uuid,
  contract_version integer,
  installment_sequence integer,
  amount_minor bigint,
  currency_code text,
  due_on date,
  work_titles text[]
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_expected_cycles integer;
  v_terms jsonb;
  v_pinned_items jsonb;
  v_projected_cycles integer;
begin
  if p_contract_version is null or p_contract_version < 1 then
    raise exception 'invalid_deal_payment_query' using errcode = '22023';
  end if;

  select pg_catalog.count(*)::integer into v_expected_cycles
  from public.list_deal_payment_cycles(p_deal_id) cycle
  where cycle.contract_version = p_contract_version and cycle.installment_count > 1;
  if v_expected_cycles = 0 then return; end if;

  select contract.commercial_terms, brief.deliverable_items into v_terms, v_pinned_items
  from public.deals deal
  join public.contract_versions contract
    on contract.deal_id = deal.id and contract.version = deal.current_contract_version
  join public.campaigns campaign on campaign.id = deal.campaign_id
  join public.campaign_versions brief
    on brief.campaign_id = deal.campaign_id and brief.version = deal.campaign_version
  where deal.id = p_deal_id and contract.version = p_contract_version
    and brief.version <= campaign.published_version
    and contract.commercial_terms ->> 'campaign_id' = brief.campaign_id::text
    and contract.commercial_terms ->> 'campaign_version' = brief.version::text
    and contract.commercial_terms_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(contract.commercial_terms::text, 'UTF8')), 'hex'
    );
  if not found then
    raise exception 'signed_installment_work_unavailable' using errcode = '55000';
  end if;

  return query
  select p_deal_id, p_contract_version, cycle.installment_sequence,
    cycle.amount_minor, cycle.currency_code, cycle.installment_due_on,
    pg_catalog.array_agg(pinned.value ->> 'title' order by assigned.ordinal)
  from cosign_private.resolve_supported_deal_payment_cycles(v_terms, p_deal_id) cycle
  cross join lateral pg_catalog.unnest(cycle.deliverable_ids) with ordinality as assigned(id, ordinal)
  join public.deal_deliverables item on item.id = assigned.id and item.deal_id = p_deal_id
  cross join lateral pg_catalog.jsonb_array_elements(v_pinned_items) as pinned(value)
  where pinned.value ->> 'id' = item.campaign_item_id::text
    and pg_catalog.char_length(pinned.value ->> 'title') <= 120
    and pg_catalog.btrim(pinned.value ->> 'title') <> ''
  group by cycle.installment_sequence, cycle.amount_minor, cycle.currency_code,
    cycle.installment_due_on, cycle.deliverable_ids
  having pg_catalog.count(*) = pg_catalog.cardinality(cycle.deliverable_ids)
    and pg_catalog.count(distinct item.id) = pg_catalog.cardinality(cycle.deliverable_ids)
  order by cycle.installment_sequence;

  get diagnostics v_projected_cycles = row_count;
  if v_projected_cycles <> v_expected_cycles then
    raise exception 'signed_installment_work_unavailable' using errcode = '55000';
  end if;
end;
$$;

revoke all on function public.list_my_deal_payment_cycle_work(uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.list_my_deal_payment_cycle_work(uuid, integer) to authenticated;

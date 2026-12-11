-- PDF readers need the signed evidence and pinned work titles, not submission
-- or review history. Reuse the existing signed record's integrity and scope.
create function public.get_signed_deal_contract_copy(
  p_deal_id uuid, p_contract_version integer
)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_signed record;
  v_terms jsonb;
  v_installments jsonb;
  v_assigned_ids uuid[];
  v_titles jsonb := '[]'::jsonb;
  v_mapped_count integer;
begin
  if p_contract_version is null or p_contract_version < 1 then
    raise exception 'invalid_deal_contract_request' using errcode = '22023';
  end if;

  select * into strict v_signed from public.get_signed_deal_contract_record(p_deal_id);
  if v_signed.contract_version <> p_contract_version then
    raise exception 'signed_contract_version_changed' using errcode = '55000';
  end if;

  v_terms := v_signed.commercial_terms_json::jsonb;
  v_installments := coalesce(nullif(v_terms #> '{draft_terms,payment_installments}', 'null'::jsonb), '[]'::jsonb);
  if pg_catalog.jsonb_typeof(v_installments) <> 'array' then
    raise exception 'signed_contract_assignments_unavailable' using errcode = '55000';
  end if;
  if pg_catalog.jsonb_array_length(v_installments) > 0 then
    if exists (
      select 1 from pg_catalog.jsonb_array_elements(v_installments) as installment(value)
      where pg_catalog.jsonb_typeof(installment.value -> 'deliverable_ids') is distinct from 'array'
    ) then
      raise exception 'signed_contract_assignments_unavailable' using errcode = '55000';
    end if;
    select pg_catalog.array_agg(distinct assigned.id::uuid) into v_assigned_ids
    from pg_catalog.jsonb_array_elements(v_installments) as installment(value)
    cross join lateral pg_catalog.jsonb_array_elements_text(installment.value -> 'deliverable_ids') as assigned(id);

    select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'deliverable_id', item.id, 'title', pinned.value ->> 'title'
    ) order by item.position, item.id), '[]'::jsonb), pg_catalog.count(distinct item.id)::integer
    into v_titles, v_mapped_count
    from public.deals deal
    join public.campaigns campaign on campaign.id = deal.campaign_id
    join public.campaign_versions brief
      on brief.campaign_id = deal.campaign_id and brief.version = deal.campaign_version
    join public.deal_deliverables item on item.deal_id = deal.id
    cross join lateral pg_catalog.jsonb_array_elements(brief.deliverable_items) as pinned(value)
    where deal.id = p_deal_id and item.id = any(v_assigned_ids)
      and brief.version <= campaign.published_version
      and v_terms ->> 'campaign_id' = brief.campaign_id::text
      and v_terms ->> 'campaign_version' = brief.version::text
      and pinned.value ->> 'id' = item.campaign_item_id::text
      and pg_catalog.char_length(pg_catalog.btrim(pinned.value ->> 'title')) between 1 and 120;

    if coalesce(pg_catalog.cardinality(v_assigned_ids), 0) not between 1 and 50
        or v_mapped_count <> pg_catalog.cardinality(v_assigned_ids)
        or pg_catalog.jsonb_array_length(v_titles) <> v_mapped_count then
      raise exception 'signed_contract_assignments_unavailable' using errcode = '55000';
    end if;
  end if;

  return pg_catalog.jsonb_build_object(
    'record', pg_catalog.to_jsonb(v_signed), 'assigned_deliverables', v_titles
  );
exception when invalid_parameter_value or invalid_text_representation then
  if sqlerrm = 'invalid_deal_contract_request' then raise; end if;
  raise exception 'signed_contract_assignments_unavailable' using errcode = '55000';
end;
$$;

revoke all on function public.get_signed_deal_contract_copy(uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.get_signed_deal_contract_copy(uuid, integer) to authenticated;

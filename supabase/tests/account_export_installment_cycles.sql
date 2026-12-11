-- Disposable-only regression for the owner-visible materialized payment
-- schedule. Uses the synthetic signed installment deal left by the preceding
-- brand_contract_payment_installments.sql fixture.
begin;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000100', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_export jsonb;
  v_obligations jsonb;
  v_utc_today constant date :=
    (pg_catalog.clock_timestamp() at time zone 'UTC')::date;
  v_deal_id uuid := '97000000-0000-0000-0000-000000000100';
  v_deliverable_one uuid := '99000000-0000-0000-0000-000000000100';
  v_deliverable_two uuid := '99000000-0000-0000-0000-000000000101';
begin
  v_export := public.export_my_account_data(
    'b7150000-0000-4000-8000-000000000001');
  v_obligations := v_export #> '{data,payment_obligations}';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-07.v2'
      or pg_catalog.jsonb_array_length(v_obligations) <> 2 then
    raise exception 'installment obligations are missing from the Creator export';
  end if;

  if not exists (
    select 1 from pg_catalog.jsonb_array_elements(v_obligations) item(value)
    where item.value ->> 'deal_id' = v_deal_id::text
      and item.value ->> 'installment_sequence' = '1'
      and item.value ->> 'payment_cycle_schedule' = 'weekly'
      and item.value ->> 'installment_due_on' =
        (v_utc_today + 7)::text
      and item.value -> 'deliverable_ids' = pg_catalog.to_jsonb(array[v_deliverable_one])
  ) or not exists (
    select 1 from pg_catalog.jsonb_array_elements(v_obligations) item(value)
    where item.value ->> 'deal_id' = v_deal_id::text
      and item.value ->> 'installment_sequence' = '2'
      and item.value ->> 'payment_cycle_schedule' = 'weekly'
      and item.value ->> 'installment_due_on' =
        (v_utc_today + 14)::text
      and item.value -> 'deliverable_ids' = pg_catalog.to_jsonb(array[v_deliverable_two])
  ) then
    raise exception 'exported installment schedule differs from signed cycle data';
  end if;

  if v_obligations::text like '%stripe%'
      or v_obligations::text like '%provider_account%'
      or (v_obligations -> 0) ? 'processor_payment_id' then
    raise exception 'payment export leaked provider identifiers';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_installment_cycles PASS' as result;

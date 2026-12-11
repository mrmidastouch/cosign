-- Reuse the signed two-installment deal and an owner-visible unsigned deal.
-- This test runs only on the disposable ordered migration fixture.
begin;

select pg_catalog.set_config('cosign.test.installment_obligations_before',
  (select count(*)::text from public.deal_payment_obligations), true);
select pg_catalog.set_config('cosign.test.installment_audits_before',
  (select count(*)::text from public.audit_events), true);

do $$
begin
  if has_function_privilege('anon', 'public.list_my_creator_deliverable_installments(uuid)', 'execute') then
    raise exception 'Anonymous actors can read signed installment assignments';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000100', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal constant uuid := '97000000-0000-0000-0000-000000000100';
  v_today constant date := (pg_catalog.clock_timestamp() at time zone 'UTC')::date;
  v_expected jsonb := pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object('deal_id', v_deal, 'contract_version', 2,
      'installment_sequence', 1, 'installment_count', 2, 'due_on', v_today + 7,
      'deliverable_ids', array['99000000-0000-0000-0000-000000000100'::uuid]),
    pg_catalog.jsonb_build_object('deal_id', v_deal, 'contract_version', 2,
      'installment_sequence', 2, 'installment_count', 2, 'due_on', v_today + 14,
      'deliverable_ids', array['99000000-0000-0000-0000-000000000101'::uuid]));
  v_actual jsonb;
begin
  select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(row) order by row.installment_sequence)
    into v_actual from public.list_my_creator_deliverable_installments(v_deal) row;
  if v_actual is distinct from v_expected then
    raise exception 'The signed plan projection differed from the exact expected dates and work';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000026', true);
do $$
begin
  begin
    perform public.list_my_creator_deliverable_installments('97000000-0000-0000-0000-000000000100');
    raise exception 'A non-Creator party received Creator-only assignment data';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_deal_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('cosign.test.unsigned_assignment_deal', deal.id::text, true),
       pg_catalog.set_config('request.jwt.claim.sub', deal.creator_user_id::text, true)
from public.deals deal
join public.contract_versions contract
  on contract.deal_id = deal.id and contract.version = deal.current_contract_version
where contract.state = 'draft_generated' and deal.creator_user_id is not null
order by deal.id limit 1;
set local role authenticated;
do $$
declare
  v_deal uuid := nullif(current_setting('cosign.test.unsigned_assignment_deal', true), '')::uuid;
begin
  if v_deal is null then raise exception 'No matching unsigned test fixture'; end if;
  if exists (select 1 from public.list_my_creator_deliverable_installments(v_deal)) then
    raise exception 'An unsigned deal exposed installment assignments';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*)::text from public.deal_payment_obligations) is distinct from
        current_setting('cosign.test.installment_obligations_before')
      or (select count(*)::text from public.audit_events) is distinct from
        current_setting('cosign.test.installment_audits_before') then
    raise exception 'Reading assignments had a payment or audit side effect';
  end if;
end;
$$;
rollback;
select 'creator_deliverable_installment_assignments PASS' as result;

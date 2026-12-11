-- Run after 20261101000300 on the disposable database built by
-- scripts/test-campaign-migrations.sh. The extra returned obligation exists
-- only inside this transaction and is rolled back at the end.

do $$
begin
  if has_function_privilege(
        'anon', 'public.get_brand_payment_obligation_summary(uuid)', 'execute'
      )
      or not has_function_privilege(
        'authenticated', 'public.get_brand_payment_obligation_summary(uuid)', 'execute'
      ) then
    raise exception 'Brand payment summary grants are too broad or missing';
  end if;

  if not exists (
    select 1 from pg_catalog.pg_proc proc
    where proc.oid = 'public.get_brand_payment_obligation_summary(uuid)'::regprocedure
      and proc.prosecdef
      and 'search_path=""' = any(coalesce(proc.proconfig, array[]::text[]))
  ) then
    raise exception 'Brand payment summary must be SECURITY DEFINER with an empty search_path';
  end if;
end;
$$;

begin;
do $$
declare
  v_workspace uuid;
  v_deal uuid;
  v_contract_version integer;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  -- This signed, contract-backed unsupported-schedule deal is created by
  -- deal_payment_obligations.sql. The synthetic returned evidence is only for
  -- testing the summary projection and is rolled back below.
  select deal.brand_workspace_id, deal.id, contract.version
    into v_workspace, v_deal, v_contract_version
  from public.deals deal
  join public.contract_versions contract on contract.deal_id = deal.id
  where deal.id = '97000000-0000-0000-0000-000000000097'
    and contract.version = 1
    and not exists (
      select 1 from public.deal_payment_obligations existing
      where existing.deal_id = deal.id
    )
  limit 1;
  if v_workspace is null then
    raise exception 'Brand payment summary returned-funds fixture deal is unavailable';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_workspace
      and membership.user_id = '00000000-0000-0000-0000-000000000006'
      and membership.revoked_at is null
  ) then
    raise exception 'Brand payment summary owner fixture is not an active member';
  end if;
  perform pg_catalog.set_config(
    'cosign.test.brand_payment_workspace', v_workspace::text, true
  );

  insert into public.deal_payment_obligations (
    deal_id, contract_version, amount_minor, currency_code, funding_status,
    created_by_user_id, processor_funds_received_at,
    processor_funds_returned_at
  ) values (
    v_deal, v_contract_version, 12500, 'USD', 'returned',
    '00000000-0000-0000-0000-000000000006', v_now, v_now
  );

  -- A live member may read the same workspace summary regardless of role.
  insert into auth.users (id) values ('00000000-0000-0000-0000-000000000003')
  on conflict (id) do nothing;
  insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
  values (v_workspace, '00000000-0000-0000-0000-000000000003', 'editor', null)
  on conflict (workspace_id, user_id) do update
    set role = 'editor', revoked_at = null;
end;
$$;

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true
);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_payment_workspace')::uuid;
  v_mismatches integer;
begin
  with expected as (
    select obligation.currency_code,
      pg_catalog.count(*) filter (
        where obligation.funding_status = 'not_received'
      )::integer as awaiting_receipt_count,
      coalesce(pg_catalog.sum(obligation.amount_minor) filter (
        where obligation.funding_status = 'not_received'
      ), 0)::text as awaiting_receipt_amount_minor,
      pg_catalog.count(*) filter (
        where obligation.funding_status = 'returned'
      )::integer as returned_count,
      coalesce(pg_catalog.sum(obligation.amount_minor) filter (
        where obligation.funding_status = 'returned'
      ), 0)::text as returned_amount_minor
    from public.deal_payment_obligations obligation
    join public.deals deal on deal.id = obligation.deal_id
    where deal.brand_workspace_id = v_workspace
      and obligation.funding_status in ('not_received', 'returned')
    group by obligation.currency_code
  ), actual as (
    select * from public.get_brand_payment_obligation_summary(v_workspace)
  )
  select pg_catalog.count(*)::integer into v_mismatches
  from expected full join actual using (currency_code)
  where expected.currency_code is null or actual.currency_code is null
    or expected.awaiting_receipt_count is distinct from actual.awaiting_receipt_count
    or expected.awaiting_receipt_amount_minor is distinct from actual.awaiting_receipt_amount_minor
    or expected.returned_count is distinct from actual.returned_count
    or expected.returned_amount_minor is distinct from actual.returned_amount_minor;
  if v_mismatches <> 0 then
    raise exception 'Brand payment summary omitted or miscounted an obligation';
  end if;

  if not exists (
    select 1 from public.get_brand_payment_obligation_summary(v_workspace) summary
    where summary.currency_code = 'USD'
      and summary.returned_count >= 1
      and summary.returned_amount_minor::numeric >= 12500
  ) then
    raise exception 'Brand payment summary omitted returned funds';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true
);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_payment_workspace')::uuid;
begin
  if not exists (
    select 1 from public.get_brand_payment_obligation_summary(v_workspace)
    where currency_code = 'USD' and returned_count >= 1
  ) then
    raise exception 'Active Brand member cannot read its payment summary';
  end if;
end;
$$;
reset role;

-- The workspace identifier alone does not authorize unrelated accounts.
select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true
);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_payment_workspace')::uuid;
begin
  begin
    perform 1 from public.get_brand_payment_obligation_summary(v_workspace);
    raise exception 'Non-member read the Brand payment summary';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_payment_summary_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '', true);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_payment_workspace')::uuid;
begin
  begin
    perform 1 from public.get_brand_payment_obligation_summary(v_workspace);
    raise exception 'Unauthenticated caller read the Brand payment summary';
  exception when SQLSTATE '28000' then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
end;
$$;
reset role;
rollback;

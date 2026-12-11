-- Run after 20261104000400_brand_business_verification_gate.sql in the
-- disposable database assembled by test-campaign-migrations.sh.

do $$
begin
  if (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'brand_business_verifications') is not true
      or (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'brand_business_verification_events') is not true
      or has_table_privilege('authenticated',
        'cosign_private.brand_business_verifications', 'select,insert,update,delete')
      or has_table_privilege('service_role',
        'cosign_private.brand_business_verification_events', 'select,insert,update,delete')
      or has_function_privilege('anon',
        'public.get_my_brand_business_verification_status(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_brand_business_verification_status(uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.record_brand_business_verification_provider_result(text,text,uuid,text,text,timestamp with time zone,text)',
        'execute')
      or not has_function_privilege('service_role',
        'public.record_brand_business_verification_provider_result(text,text,uuid,text,text,timestamp with time zone,text)',
        'execute') then
    raise exception 'Brand business verification grants or RLS are wrong';
  end if;
end;
$$;

select pg_catalog.set_config('cosign.test.brand_verification_workspace', (
  select deal.brand_workspace_id::text
  from public.deals deal
  where deal.id = '97000000-0000-0000-0000-000000000098'
), false);
select pg_catalog.set_config('cosign.test.brand_verification_obligation', (
  select obligation.id::text
  from public.deal_payment_obligations obligation
  where obligation.deal_id = '97000000-0000-0000-0000-000000000098'
), false);

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_status text;
begin
  select status into v_status
  from public.get_my_brand_business_verification_status(
    current_setting('cosign.test.brand_verification_workspace')::uuid
  );
  if v_status is distinct from 'not_started' then
    raise exception 'new Brand workspace must start in not_started verification state';
  end if;

  begin
    perform * from public.quote_my_stripe_test_payment_intent(
      current_setting('cosign.test.brand_verification_obligation')::uuid
    );
    raise exception 'Brand without verification prepared a Test payment quote';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_business_verification_required' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_verification_workspace')::uuid;
  v_occurred_at timestamptz := pg_catalog.clock_timestamp();
  v_conflict_rejected boolean := false;
begin
  perform public.record_brand_business_verification_provider_result(
    'stripe_test', 'evt_business_review_001', v_workspace,
    'biz_review_001', 'under_review', v_occurred_at, pg_catalog.repeat('a', 64)
  );
  -- An exact provider retry is harmless.
  perform public.record_brand_business_verification_provider_result(
    'stripe_test', 'evt_business_review_001', v_workspace,
    'biz_review_001', 'under_review', v_occurred_at, pg_catalog.repeat('a', 64)
  );
  -- A late event is recorded but cannot roll the current state backward.
  perform public.record_brand_business_verification_provider_result(
    'stripe_test', 'evt_business_pending_000', v_workspace,
    'biz_review_001', 'pending', v_occurred_at - interval '1 minute', pg_catalog.repeat('b', 64)
  );
  begin
    perform public.record_brand_business_verification_provider_result(
      'stripe_test', 'evt_business_review_001', v_workspace,
      'biz_review_001', 'verified', v_occurred_at, pg_catalog.repeat('c', 64)
    );
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_business_verification_event_conflict' then raise; end if;
    v_conflict_rejected := true;
  end;
  if not v_conflict_rejected then
    raise exception 'conflicting retry reused a provider event ID';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_status text;
begin
  select status into v_status
  from public.get_my_brand_business_verification_status(
    current_setting('cosign.test.brand_verification_workspace')::uuid
  );
  if v_status is distinct from 'under_review' then
    raise exception 'late provider event rolled business verification backward';
  end if;
  begin
    perform * from public.quote_my_stripe_test_payment_intent(
      current_setting('cosign.test.brand_verification_obligation')::uuid
    );
    raise exception 'under-review Brand prepared a Test payment quote';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_business_verification_required' then raise; end if;
  end;
end;
$$;
reset role;

-- All verification fixture rows are disposable; no status is set to verified.
delete from cosign_private.brand_business_verifications
where workspace_id = current_setting('cosign.test.brand_verification_workspace')::uuid;
delete from cosign_private.brand_business_verification_events
where workspace_id = current_setting('cosign.test.brand_verification_workspace')::uuid;

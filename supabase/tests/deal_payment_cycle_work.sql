-- Included inside the rollback-only signed agreement fixture after it signs.
do $$
declare
  v_fixture constant jsonb := current_setting('cosign.test.signed_installment_fixture')::jsonb;
  v_deal constant uuid := (v_fixture ->> 'deal_id')::uuid;
  v_budget constant uuid := (v_fixture ->> 'budget_editor')::uuid;
  v_creator constant uuid := (v_fixture ->> 'creator')::uuid;
  v_due constant date := (v_fixture ->> 'first_due_on')::date;
  v_actor uuid;
  v_actual jsonb;
  v_expected constant jsonb := pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object('deal_id', v_deal, 'contract_version', 2, 'installment_sequence', 1,
      'amount_minor', 5000, 'currency_code', 'USD', 'due_on', v_due,
      'work_titles', array['Published product demo']),
    pg_catalog.jsonb_build_object('deal_id', v_deal, 'contract_version', 2, 'installment_sequence', 2,
      'amount_minor', 5001, 'currency_code', 'USD', 'due_on', v_due + 7,
      'work_titles', array['Published product demo', 'Published final edit'])
  );
  v_audits bigint;
  v_obligations bigint;
  v_notices bigint;
  v_submissions bigint;
  v_signed_contract jsonb;
  v_invalid_work text;
begin
  if not has_function_privilege('authenticated', 'public.list_my_deal_payment_cycle_work(uuid,integer)', 'execute')
      or has_function_privilege('anon', 'public.list_my_deal_payment_cycle_work(uuid,integer)', 'execute')
      or has_function_privilege('service_role', 'public.list_my_deal_payment_cycle_work(uuid,integer)', 'execute') then
    raise exception 'Payment cycle work requires its authenticated party guard';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  -- Restore the signed workflow size and the budget grant. Keep the mutable
  -- title rename from the PDF regression so it must not win here either.
  delete from public.deal_deliverables where deal_id = v_deal
    and campaign_item_id = (v_fixture ->> 'extra_brief_item')::uuid;
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values ((v_fixture ->> 'workspace_id')::uuid, v_budget, (v_fixture ->> 'campaign_id')::uuid,
          (v_fixture ->> 'brand_owner')::uuid);
  if (select count(*) from public.deal_deliverables where deal_id = v_deal) <> 2
      or not exists (select 1 from public.deal_deliverables
        where deal_id = v_deal and title = 'Renamed mutable workflow label') then
    raise exception 'Fixture did not keep exactly the signed work rows and the mutable rename';
  end if;

  select count(*) into v_audits from public.audit_events;
  select count(*) into v_obligations from public.deal_payment_obligations;
  select count(*) into v_notices from public.in_app_notifications;
  select count(*) into v_submissions from public.deal_deliverable_submissions;
  select pg_catalog.to_jsonb(contract) into strict v_signed_contract
  from public.contract_versions contract where contract.deal_id = v_deal and contract.version = 2;

  set local role authenticated;
  foreach v_actor in array array[v_creator, v_budget] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_actor::text, true);
    select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(cycle) order by cycle.installment_sequence) into v_actual
    from public.list_my_deal_payment_cycle_work(v_deal, 2) cycle;
    if v_actual is distinct from v_expected then
      raise exception 'An eligible party did not get exactly the pinned labels, schedule, and no private fields';
    end if;
    if exists (select 1 from public.list_my_deal_payment_cycle_work(v_deal, 1)) then
      raise exception 'The cycle work reader substituted the current agreement for an old version';
    end if;
  end loop;

  begin
    perform * from public.list_deal_deliverables(v_deal);
    raise exception 'The budget-only actor gained access to workflow data';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_fixture ->> 'outsider', true);
  begin
    perform * from public.list_my_deal_payment_cycle_work(v_deal, 2);
    raise exception 'An unrelated actor received signed work labels';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
  reset role;

  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  delete from public.brand_workspace_campaign_assignments
  where workspace_id = (v_fixture ->> 'workspace_id')::uuid
    and user_id = v_budget and campaign_id = (v_fixture ->> 'campaign_id')::uuid;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_budget::text, true);
  set local role authenticated;
  begin
    perform * from public.list_my_deal_payment_cycle_work(v_deal, 2);
    raise exception 'Revoking the campaign assignment left signed payment work visible';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
  reset role;

  if (select count(*) from public.audit_events) <> v_audits
      or (select count(*) from public.deal_payment_obligations) <> v_obligations
      or (select count(*) from public.in_app_notifications) <> v_notices
      or (select count(*) from public.deal_deliverable_submissions) <> v_submissions
      or (select pg_catalog.to_jsonb(contract) from public.contract_versions contract
          where contract.deal_id = v_deal and contract.version = 2) is distinct from v_signed_contract then
    raise exception 'Payment cycle work reads changed contract, payment, notification, or audit state';
  end if;

  -- Each synthetic corruption runs in a subtransaction and is undone even
  -- when the strict reader correctly refuses it.
  foreach v_invalid_work in array array['terms hash', 'pinned work mapping'] loop
    begin
      perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
      if v_invalid_work = 'terms hash' then
        alter table public.contract_versions disable trigger contract_versions_lifecycle_guard;
        update public.contract_versions set commercial_terms_sha256 = pg_catalog.repeat('0', 64)
        where deal_id = v_deal and version = 2;
        alter table public.contract_versions enable trigger contract_versions_lifecycle_guard;
      else
        update public.deal_deliverables set campaign_item_id = pg_catalog.gen_random_uuid()
        where id = (v_fixture ->> 'second_deliverable')::uuid;
      end if;
      perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
      set local role authenticated;
      begin
        perform * from public.list_my_deal_payment_cycle_work(v_deal, 2);
        raise exception 'Payment cycle work accepted damaged %', v_invalid_work;
      exception when object_not_in_prerequisite_state then
        if sqlerrm <> 'signed_installment_work_unavailable' then raise; end if;
      end;
      reset role;
      raise sqlstate 'TPC01' using message = 'Roll back synthetic corruption';
    exception when sqlstate 'TPC01' then null;
    end;
  end loop;
end;
$$;

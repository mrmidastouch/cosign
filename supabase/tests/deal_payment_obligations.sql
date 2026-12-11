-- Run after the campaign/deal migrations and 20261017000400 in the empty
-- disposable database assembled by test-campaign-migrations.sh.

do $$
begin
  if (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'public' and tablename = 'deal_payment_obligations') is not true
      or has_table_privilege('authenticated',
        'public.deal_payment_obligations', 'insert,update,delete')
      or has_table_privilege('anon',
        'public.deal_payment_obligations', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_payment_events', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_payment_requests', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_completion_requests', 'select,insert,update,delete')
      or has_function_privilege('anon',
        'public.create_deal_payment_obligation(uuid,integer,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.create_deal_payment_obligation(uuid,integer,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.mark_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.mark_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.apply_verified_deal_payment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text)',
        'execute')
      or has_function_privilege('anon',
        'public.apply_verified_deal_payment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text)',
        'execute')
      or not has_function_privilege('service_role',
        'public.apply_verified_deal_payment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text)',
        'execute') then
    raise exception 'payment obligation grants or RLS are wrong';
  end if;
  if exists (select 1 from cosign_private.deal_payment_provider_adapters
      where verified_events_enabled) then
    raise exception 'migration unexpectedly enabled a payment provider';
  end if;
end;
$$;

-- Use campaign/deal fixtures created earlier. These synthetic signatures and
-- completion transitions exist only in the disposable PostgreSQL test DB.
select set_config('cosign.test.payment_deal_funded', (
  select deal.id::text from public.deals deal
  join public.campaign_applications application
    on application.id = deal.application_id
  where application.creator_user_id = '00000000-0000-0000-0000-000000000001'
    and application.state = 'accepted'
    and application.campaign_id = (
      select campaign.id from public.campaigns campaign
      where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001'
    )
), false);
select set_config('cosign.test.payment_deal_returned', (
  select deal.id::text from public.deals deal
  where deal.application_id = '96000000-0000-0000-0000-000000000007'
), false);
begin;
set constraints deals_current_contract_version_fk deferred;
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000097');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000097', 'creator',
  'creator_ninetyseven', 'Creator Ninety Seven',
  '00000000-0000-0000-0000-000000000097', pg_catalog.clock_timestamp()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000097',
  '10000000-0000-0000-0000-000000000097'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
) select
  '96000000-0000-0000-0000-000000000097', deal.campaign_id,
  deal.campaign_version, '00000000-0000-0000-0000-000000000097',
  '10000000-0000-0000-0000-000000000097', 'accepted',
  'Unsupported payment schedule completion fixture'
  from public.deals deal
  where deal.id = current_setting('cosign.test.payment_deal_funded')::uuid;
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
) select
  '97000000-0000-0000-0000-000000000097', application.id,
  application.campaign_id, application.campaign_version,
  deal.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'in_progress', 1,
  '00000000-0000-0000-0000-000000000006'
  from public.campaign_applications application
  join public.deals deal
    on deal.id = current_setting('cosign.test.payment_deal_funded')::uuid
  where application.id = '96000000-0000-0000-0000-000000000097';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  '97000000-0000-0000-0000-000000000097', 1, 'signed',
  pg_catalog.jsonb_build_object(
    'flat_pay_minor', 12500, 'currency_code', 'USD',
    'commission_terms', null,
    'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'weekly')
  ), 'local-payment-unsupported-fixture-v1',
  '00000000-0000-0000-0000-000000000006',
  pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp()
);
select set_config('cosign.test.payment_deal_unsupported',
  '97000000-0000-0000-0000-000000000097', false);
commit;
update public.deals set stage = case
    when id = current_setting('cosign.test.payment_deal_funded')::uuid
      then 'in_progress'::public.cosign_deal_stage
    else 'payment_due'::public.cosign_deal_stage end
  where id in (
    current_setting('cosign.test.payment_deal_funded')::uuid,
    current_setting('cosign.test.payment_deal_returned')::uuid
  );
update public.contract_versions set
  commercial_terms = commercial_terms || pg_catalog.jsonb_build_object(
    'flat_pay_minor', 12500, 'currency_code', 'USD',
    'commission_terms', null,
    'draft_terms', coalesce(commercial_terms->'draft_terms', '{}'::jsonb)
      || pg_catalog.jsonb_build_object('payment_schedule', 'on_completion')
  ),
  state = 'signed',
  legal_template_version = 'local-payment-fixture-v1',
  sent_at = coalesce(sent_at, pg_catalog.clock_timestamp()),
  signed_at = pg_catalog.clock_timestamp()
  where deal_id in (
    current_setting('cosign.test.payment_deal_funded')::uuid,
    current_setting('cosign.test.payment_deal_returned')::uuid
  );
insert into public.deal_deliverables (
  deal_id, campaign_item_id, position, title
) values (
  current_setting('cosign.test.payment_deal_unsupported')::uuid,
  '98000000-0000-0000-0000-000000000008', 1,
  'Unapproved completion fixture'
);

-- A signed fee is only eligible for a payment obligation after the Creator
-- submits completion and the Brand explicitly approves it.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_preflight record;
  v_signed_amount bigint;
  v_signed_currency text;
  v_deal uuid := current_setting('cosign.test.payment_deal_returned')::uuid;
begin
  select (contract.commercial_terms ->> 'flat_pay_minor')::bigint,
      contract.commercial_terms ->> 'currency_code'
    into v_signed_amount, v_signed_currency
    from public.deals deal
    join public.contract_versions contract
      on contract.deal_id = deal.id
        and contract.version = deal.current_contract_version
    where deal.id = v_deal;
  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found or not v_preflight.can_create_obligation
      or v_preflight.reason_code is not null
      or v_preflight.contract_version <> 1
      or v_preflight.amount_minor <> v_signed_amount
      or v_preflight.currency_code <> v_signed_currency
      or v_preflight.obligation_id is not null then
    raise exception 'Brand preflight did not use signed contract terms';
  end if;
  begin
    perform public.create_deal_payment_obligation(
      v_deal, 999, 'f2000000-0000-0000-0000-000000000001'
    );
    raise exception 'stale contract version created an obligation';
  exception when serialization_failure then
    if sqlerrm <> 'deal_payment_contract_version_changed' then raise; end if;
  end;
end;
$$;
reset role;

-- The Creator can read the signed fee while work is in progress, but cannot
-- create the Brand's payment obligation before explicit completion approval.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_preflight record;
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
begin
  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found or v_preflight.can_create_obligation
      or v_preflight.reason_code <> 'deal_not_payment_due'
      or v_preflight.amount_minor <> 12500
      or v_preflight.currency_code <> 'USD' then
    raise exception 'Creator preflight did not gate payment on Brand approval';
  end if;
end;
$$;
reset role;

-- Brand cannot approve before the Creator's completion request. The Creator
-- can mark completion only from in_progress, and exact retries return the
-- committed state without another audit entry.
set role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
do $$
begin
  begin
    perform public.mark_deal_completion(
      current_setting('cosign.test.payment_deal_funded')::uuid,
      'in_progress', 'f2000000-0000-0000-0000-000000000003'
    );
    raise exception 'Brand marked Creator completion';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
  end;
  begin
    perform public.approve_deal_completion(
      current_setting('cosign.test.payment_deal_funded')::uuid,
      'creator_marked_complete', 'f2000000-0000-0000-0000-000000000004'
    );
    raise exception 'Brand approved completion before the Creator marked it';
  exception when serialization_failure then
    if sqlerrm <> 'deal_completion_stage_changed' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
begin
  select * into v_first from public.mark_deal_completion(
    v_deal, 'in_progress', 'f2000000-0000-0000-0000-000000000005'
  );
  select * into v_retry from public.mark_deal_completion(
    v_deal, 'in_progress', 'f2000000-0000-0000-0000-000000000005'
  );
  if v_first.resulting_stage <> 'creator_marked_complete'
      or v_first.current_stage <> 'creator_marked_complete'
      or v_first.contract_version <> 1
      or v_retry.resulting_stage <> v_first.resulting_stage then
    raise exception 'Creator completion transition or retry failed';
  end if;
  begin
    perform public.approve_deal_completion(
      v_deal, 'creator_marked_complete',
      'f2000000-0000-0000-0000-000000000006'
    );
    raise exception 'Creator approved Brand completion';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_completion_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where subject_id = current_setting('cosign.test.payment_deal_funded')::uuid
        and action = 'deal_completion_marked') <> 1 then
    raise exception 'Creator completion audit was not written once';
  end if;
end;
$$;

-- A dispute blocks new completion approval, while an exact earlier Creator
-- request still returns its recorded outcome with the current deal stage.
update public.deals set stage = 'brand_dispute'
  where id = current_setting('cosign.test.payment_deal_funded')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_result record;
begin
  select * into v_result from public.mark_deal_completion(
    current_setting('cosign.test.payment_deal_funded')::uuid,
    'in_progress', 'f2000000-0000-0000-0000-000000000005'
  );
  if v_result.resulting_stage <> 'creator_marked_complete'
      or v_result.current_stage <> 'brand_dispute' then
    raise exception 'completion retry did not preserve its original result and current stage';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  begin
    perform public.approve_deal_completion(
      current_setting('cosign.test.payment_deal_funded')::uuid,
      'creator_marked_complete', 'f2000000-0000-0000-0000-000000000007'
    );
    raise exception 'Brand approved completion while deal was disputed';
  exception when serialization_failure then
    if sqlerrm <> 'deal_completion_stage_changed' then raise; end if;
  end;
end;
$$;
reset role;
update public.deals set stage = 'creator_marked_complete'
  where id = current_setting('cosign.test.payment_deal_funded')::uuid;

-- Brand approval atomically advances the deal and creates the only supported
-- payment obligation from the current signed, on-completion flat fee.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
begin
  select * into v_first from public.approve_deal_completion(
    v_deal, 'creator_marked_complete', 'f2000000-0000-0000-0000-000000000010'
  );
  select * into v_retry from public.approve_deal_completion(
    v_deal, 'creator_marked_complete', 'f2000000-0000-0000-0000-000000000010'
  );
  if v_first.resulting_stage <> 'payment_due'
      or v_first.current_stage <> 'payment_due'
      or v_first.contract_version <> 1
      or v_first.obligation_id is null or v_first.payment_blocker is not null
      or v_retry.obligation_id <> v_first.obligation_id
      or (select stage from public.deals where id = v_deal) <> 'payment_due' then
    raise exception 'Brand completion approval or retry did not commit atomically';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where subject_id = current_setting('cosign.test.payment_deal_funded')::uuid
        and action = 'deal_completion_approved') <> 1 then
    raise exception 'Brand completion audit was not written once';
  end if;
end;
$$;

-- Unsupported schedules can still be approved as completed work, but the
-- server returns an explicit payment blocker and creates no obligation.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000097', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.payment_deal_unsupported')::uuid;
begin
  begin
    perform public.mark_deal_completion(
      v_deal, 'in_progress', 'f2000000-0000-0000-0000-000000000029'
    );
    raise exception 'Creator completed work with an unapproved deliverable';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_completion_deliverables_not_approved' then raise; end if;
  end;
end;
$$;
reset role;
delete from public.deal_deliverables where
  deal_id = current_setting('cosign.test.payment_deal_unsupported')::uuid
  and campaign_item_id = '98000000-0000-0000-0000-000000000008';
set role authenticated;
do $$
declare
  v_result record;
  v_deal uuid := current_setting('cosign.test.payment_deal_unsupported')::uuid;
begin
  select * into v_result from public.mark_deal_completion(
    v_deal, 'in_progress', 'f2000000-0000-0000-0000-000000000030'
  );
  if v_result.current_stage <> 'creator_marked_complete' then
    raise exception 'unsupported terms fixture did not reach Creator review';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_result record;
  v_preflight record;
  v_deal uuid := current_setting('cosign.test.payment_deal_unsupported')::uuid;
begin
  select * into v_result from public.approve_deal_completion(
    v_deal, 'creator_marked_complete',
    'f2000000-0000-0000-0000-000000000031'
  );
  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if v_result.resulting_stage <> 'approved'
      or v_result.payment_blocker <> 'unsupported_contract_payment_terms'
      or v_result.obligation_id is not null
      or (select count(*) from public.deal_payment_obligations
        where deal_id = v_deal) <> 0
      or v_preflight.reason_code <> 'unsupported_contract_payment_terms' then
    raise exception 'unsupported terms created payment or lost its blocker';
  end if;
end;
$$;
reset role;

-- Creator reads the signed amount but cannot create or report a Brand payment.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_preflight record;
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
begin
  select * into v_preflight from public.get_deal_payment_preflight(v_deal);
  if not found or v_preflight.can_create_obligation
      or v_preflight.reason_code <> 'obligation_exists'
      or (select count(*) from public.deal_payment_obligations
        where deal_id = v_deal) <> 1 then
    raise exception 'Creator payment preflight or row visibility is wrong';
  end if;
  begin
    perform public.create_deal_payment_obligation(
      v_deal, 1, 'f2000000-0000-0000-0000-000000000002'
    );
    raise exception 'Creator created a Brand payment obligation';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_brand_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform public.get_deal_payment_preflight(
      current_setting('cosign.test.payment_deal_funded')::uuid
    );
    raise exception 'unrelated user read a payment preflight';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Creation has no amount input; exact retries and changed-key conflicts are
-- checked while verifying one canonical obligation per deal.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
begin
  select * into v_first from public.create_deal_payment_obligation(
    v_deal, 1, 'f2000000-0000-0000-0000-000000000010'
  );
  select * into v_retry from public.create_deal_payment_obligation(
    v_deal, 1, 'f2000000-0000-0000-0000-000000000010'
  );
  if v_first.obligation_id is null
      or v_first.obligation_id <> v_retry.obligation_id
      or v_first.amount_minor <= 0 or v_first.currency_code <> 'USD'
      or v_first.funding_status <> 'not_received'
      or v_first.submission_status <> 'not_reported'
      or v_first.payment_version <> 1 then
    raise exception 'obligation creation or exact retry failed';
  end if;
  begin
    perform public.create_deal_payment_obligation(
      current_setting('cosign.test.payment_deal_returned')::uuid,
      1, 'f2000000-0000-0000-0000-000000000010'
    );
    raise exception 'changed input reused an obligation request key';
  exception when unique_violation then
    if sqlerrm <> 'deal_payment_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('cosign.test.payment_obligation_funded', (
  select id::text from public.deal_payment_obligations
  where deal_id = current_setting('cosign.test.payment_deal_funded')::uuid
), false);

do $$
begin
  if (select count(*) from cosign_private.deal_payment_events event
      where event.obligation_id = (
        select obligation.id from public.deal_payment_obligations obligation
        where obligation.deal_id = current_setting('cosign.test.payment_deal_funded')::uuid
      ) and event.event_type = 'obligation_created') <> 1 then
    raise exception 'exact obligation retry duplicated the creation event';
  end if;
end;
$$;

-- RLS permits only the two deal parties to read the projection. Internal
-- event IDs and retry rows remain private.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.deal_payment_obligations
      where deal_id = current_setting('cosign.test.payment_deal_funded')::uuid) <> 1
      or has_table_privilege('authenticated',
        'cosign_private.deal_payment_events', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.deal_payment_requests', 'select') then
    raise exception 'Creator payment read scope or ledger privacy is wrong';
  end if;
end;
$$;
reset role;

-- A Brand self-report never means that funds were received.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_result record;
begin
  select * into v_result from public.record_brand_payment_submission(
    current_setting('cosign.test.payment_deal_funded')::uuid, 1,
    'f2000000-0000-0000-0000-000000000011'
  );
  if v_result.funding_status <> 'not_received'
      or v_result.submission_status <> 'brand_reported_sent'
      or v_result.payment_version <> 2
      or v_result.brand_submitted_at is null then
    raise exception 'Brand self-report was represented as verified funding';
  end if;
  select * into v_result from public.get_deal_payment_preflight(
    current_setting('cosign.test.payment_deal_funded')::uuid
  );
  if v_result.status_at is distinct from (
    select obligation.brand_submitted_at
    from public.deal_payment_obligations obligation
    where obligation.deal_id = v_result.deal_id
  ) then
    raise exception 'wallet preflight omitted the Brand-reported status date';
  end if;
  select * into v_result from public.record_brand_payment_submission(
    current_setting('cosign.test.payment_deal_funded')::uuid, 1,
    'f2000000-0000-0000-0000-000000000011'
  );
  if v_result.payment_version <> 2 then
    raise exception 'submission retry duplicated its event';
  end if;
  begin
    perform public.record_brand_payment_submission(
      current_setting('cosign.test.payment_deal_funded')::uuid, 2,
      'f2000000-0000-0000-0000-000000000011'
    );
    raise exception 'changed submission request reused a request key';
  exception when unique_violation then
    if sqlerrm <> 'deal_payment_request_conflict' then raise; end if;
  end;
  begin
    perform public.record_brand_payment_submission(
      current_setting('cosign.test.payment_deal_funded')::uuid, 1,
      'f2000000-0000-0000-0000-000000000012'
    );
    raise exception 'stale payment version was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'deal_payment_version_changed' then raise; end if;
  end;
end;
$$;
reset role;

-- No settlement is possible until an operator deploys/verifies an adapter and
-- explicitly enables it. This test toggles a fake provider in the disposable DB.
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid :=
    current_setting('cosign.test.payment_obligation_funded')::uuid;
begin
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'event-disabled', 'funds_received',
      pg_catalog.clock_timestamp() + interval '1 second', 12500, 'USD', repeat('a', 64)
    );
    raise exception 'provider event applied without an enabled verifier';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_provider_not_configured' then raise; end if;
  end;
end;
$$;
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false);
insert into cosign_private.deal_payment_provider_adapters (
  provider_code, verified_events_enabled
) values ('local_test', true);

-- Authenticated clients cannot forge provider evidence even if they know an
-- obligation ID and can fabricate a digest.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_obligation uuid :=
    current_setting('cosign.test.payment_obligation_funded')::uuid;
begin
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'client-forged', 'funds_received',
      pg_catalog.clock_timestamp() + interval '1 second', 12500, 'USD', repeat('b', 64)
    );
    raise exception 'authenticated client applied provider evidence';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Receipt and clearing advance in order. Exact provider retries have no second
-- side effect; changed payloads, skipped steps, and post-clear returns fail.
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid :=
    current_setting('cosign.test.payment_obligation_funded')::uuid;
  v_received_at timestamptz := pg_catalog.clock_timestamp() + interval '1 second';
  v_cleared_at timestamptz := pg_catalog.clock_timestamp() + interval '2 seconds';
  v_result record;
begin
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-wrong-amount', 'funds_received',
      v_received_at, 12499, 'USD', repeat('c', 64)
    );
    raise exception 'funding receipt accepted an amount that differs from the obligation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_amount_mismatch' then raise; end if;
  end;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-wrong-currency', 'funds_received',
      v_received_at, 12500, 'CAD', repeat('c', 64)
    );
    raise exception 'funding receipt accepted a currency that differs from the obligation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_amount_mismatch' then raise; end if;
  end;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-cleared-early', 'funds_cleared',
      v_cleared_at, 12500, 'USD', repeat('c', 64)
    );
    raise exception 'clearing skipped provider receipt';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_out_of_order' then raise; end if;
  end;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-received-1', 'funds_received',
    v_received_at, 12500, 'USD', repeat('d', 64)
  );
  if v_result.funding_status <> 'received' or v_result.payment_version <> 3
      or v_result.duplicate then
    raise exception 'verified receipt did not advance the payment';
  end if;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-received-1', 'funds_received',
    v_received_at, 12500, 'USD', repeat('d', 64)
  );
  if not v_result.duplicate or v_result.payment_version <> 3 then
    raise exception 'exact provider replay was not idempotent';
  end if;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-received-1', 'funds_received',
      v_received_at, 12500, 'USD', repeat('e', 64)
    );
    raise exception 'changed provider payload reused an event ID';
  exception when unique_violation then
    if sqlerrm <> 'verified_payment_event_conflict' then raise; end if;
  end;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-cleared-1', 'funds_cleared',
    v_cleared_at, 12500, 'USD', repeat('f', 64)
  );
  if v_result.funding_status <> 'cleared' or v_result.payment_version <> 4 then
    raise exception 'verified clearing did not advance the payment';
  end if;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-return-after-clear',
      'funding_returned_to_brand', v_cleared_at + interval '1 second',
      12500, 'USD', repeat('0', 64)
    );
    raise exception 'cleared payment was silently returned';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_out_of_order' then raise; end if;
  end;
end;
$$;
reset role;

-- A disabled adapter still acknowledges an already-applied exact event so a
-- provider can stop retrying it. Disabling the adapter blocks new events.
select set_config('cosign.test.payment_received_at', (
  select event.occurred_at::text from cosign_private.deal_payment_events event
  where event.provider_code = 'local_test'
    and event.provider_event_id = 'funding-received-1'
), false);
update cosign_private.deal_payment_provider_adapters set
  verified_events_enabled = false
  where provider_code = 'local_test';
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid :=
    current_setting('cosign.test.payment_obligation_funded')::uuid;
  v_result record;
begin
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-received-1', 'funds_received',
    current_setting('cosign.test.payment_received_at')::timestamptz,
    12500, 'USD', repeat('d', 64)
  );
  if not v_result.duplicate or v_result.funding_status <> 'cleared'
      or v_result.payment_version <> 4 then
    raise exception 'exact event replay was not acknowledged after adapter disable';
  end if;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'local_test', 'funding-new-after-disable', 'funds_received',
      pg_catalog.clock_timestamp() + interval '1 second',
      12500, 'USD', repeat('f', 64)
    );
    raise exception 'new provider event applied after adapter disable';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_provider_not_configured' then raise; end if;
  end;
end;
$$;
reset role;
update cosign_private.deal_payment_provider_adapters set
  verified_events_enabled = true
  where provider_code = 'local_test';

-- A cancellation is only a report that the Brand no longer considers its
-- submission in progress. It does not cancel an external transfer. A later
-- verified provider event remains authoritative.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_result record;
begin
  select * into v_result from public.create_deal_payment_obligation(
    current_setting('cosign.test.payment_deal_returned')::uuid, 1,
    'f2000000-0000-0000-0000-000000000020'
  );
  select * into v_result from public.record_brand_payment_submission(
    current_setting('cosign.test.payment_deal_returned')::uuid, 1,
    'f2000000-0000-0000-0000-000000000021'
  );
  select * into v_result from public.record_brand_payment_submission_cancellation(
    current_setting('cosign.test.payment_deal_returned')::uuid, 2,
    'f2000000-0000-0000-0000-000000000022'
  );
  if v_result.submission_status <> 'brand_reported_cancelled'
      or v_result.funding_status <> 'not_received'
      or v_result.payment_version <> 3 then
    raise exception 'cancellation report changed verified funding';
  end if;
  select * into v_result from public.record_brand_payment_submission_cancellation(
    current_setting('cosign.test.payment_deal_returned')::uuid, 2,
    'f2000000-0000-0000-0000-000000000022'
  );
  if v_result.payment_version <> 3 then
    raise exception 'cancellation retry duplicated its event';
  end if;
end;
$$;
reset role;

select set_config('cosign.test.payment_obligation_returned', (
  select id::text from public.deal_payment_obligations
  where deal_id = current_setting('cosign.test.payment_deal_returned')::uuid
), false);
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid :=
    current_setting('cosign.test.payment_obligation_returned')::uuid;
  v_received_at timestamptz := pg_catalog.clock_timestamp() + interval '1 second';
  v_returned_at timestamptz := pg_catalog.clock_timestamp() + interval '2 seconds';
  v_result record;
begin
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-after-brand-cancel', 'funds_received',
    v_received_at, 12500, 'USD', repeat('1', 64)
  );
  if v_result.funding_status <> 'received' or v_result.payment_version <> 4 then
    raise exception 'cancellation report blocked verified provider receipt';
  end if;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'funding-returned-1',
    'funding_returned_to_brand', v_returned_at, 12500, 'USD', repeat('2', 64)
  );
  if v_result.funding_status <> 'returned' or v_result.payment_version <> 5 then
    raise exception 'verified funding return was not recorded';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false);

-- Contract terms, obligation amount, and recorded events cannot be rewritten.
do $$
declare
  v_deal uuid := current_setting('cosign.test.payment_deal_funded')::uuid;
  v_obligation uuid := (select id from public.deal_payment_obligations
    where deal_id = current_setting('cosign.test.payment_deal_funded')::uuid);
begin
  begin
    update public.contract_versions set commercial_terms =
      commercial_terms || pg_catalog.jsonb_build_object('flat_pay_minor', 1)
      where deal_id = v_deal and state = 'signed';
    raise exception 'signed contract terms changed';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'signed_contract_terms_are_immutable' then raise; end if;
  end;
  begin
    update public.deal_payment_obligations set amount_minor = amount_minor + 1,
      version = version + 1 where id = v_obligation;
    raise exception 'payment amount changed';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_payment_obligation_is_immutable' then raise; end if;
  end;
  begin
    delete from public.deal_payment_obligations where id = v_obligation;
    raise exception 'payment obligation was deleted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_payment_history_is_immutable' then raise; end if;
  end;
end;
$$;

-- The Wallet date follows the current verified payment state, not a stale
-- Brand submission report.
do $$
declare
  v_funded record;
  v_returned record;
begin
  select * into v_funded from public.get_deal_payment_preflight(
    current_setting('cosign.test.payment_deal_funded')::uuid
  );
  if v_funded.funding_status <> 'cleared'
      or v_funded.status_at is distinct from (
        select obligation.processor_funds_cleared_at
        from public.deal_payment_obligations obligation
        where obligation.deal_id = v_funded.deal_id
      ) then
    raise exception 'wallet preflight did not expose the clearing date';
  end if;

  select * into v_returned from public.get_deal_payment_preflight(
    current_setting('cosign.test.payment_deal_returned')::uuid
  );
  if v_returned.funding_status <> 'returned'
      or v_returned.status_at is distinct from (
        select obligation.processor_funds_returned_at
        from public.deal_payment_obligations obligation
        where obligation.deal_id = v_returned.deal_id
      ) then
    raise exception 'wallet preflight did not expose the returned-funds date';
  end if;
end;
$$;

do $$
begin
  if (select count(*) from public.deal_payment_obligations) <> 2
      or (select count(*) from cosign_private.deal_payment_events) <> 9
      or (select count(*) from public.audit_events
        where subject_type = 'deal_payment_obligation') <> 9
      or (select funding_status from public.deal_payment_obligations
        where deal_id = current_setting('cosign.test.payment_deal_funded')::uuid)
        <> 'cleared'
      or (select submission_status from public.deal_payment_obligations
        where deal_id = current_setting('cosign.test.payment_deal_returned')::uuid)
        <> 'brand_reported_cancelled'
      or (select funding_status from public.deal_payment_obligations
        where deal_id = current_setting('cosign.test.payment_deal_returned')::uuid)
        <> 'returned' then
    raise exception 'payment obligation/ledger history is inconsistent';
  end if;
end;
$$;

select 'deal_payment_obligations PASS' as result;


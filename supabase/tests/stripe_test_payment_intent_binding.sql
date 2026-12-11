-- Run after 20261028000400_stripe_test_payment_intent_binding.sql in the
-- disposable database assembled by test-campaign-migrations.sh.

do $$
begin
  if (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'stripe_test_payment_intents') is not true
      or has_table_privilege('authenticated',
        'cosign_private.stripe_test_payment_intents', 'select,insert,update,delete')
      or has_table_privilege('service_role',
        'cosign_private.stripe_test_payment_intents', 'select,insert,update,delete')
      or has_function_privilege('anon',
        'public.begin_my_stripe_test_payment_intent(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.begin_my_stripe_test_payment_intent(uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer)',
        'execute')
      or has_function_privilege('anon',
        'public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer)',
        'execute')
      or not has_function_privilege('service_role',
        'public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer)',
        'execute') then
    raise exception 'Stripe Test PaymentIntent grants or RLS are wrong';
  end if;
  if exists (select 1 from cosign_private.deal_payment_provider_adapters
      where provider_code = 'stripe_test' and verified_events_enabled) then
    raise exception 'Stripe Test-mode provider was enabled by migration';
  end if;
end;
$$;

-- Create a disposable accepted Creator deal using the existing campaign and
-- Brand fixture. The signed terms and obligation are synthetic local data.
select set_config('cosign.test.stripe_payment_base_deal', (
  select deal.id::text from public.deals deal
  join public.campaign_applications application on application.id = deal.application_id
  where application.creator_user_id = '00000000-0000-0000-0000-000000000001'
    and application.state = 'accepted'
    and application.campaign_id = (
      select campaign.id from public.campaigns campaign
      where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001'
    )
), false);
begin;
set constraints deals_current_contract_version_fk deferred;
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000098');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000098', 'creator',
  'stripe_payment_creator_98', 'Stripe Payment Creator 98',
  '00000000-0000-0000-0000-000000000098', pg_catalog.clock_timestamp()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000098',
  '10000000-0000-0000-0000-000000000098'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
) select
  '96000000-0000-0000-0000-000000000098', deal.campaign_id,
  deal.campaign_version, '00000000-0000-0000-0000-000000000098',
  '10000000-0000-0000-0000-000000000098', 'accepted',
  'Disposable Staging payment intent test fixture'
  from public.deals deal
  where deal.id = current_setting('cosign.test.stripe_payment_base_deal')::uuid;
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
) select
  '97000000-0000-0000-0000-000000000098', application.id,
  application.campaign_id, application.campaign_version,
  deal.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'payment_due', 1,
  '00000000-0000-0000-0000-000000000006'
  from public.campaign_applications application
  join public.deals deal
    on deal.id = current_setting('cosign.test.stripe_payment_base_deal')::uuid
  where application.id = '96000000-0000-0000-0000-000000000098';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  '97000000-0000-0000-0000-000000000098', 1, 'signed',
  pg_catalog.jsonb_build_object(
    'flat_pay_minor', 12500, 'currency_code', 'USD', 'commission_terms', null,
    'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'on_completion')
  ), 'local-stripe-test-payment-v1',
  '00000000-0000-0000-0000-000000000006',
  pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp()
);
insert into public.deal_payment_obligations (
  deal_id, contract_version, amount_minor, currency_code, created_by_user_id
) values (
  '97000000-0000-0000-0000-000000000098', 1, 12500, 'USD',
  '00000000-0000-0000-0000-000000000006'
);
commit;
select set_config('cosign.test.stripe_payment_obligation', (
  select id::text from public.deal_payment_obligations
  where deal_id = '97000000-0000-0000-0000-000000000098'
), false);

-- Only an active Brand member may reserve; retries keep the same server-made
-- key and exact signed terms, while manual payment reporting cannot overlap.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000098', false);
set role authenticated;
do $$
begin
  begin
    perform public.begin_my_stripe_test_payment_intent(
      current_setting('cosign.test.stripe_payment_obligation')::uuid
    );
    raise exception 'Creator reserved a Brand PaymentIntent';
  exception when insufficient_privilege then
    if sqlerrm <> 'stripe_test_payment_intent_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
begin
  select * into v_first from public.begin_my_stripe_test_payment_intent(
    current_setting('cosign.test.stripe_payment_obligation')::uuid
  );
  select * into v_retry from public.begin_my_stripe_test_payment_intent(
    current_setting('cosign.test.stripe_payment_obligation')::uuid
  );
  if v_first.amount_minor <> 12500 or v_first.currency_code <> 'USD'
      or v_first.contract_version <> 1 or v_first.payment_intent_id is not null
      or v_first.idempotency_key !~ '^cosign_staging_pi_[0-9a-f-]{36}$'
      or v_retry.idempotency_key <> v_first.idempotency_key
      or v_retry.created_at <> v_first.created_at then
    raise exception 'reservation terms or exact retry changed';
  end if;
  begin
    perform public.record_brand_payment_submission(
      '97000000-0000-0000-0000-000000000098', 1,
      'f3000000-0000-0000-0000-000000000003'
    );
    raise exception 'manual payment report overlapped the Test PaymentIntent';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_intent_reserved' then raise; end if;
  end;
end;
$$;
reset role;

-- Only service_role can bind; the DB pins exact metadata/version/amount and
-- accepts one object ID. A conflicting PI cannot replace it.
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
begin
  begin
    perform public.bind_stripe_test_payment_intent(
      current_setting('cosign.test.stripe_payment_obligation')::uuid,
      'pi_untrusted98', 12500, 'USD', 'requires_payment_method', false,
      current_setting('cosign.test.stripe_payment_obligation')::uuid, 1
    );
    raise exception 'authenticated Brand bound a Stripe PaymentIntent';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.stripe_payment_obligation')::uuid;
  v_first record;
  v_retry record;
begin
  begin
    perform public.bind_stripe_test_payment_intent(
      v_obligation, 'pi_badamount98', 12501, 'USD', 'requires_payment_method',
      false, v_obligation, 1
    );
    raise exception 'wrong amount was bound';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_intent_amount_mismatch' then raise; end if;
  end;
  begin
    perform public.bind_stripe_test_payment_intent(
      v_obligation, 'pi_live', 12500, 'USD', 'requires_payment_method',
      true, v_obligation, 1
    );
    raise exception 'Live-mode object was bound';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_stripe_test_payment_intent_binding' then raise; end if;
  end;
  begin
    perform public.bind_stripe_test_payment_intent(
      v_obligation, 'pi_wrongversion98', 12500, 'USD', 'requires_payment_method',
      false, v_obligation, 2
    );
    raise exception 'wrong contract metadata was bound';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_test_payment_intent_amount_mismatch' then raise; end if;
  end;
  select * into v_first from public.bind_stripe_test_payment_intent(
    v_obligation, 'pi_staging98', 12500, 'USD', 'requires_payment_method',
    false, v_obligation, 1
  );
  select * into v_retry from public.bind_stripe_test_payment_intent(
    v_obligation, 'pi_staging98', 12500, 'USD', 'requires_payment_method',
    false, v_obligation, 1
  );
  if v_first.payment_intent_id <> 'pi_staging98'
      or v_retry.payment_intent_id <> v_first.payment_intent_id then
    raise exception 'Test PaymentIntent binding or exact retry failed';
  end if;
  begin
    perform public.bind_stripe_test_payment_intent(
      v_obligation, 'pi_conflict98', 12500, 'USD', 'requires_payment_method',
      false, v_obligation, 1
    );
    raise exception 'conflicting PI reference replaced the bound object';
  exception when unique_violation then
    if sqlerrm <> 'stripe_test_payment_intent_reference_conflict' then raise; end if;
  end;
end;
$$;
reset role;

-- Migration itself leaves provider settlement off. Enable it only inside this
-- disposable test to prove the webhook reducer requires this exact PI binding.
insert into cosign_private.deal_payment_provider_adapters (
  provider_code, verified_events_enabled
) values ('stripe_test', true);
do $$
declare
  v_obligation uuid := current_setting('cosign.test.stripe_payment_obligation')::uuid;
  v_occurred_at timestamptz := pg_catalog.date_trunc('second', pg_catalog.clock_timestamp())
    + interval '2 seconds';
  v_result record;
begin
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'stripe_test', 'evt_wrong_pi_98', 'funds_received',
      v_occurred_at, 12500, 'USD', repeat('a', 64), 'pi_unbound98'
    );
    raise exception 'unbound PaymentIntent changed funding state';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'verified_payment_event_intent_unbound' then raise; end if;
  end;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'stripe_test', 'evt_received_98', 'funds_received',
    v_occurred_at, 12500, 'USD', repeat('b', 64), 'pi_staging98'
  );
  if v_result.funding_status <> 'received' or v_result.duplicate then
    raise exception 'bound Test-mode receipt did not apply';
  end if;
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'stripe_test', 'evt_received_98', 'funds_received',
    v_occurred_at, 12500, 'USD', repeat('b', 64), 'pi_staging98'
  );
  if not v_result.duplicate or v_result.funding_status <> 'received' then
    raise exception 'exact Test-mode webhook retry was not idempotent';
  end if;
  begin
    perform public.apply_verified_deal_payment_provider_event(
      v_obligation, 'stripe_test', 'evt_cleared_98', 'funds_cleared',
      v_occurred_at + interval '1 second', 12500, 'USD', repeat('c', 64),
      'pi_staging98'
    );
    raise exception 'Test-mode event claimed processor clearing';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_verified_payment_event' then raise; end if;
  end;
end;
$$;
select 'stripe_test_payment_intent_binding PASS' as result;

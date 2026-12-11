-- All signatures, approval records, verification labels and provider IDs are
-- synthetic. Exercise the RPCs in disposable PostgreSQL with no Stripe calls.
begin;
set constraints all deferred;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_live_quote_denied(p_obligation uuid, p_state text, p_error text)
returns void language plpgsql as $$
begin
  perform * from public.quote_my_stripe_live_payment_intent(p_obligation);
  raise exception 'Stripe live quote passed instead of returning %', p_error;
exception when others then
  if sqlstate is distinct from p_state or sqlerrm is distinct from p_error then raise; end if;
end;
$$;

create function pg_temp.stripe_live_business_state(p_deal uuid, p_obligation uuid)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'deal', (select to_jsonb(d) from public.deals d where d.id = p_deal),
    'obligation', (select to_jsonb(o) from public.deal_payment_obligations o where o.id = p_obligation),
    'payment_events', (select count(*) from cosign_private.deal_payment_events e where e.obligation_id = p_obligation),
    'test_intents', (select count(*) from cosign_private.stripe_test_payment_intents i where i.obligation_id = p_obligation),
    'test_receipts', (select count(*) from cosign_private.stripe_test_payment_charge_receipts r where r.obligation_id = p_obligation),
    'audits', (select count(*) from public.audit_events),
    'notices', (select count(*) from public.in_app_notifications),
    'wallet', (select count(*) from cosign_private.creator_wallet_ledger_entries)
  );
$$;

do $$
declare
  v_quote_rpc constant text := 'public.quote_my_stripe_live_payment_intent(uuid,uuid,text)';
  v_bind_rpc constant text := 'public.bind_stripe_live_payment_intent_fee_quote(uuid,uuid,text,bigint,text,text,boolean,uuid,integer,uuid)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_spender uuid := gen_random_uuid();
  v_viewer uuid := gen_random_uuid();
  v_owner uuid;
  v_workspace uuid;
  v_due date := (clock_timestamp() at time zone 'UTC')::date;
  v_main record;
  v_test_first record;
  v_manual_first record;
  v_future record;
  v_fixture record;
  v_bad_cases uuid[] := array[]::uuid[];
  v_case text;
  v_invalid uuid;
  v_table text;
  v_before jsonb;
  v_quote jsonb;
  v_bound jsonb;
  v_replay jsonb;
  v_quote_id uuid;
  v_denied record;
begin
  foreach v_table in array array['stripe_live_payment_fee_schedules', 'stripe_live_signing_policies',
    'stripe_live_payment_quotes', 'stripe_live_payment_intent_bindings'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private'
        and tablename = v_table and rowsecurity)
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Live payment storage grants are too broad: %', v_table;
    end if;
  end loop;
  if not has_function_privilege('authenticated', v_quote_rpc, 'execute')
    or has_function_privilege('service_role', v_quote_rpc, 'execute')
    or has_function_privilege('anon', v_quote_rpc, 'execute')
    or not has_function_privilege('service_role', v_bind_rpc, 'execute')
    or has_function_privilege('authenticated', v_bind_rpc, 'execute')
    or has_function_privilege('anon', v_bind_rpc, 'execute')
    or exists (select from cosign_private.stripe_live_payment_fee_schedules)
    or exists (select from cosign_private.stripe_live_signing_policies)
    or exists (select from cosign_private.stripe_live_payment_quotes)
    or exists (select from cosign_private.stripe_live_payment_intent_bindings) then
    raise exception 'Live payment migration exposed an RPC or pre-provisioned a checkout';
  end if;

  select d.brand_workspace_id, m.user_id into strict v_workspace, v_owner
  from public.deals d join public.brand_memberships m on m.workspace_id = d.brand_workspace_id
    and m.role = 'owner' and m.revoked_at is null
  where d.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_main from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_due, 'canonical');
  select * into strict v_test_first from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_due, 'canonical');
  select * into strict v_manual_first from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_due, 'canonical');
  select * into strict v_future from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_due + 1, 'canonical');
  foreach v_case in array array['wrong_schedule', 'wrong_due', 'wrong_work', 'unapproved'] loop
    select * into strict v_fixture from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_due, v_case);
    v_bad_cases := array_append(v_bad_cases, v_fixture.obligation_id);
  end loop;

  insert into auth.users (id) values (v_spender), (v_viewer);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_spender, 'editor'), (v_workspace, v_viewer, 'editor');
  insert into public.brand_workspace_member_access
    (workspace_id, user_id, can_view_campaigns, can_view_budget, can_manage_spend, updated_by_user_id)
  values (v_workspace, v_spender, true, true, true, v_owner),
    (v_workspace, v_viewer, true, true, false, v_owner);
  insert into public.brand_workspace_campaign_assignments
    (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_workspace, v_spender, v_test_first.campaign_id, v_owner),
    (v_workspace, v_viewer, v_main.campaign_id, v_owner);
  insert into cosign_private.brand_business_verifications
    (workspace_id, provider_code, provider_reference, status, provider_occurred_at, verified_at)
  values (v_workspace, 'persona', 'local-sandbox-proof', 'verified', now(), now())
  on conflict (workspace_id) do update set provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference, status = excluded.status,
    provider_occurred_at = excluded.provider_occurred_at, verified_at = excluded.verified_at;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '42501', 'deal_payment_brand_unavailable');
  perform set_config('request.jwt.claim.sub', v_spender::text, true);
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '42501', 'brand_payment_permission_required');
  perform set_config('request.jwt.claim.sub', v_viewer::text, true);
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '42501', 'brand_payment_permission_required');
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'brand_business_verification_required');
  reset role;

  -- A synthetic production-tagged row exercises the SQL requirement only.
  update cosign_private.brand_business_verifications set provider_code = 'persona_production',
    provider_reference = 'local-production-tag-only' where workspace_id = v_workspace;
  set local role authenticated;
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'deal_payment_signed_contract_required');
  reset role;
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  set local role authenticated;
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'stripe_live_payment_intent_not_available');
  reset role;
  insert into cosign_private.stripe_live_payment_fee_schedules (
    currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until
  ) values ('USD', 290, 30, 'local-live-fee-20261203', now() - interval '1 minute', now() + interval '1 day');
  set local role authenticated;
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'stripe_live_payment_intent_not_available');
  reset role;
  update cosign_private.stripe_live_payment_fee_schedules set enabled = true,
    verified_at = now() - interval '2 days', valid_until = now() - interval '1 day' where currency_code = 'USD';
  set local role authenticated;
  perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'brand_payment_fee_schedule_unverified');
  reset role;
  update cosign_private.stripe_live_payment_fee_schedules set verified_at = now() - interval '1 minute',
    valid_until = now() + interval '1 day' where currency_code = 'USD';
  insert into cosign_private.brand_payment_fee_schedules (
    currency_code, stripe_fee_basis_points, stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until
  ) values ('USD', 0, 0, 'local-test-overlap-fee', now() - interval '1 minute', now() + interval '1 day')
  on conflict (currency_code) do update set stripe_fee_basis_points = excluded.stripe_fee_basis_points,
    stripe_fee_fixed_minor = excluded.stripe_fee_fixed_minor, schedule_reference = excluded.schedule_reference,
    verified_at = excluded.verified_at, valid_until = excluded.valid_until;

  -- Model a restore that is missing one evidence row. An inner rollback
  -- restores each ordinary RPC-created signature before testing the other.
  foreach v_table in array array['deal_contract_brand_signature_evidence', 'deal_contract_signature_evidence'] loop
    begin
      perform set_config('session_replication_role', 'replica', true);
      execute format('delete from cosign_private.%I where deal_id = $1 and contract_version = 2', v_table)
        using v_main.deal_id;
      perform set_config('session_replication_role', 'origin', true);
      set local role authenticated;
      perform pg_temp.expect_live_quote_denied(v_main.obligation_id, '55000', 'deal_payment_signed_contract_required');
      raise exception 'Restore synthetic signature evidence' using errcode = 'ZX001';
    exception when sqlstate 'ZX001' then null;
    end;
  end loop;

  set local role authenticated;
  foreach v_invalid in array v_bad_cases[1:3] loop
    perform pg_temp.expect_live_quote_denied(v_invalid, '55000', 'stripe_live_payment_intent_terms_mismatch');
  end loop;
  perform pg_temp.expect_live_quote_denied(v_bad_cases[4], '55000', 'payment_cycle_work_not_approved');
  perform pg_temp.expect_live_quote_denied(v_future.obligation_id, '55000', 'payment_cycle_not_due');
  perform * from public.quote_my_stripe_test_payment_intent(v_test_first.obligation_id);
  perform pg_temp.expect_live_quote_denied(v_test_first.obligation_id, '55000', 'stripe_live_payment_intent_not_available');
  perform * from public.record_brand_payment_submission(v_manual_first.deal_id, 1, gen_random_uuid());
  perform pg_temp.expect_live_quote_denied(v_manual_first.obligation_id, '55000', 'stripe_live_payment_intent_not_available');
  begin
    perform * from public.quote_my_stripe_live_payment_intent(v_main.obligation_id, gen_random_uuid(), 'pi_unreviewed');
    raise exception 'Pinned review created a live reservation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_review_changed' then raise; end if;
  end;
  begin
    perform * from public.quote_my_stripe_live_payment_intent(v_main.obligation_id, gen_random_uuid(), null);
    raise exception 'Partial review pins were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_stripe_live_payment_review' then raise; end if;
  end;
  reset role;
  if exists (select from cosign_private.stripe_live_payment_quotes) then
    raise exception 'A denied or competing payment path created a live quote';
  end if;

  v_before := pg_temp.stripe_live_business_state(v_main.deal_id, v_main.obligation_id);
  set local role authenticated;
  select to_jsonb(quote) into strict v_quote from public.quote_my_stripe_live_payment_intent(v_main.obligation_id) quote;
  if (v_quote->>'amount_minor')::bigint is distinct from 5000
    or (v_quote->>'contract_version')::integer is distinct from 2
    or v_quote->>'currency_code' is distinct from 'USD'
    or (v_quote->>'cosign_fee_minor')::bigint is distinct from 25
    or (v_quote->>'stripe_processing_fee_minor')::bigint is distinct from 181
    or (v_quote->>'brand_total_minor')::bigint is distinct from 5206
    or v_quote->>'fee_schedule_reference' is distinct from 'local-live-fee-20261203'
    or v_quote->>'payment_intent_id' is not null
    or v_quote->>'idempotency_key' !~ '^cosign_live_pi_[0-9a-f-]{36}$' then
    raise exception 'Live quote failed to preserve the original principal, currency, and exact fees';
  end if;
  v_quote_id := (v_quote->>'quote_id')::uuid;
  reset role;
  update cosign_private.stripe_live_payment_fee_schedules set stripe_fee_basis_points = 410,
    stripe_fee_fixed_minor = 55, schedule_reference = 'local-replacement-live-fee' where currency_code = 'USD';

  set local role authenticated;
  select to_jsonb(quote) into strict v_replay from public.quote_my_stripe_live_payment_intent(v_main.obligation_id) quote;
  if v_replay is distinct from v_quote then raise exception 'A fee schedule update changed the exact quote retry'; end if;
  begin
    perform * from public.quote_my_stripe_test_payment_intent(v_main.obligation_id);
    raise exception 'Test checkout overlapped a live reservation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_intent_reserved' then raise; end if;
  end;
  begin
    perform * from public.record_brand_payment_submission(v_main.deal_id, 1, gen_random_uuid());
    raise exception 'Manual submission overlapped a live reservation';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_intent_reserved' then raise; end if;
  end;
  reset role;

  set local role service_role;
  begin
    perform * from public.bind_stripe_live_payment_intent_fee_quote(
      v_main.obligation_id, v_quote_id, 'pi_localLive01', 5206, 'USD', 'requires_payment_method',
      true, v_main.obligation_id, 2, v_quote_id);
    raise exception 'The database role could bind without the service JWT claim';
  exception when insufficient_privilege then
    if sqlerrm <> 'stripe_live_payment_intent_service_role_required' then raise; end if;
  end;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  for v_denied in select * from (values
    (false, v_main.obligation_id, 2, v_quote_id, 5206, 'USD', 'requires_payment_method', '22023'),
    (null::boolean, v_main.obligation_id, 2, v_quote_id, 5206, 'USD', 'requires_payment_method', '22023'),
    (true, v_test_first.obligation_id, 2, v_quote_id, 5206, 'USD', 'requires_payment_method', '22023'),
    (true, v_main.obligation_id, 2, gen_random_uuid(), 5206, 'USD', 'requires_payment_method', '22023'),
    (true, v_main.obligation_id, 1, v_quote_id, 5206, 'USD', 'requires_payment_method', '55000'),
    (true, v_main.obligation_id, 2, v_quote_id, 5207, 'USD', 'requires_payment_method', '55000'),
    (true, v_main.obligation_id, 2, v_quote_id, 5206, 'usd', 'requires_payment_method', '55000'),
    (true, v_main.obligation_id, 2, v_quote_id, 5206, 'USD', 'succeeded', '22023')
  ) denied(live, obligation, version, quote, gross, currency, status, code) loop
    begin
      perform * from public.bind_stripe_live_payment_intent_fee_quote(
        v_main.obligation_id, v_quote_id, 'pi_localLive01', v_denied.gross, v_denied.currency,
        v_denied.status, v_denied.live, v_denied.obligation, v_denied.version, v_denied.quote);
      raise exception 'An inexact Stripe intent matched the immutable live quote';
    exception when others then
      if sqlstate <> v_denied.code then raise; end if;
    end;
  end loop;
  select to_jsonb(binding) into strict v_bound from public.bind_stripe_live_payment_intent_fee_quote(
    v_main.obligation_id, v_quote_id, 'pi_localLive01', 5206, 'USD', 'requires_payment_method',
    true, v_main.obligation_id, 2, v_quote_id) binding;
  select to_jsonb(binding) into strict v_replay from public.bind_stripe_live_payment_intent_fee_quote(
    v_main.obligation_id, v_quote_id, 'pi_localLive01', 5206, 'USD', 'requires_payment_method',
    true, v_main.obligation_id, 2, v_quote_id) binding;
  if v_replay is distinct from v_bound or v_bound->>'payment_intent_id' is distinct from 'pi_localLive01' then
    raise exception 'Exact live intent binding did not replay consistently';
  end if;
  begin
    perform * from public.bind_stripe_live_payment_intent_fee_quote(
      v_main.obligation_id, v_quote_id, 'pi_localLive02', 5206, 'USD', 'requires_payment_method',
      true, v_main.obligation_id, 2, v_quote_id);
    raise exception 'Another intent replaced the original live binding';
  exception when unique_violation then
    if sqlerrm <> 'stripe_live_payment_intent_reference_conflict' then raise; end if;
  end;
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  begin
    perform * from public.quote_my_stripe_live_payment_intent(v_main.obligation_id, v_quote_id, 'pi_localLive01');
    raise exception 'Collect was accepted before the Stripe Live capture adapter was enabled';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_capture_not_configured' then raise; end if;
  end;
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
  values ('stripe_live', true);
  set local role authenticated;
  select to_jsonb(quote) into strict v_replay from public.quote_my_stripe_live_payment_intent(
    v_main.obligation_id, v_quote_id, 'pi_localLive01') quote;
  if v_replay is distinct from v_quote || '{"payment_intent_id":"pi_localLive01","payment_intent_status":"requires_payment_method"}'::jsonb then
    raise exception 'Bound owner retry replaced the original immutable fee or key';
  end if;
  for v_denied in select * from (values
    (gen_random_uuid(), 'pi_localLive01'),
    (v_quote_id, 'pi_localLive02')
  ) denied(quote, intent) loop
    begin
      perform * from public.quote_my_stripe_live_payment_intent(v_main.obligation_id, v_denied.quote, v_denied.intent);
      raise exception 'A mismatched review pin selected a bound live reservation';
    exception when object_not_in_prerequisite_state then
      if sqlerrm <> 'stripe_live_payment_review_changed' then raise; end if;
    end;
  end loop;
  reset role;
  begin
    update cosign_private.stripe_live_payment_quotes set fee_schedule_reference = 'rewritten' where quote_id = v_quote_id;
    raise exception 'A reserved fee could be edited';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;
  begin
    delete from cosign_private.stripe_live_payment_intent_bindings where quote_id = v_quote_id;
    raise exception 'A live binding could be deleted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'stripe_live_payment_history_is_immutable' then raise; end if;
  end;
  if (select count(*) from cosign_private.stripe_live_payment_quotes) <> 1
    or (select count(*) from cosign_private.stripe_live_payment_intent_bindings) <> 1
    or pg_temp.stripe_live_business_state(v_main.deal_id, v_main.obligation_id) is distinct from v_before then
    raise exception 'Live reservation/binding changed payment evidence, wallet, notice or audit state';
  end if;
end;
$$;

rollback;
select 'stripe_live_payment_intent_reservation PASS' as result;

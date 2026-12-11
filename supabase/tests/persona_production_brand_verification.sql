-- Disposable inquiry identifiers, provider event digests, and signed payment
-- terms. No Persona or Stripe requests, identity files, or provider keys.
begin;

\ir stripe_live_payment_fixture.sql

create function pg_temp.expect_persona_production_denied(p_query text, p_state text, p_error text default null)
returns void language plpgsql as $$
begin
  execute p_query;
  raise exception 'Production Persona operation passed instead of failing with % / %', p_state, p_error;
exception when others then
  if sqlstate <> p_state or (p_error is not null and sqlerrm <> p_error) then raise; end if;
end;
$$;

create function pg_temp.assert_persona_production_projection(p_workspace uuid, p_status text, p_can_start boolean)
returns void language plpgsql as $$
declare
  v_status jsonb;
begin
  select to_jsonb(status_record) into strict v_status
    from public.get_my_brand_business_verification_live_status(p_workspace) status_record;
  if (select array_agg(key order by key) from jsonb_object_keys(v_status) key)
      is distinct from array['can_start', 'provider_code', 'status', 'updated_at']
    or v_status->>'status' is distinct from p_status or (v_status->>'can_start')::boolean is distinct from p_can_start
    or (p_status <> 'not_started' and v_status->>'provider_code' is distinct from 'persona_production') then
    raise exception 'Production Persona status leaked provider evidence or did not show expected member-visible status %', p_status;
  end if;
end;
$$;

do $$
declare
  v_service_rpcs constant text[] := array[
    'public.reserve_brand_business_verification_live_attempt(uuid,uuid,uuid,text)',
    'public.bind_brand_business_verification_live_attempt(uuid,uuid,text,timestamptz)',
    'public.get_persona_production_brand_verification_creation_anchor(uuid,uuid,uuid)',
    'public.record_persona_production_brand_business_verification_event(text,uuid,text,text,timestamptz,text,text)'
  ];
  v_status_rpc constant text := 'public.get_my_brand_business_verification_live_status(uuid)';
  v_policy constant text := 'installment-test-policy-v1';
  v_creator constant uuid := '00000000-0000-0000-0000-000000000100';
  v_editor constant uuid := 'd9600000-0000-4000-8000-000000000001';
  v_other_owner constant uuid := 'd9600000-0000-4000-8000-000000000002';
  v_outsider constant uuid := 'd9600000-0000-4000-8000-000000000003';
  v_other_workspace constant uuid := 'd9610000-0000-4000-8000-000000000001';
  v_sandbox_request constant uuid := 'd9620000-0000-4000-8000-000000000001';
  v_first_request constant uuid := 'd9620000-0000-4000-8000-000000000002';
  v_second_request constant uuid := 'd9620000-0000-4000-8000-000000000003';
  v_template constant text := 'itmpl_LocalProductionVerification';
  v_wrong_template constant text := 'itmpl_LocalOtherVerification';
  v_sandbox_ref constant text := 'inq_LocalSandboxVerification';
  v_first_ref constant text := 'inq_LocalProductionVerification01';
  v_second_ref constant text := 'inq_LocalProductionVerification02';
  v_other_ref constant text := 'inq_LocalProductionVerification03';
  v_intent constant text := 'pi_LocalPersonaProduction';
  v_hash constant text := repeat('a', 64);
  v_today date := (clock_timestamp() at time zone 'UTC')::date;
  v_rpc text;
  v_table text;
  v_workspace uuid;
  v_owner uuid;
  v_profile uuid;
  v_deal record;
  v_sandbox record;
  v_first record;
  v_second record;
  v_other_attempt record;
  v_result record;
  v_anchor timestamptz;
  v_first_at timestamptz;
  v_second_at timestamptz;
  v_quote_id uuid;
begin
  foreach v_rpc in array v_service_rpcs loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'Production Persona service RPC grants are unsafe for %', v_rpc;
    end if;
  end loop;
  if not has_function_privilege('authenticated', v_status_rpc, 'execute')
    or has_function_privilege('anon', v_status_rpc, 'execute')
    or has_function_privilege('service_role', v_status_rpc, 'execute') then
    raise exception 'Production Persona status is not member-only';
  end if;
  foreach v_table in array array['brand_business_verification_live_policy', 'brand_business_verification_live_attempts',
    'brand_business_verification_live_events'] loop
    if not exists (select from pg_catalog.pg_tables where schemaname = 'cosign_private' and tablename = v_table and rowsecurity)
      or has_table_privilege('anon', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.' || v_table, 'select,insert,update,delete')
      or has_table_privilege('service_role', 'cosign_private.' || v_table, 'select,insert,update,delete') then
      raise exception 'Production Persona data table % has direct access', v_table;
    end if;
  end loop;
  if exists (select from cosign_private.brand_business_verification_live_policy where intake_enabled)
    or exists (select from cosign_private.brand_business_verification_live_attempts)
    or exists (select from cosign_private.brand_business_verification_live_events) then
    raise exception 'Migration enabled intake or seeded an approved Production inquiry';
  end if;

  select deal.brand_workspace_id, member.user_id into strict v_workspace, v_owner
    from public.deals deal join public.brand_memberships member on member.workspace_id = deal.brand_workspace_id
      and member.role = 'owner' and member.revoked_at is null
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  update cosign_private.deal_contract_lifecycle_config set enabled = true, active_policy_version = v_policy where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  select * into strict v_deal from pg_temp.make_live_payment_fixture(v_workspace, v_owner, v_creator, v_today, 'canonical');
  insert into cosign_private.stripe_live_signing_policies (policy_version) values (v_policy);
  insert into cosign_private.stripe_live_payment_fee_schedules (currency_code, stripe_fee_basis_points,
    stripe_fee_fixed_minor, schedule_reference, verified_at, valid_until, enabled)
  values ('USD', 290, 30, 'local-persona-production-checkout-fee', now() - interval '1 minute', now() + interval '1 day', true);

  insert into auth.users (id, email) values (v_editor, 'local-persona-editor@example.test'),
    (v_other_owner, 'local-persona-second-owner@example.test'), (v_outsider, 'local-persona-outsider@example.test');
  insert into public.profiles (kind, handle, display_name, owner_user_id, published_at)
    values ('brand', 'local_persona_production_other', 'Persona Verification Other Brand', v_other_owner, now())
    returning id into strict v_profile;
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_other_workspace, v_profile, v_other_owner);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace, v_editor, 'editor'), (v_workspace, v_other_owner, 'owner'),
      (v_other_workspace, v_owner, 'owner'), (v_other_workspace, v_other_owner, 'owner');

  set local role service_role;
  perform pg_temp.expect_persona_production_denied(format('select * from public.reserve_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_workspace, v_owner, v_first_request, v_template), '42501');
  perform set_config('request.jwt.claim.role', '', true);
  perform pg_temp.expect_persona_production_denied(format('select * from public.reserve_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_workspace, v_owner, v_first_request, v_template), '42501');
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform pg_temp.expect_persona_production_denied(format('select * from public.reserve_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_workspace, v_owner, v_first_request, v_template), '55000');
  select * into strict v_sandbox from public.reserve_brand_business_verification_attempt(v_workspace, v_owner, v_sandbox_request);
  if public.bind_brand_business_verification_attempt(v_sandbox.attempt_id, v_owner, v_sandbox_ref, clock_timestamp()) is distinct from true then
    raise exception 'Could not bind the separate real Sandbox inquiry';
  end if;
  perform public.record_persona_brand_business_verification_event('evt_LocalPersonaSandboxApproved', v_workspace,
    v_sandbox_ref, 'verified', clock_timestamp(), v_hash);
  reset role;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  select * into strict v_result from public.get_my_brand_business_verification_status(v_workspace);
  if v_result.status is distinct from 'verified' or v_result.provider_code is distinct from 'persona' then
    raise exception 'Sandbox inquiry did not prove its own separate approval';
  end if;
  perform pg_temp.assert_persona_production_projection(v_workspace, 'not_started', false);
  perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L)',
    v_deal.obligation_id), '55000', 'brand_business_verification_required');
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  perform pg_temp.expect_persona_production_denied(format('select * from public.get_my_brand_business_verification_live_status(%L)',
    v_workspace), '42501');
  reset role;

  -- The old generic status writer can label a row, but a label in that
  -- shared projection cannot act as Production attempt evidence.
  begin
    perform set_config('request.jwt.claim.role', '', true);
    set local role service_role;
    perform public.record_brand_business_verification_provider_result('persona_production',
      'evt_LocalPersonaTaggedOnly', v_workspace, 'inq_LocalProductionTaggedOnly', 'verified', clock_timestamp(), v_hash);
    reset role;
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L)',
      v_deal.obligation_id), '55000', 'brand_business_verification_required');
    reset role;
    raise exception 'Restore the authentic Sandbox verification fixture' using errcode = 'P5081';
  exception when sqlstate 'P5081' then null;
  end;

  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform pg_temp.expect_persona_production_denied(format('select * from public.reserve_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_workspace, v_editor, v_first_request, v_template), '42501', 'brand_workspace_owner_required');
  select * into strict v_first from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, v_first_request, v_template);
  select * into strict v_other_attempt from public.reserve_brand_business_verification_live_attempt(v_other_workspace, v_owner, v_first_request, v_template);
  v_anchor := public.get_persona_production_brand_verification_creation_anchor(v_workspace, v_owner, v_first.attempt_id);
  if v_first.attempt_id is null or v_first.attempt_status is distinct from 'creating' or v_first.provider_reference is not null
    or v_first.attempt_id is not distinct from v_other_attempt.attempt_id or v_anchor is null
    or public.get_persona_production_brand_verification_creation_anchor(v_other_workspace, v_owner, v_first.attempt_id) is not null
    or public.get_persona_production_brand_verification_creation_anchor(v_workspace, v_owner, v_sandbox.attempt_id) is not null
    or (select attempt_id from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, v_first_request, v_template))
      is distinct from v_first.attempt_id
    or (select attempt_id from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, gen_random_uuid(), v_template))
      is distinct from v_first.attempt_id then
    raise exception 'Production reservation or original creation anchor did not preserve the exact scoped attempt';
  end if;
  perform pg_temp.expect_persona_production_denied(format('select * from public.reserve_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_workspace, v_owner, v_first_request, v_wrong_template), '55000', 'brand_business_verification_template_mismatch');
  perform pg_temp.expect_persona_production_denied(format('select public.get_persona_production_brand_verification_creation_anchor(%L,%L,%L)',
    v_workspace, v_editor, v_first.attempt_id), '42501', 'brand_workspace_owner_required');
  reset role;
  update cosign_private.brand_business_verification_live_attempts set updated_at = created_at + interval '2 hours'
    where id = v_first.attempt_id;
  set local role service_role;
  if public.get_persona_production_brand_verification_creation_anchor(v_workspace, v_owner, v_first.attempt_id)
      is distinct from v_anchor then
    raise exception 'Updating attempt metadata moved the original Persona creation anchor';
  end if;
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaBeforeBind', v_first.attempt_id, v_first_ref, 'verified', clock_timestamp(), v_hash, v_template),
    '55000', 'brand_business_verification_attempt_not_active');
  if public.bind_brand_business_verification_live_attempt(v_first.attempt_id, v_owner, v_first_ref,
      v_anchor - interval '10 seconds') is distinct from false then
    raise exception 'Provider inquiry older than the original reservation could bind';
  end if;
  v_first_at := clock_timestamp();
  if public.bind_brand_business_verification_live_attempt(v_first.attempt_id, v_owner, v_first_ref, v_first_at) is distinct from true
    or public.get_persona_production_brand_verification_creation_anchor(v_workspace, v_owner, v_first.attempt_id) is not null
    or public.bind_brand_business_verification_live_attempt(v_first.attempt_id, v_owner, v_other_ref, v_first_at) is distinct from false
    or public.bind_brand_business_verification_live_attempt(v_other_attempt.attempt_id, v_owner, v_other_ref, clock_timestamp()) is distinct from true then
    raise exception 'Binding did not preserve scope, reference immutability, or creation recovery';
  end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaOtherApproved', v_other_attempt.attempt_id,
    v_other_ref, 'verified', clock_timestamp() + interval '1 second', repeat('d', 64), v_template);
  v_first_at := v_first_at + interval '2 seconds';
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaWrongAttempt', v_sandbox.attempt_id, v_sandbox_ref, 'verified', v_first_at, v_hash, v_template),
    'P0002', 'brand_business_verification_attempt_not_found');
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaWrongReference', v_first.attempt_id, v_other_ref, 'verified', v_first_at, v_hash, v_template),
    '55000', 'brand_business_verification_attempt_not_active');
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaWrongTemplate', v_first.attempt_id, v_first_ref, 'verified', v_first_at, v_hash, v_wrong_template),
    '55000', 'brand_business_verification_attempt_not_active');
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaAncientUpdate', v_first.attempt_id, v_first_ref, 'verified', v_anchor - interval '10 seconds', v_hash, v_template),
    '55000', 'brand_business_verification_attempt_not_active');
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaReview', v_first.attempt_id,
    v_first_ref, 'under_review', v_first_at, v_hash, v_template);
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaOlderApproval', v_first.attempt_id,
    v_first_ref, 'verified', v_first_at - interval '1 second', repeat('b', 64), v_template);
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaSameTimeApproval', v_first.attempt_id,
    v_first_ref, 'verified', v_first_at, repeat('c', 64), v_template);
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_editor::text, true);
  set local role authenticated;
  perform pg_temp.assert_persona_production_projection(v_workspace, 'under_review', false);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform pg_temp.assert_persona_production_projection(v_workspace, 'under_review', true);
  perform pg_temp.assert_persona_production_projection(v_other_workspace, 'verified', true);
  perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L)',
    v_deal.obligation_id), '55000', 'brand_business_verification_required');
  reset role;

  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaSameTimeAction', v_first.attempt_id,
    v_first_ref, 'action_required', v_first_at, repeat('d', 64), v_template);
  reset role;
  if (select status from cosign_private.brand_business_verification_live_attempts where id = v_first.attempt_id)
      is distinct from 'action_required' then
    raise exception 'Equal-timestamp action required did not outrank verification and review';
  end if;
  set local role service_role;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaSameTimeRejection', v_first.attempt_id,
    v_first_ref, 'rejected', v_first_at, repeat('e', 64), v_template);
  select * into strict v_second from public.reserve_brand_business_verification_live_attempt(v_workspace, v_other_owner, v_second_request, v_template);
  if v_second.attempt_id is null or v_second.attempt_id is not distinct from v_first.attempt_id
    or v_second.attempt_status is distinct from 'creating'
    or (select attempt_status from public.reserve_brand_business_verification_live_attempt(v_workspace, v_owner, v_first_request, v_template))
      is distinct from 'superseded' then
    raise exception 'Higher-priority signed rejection did not allow a fresh attempt or supersede the old one';
  end if;
  -- A previously acknowledged exact event can retry after supersession. A
  -- new event or changed replay must never reactivate the old identity.
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaReview', v_first.attempt_id,
    v_first_ref, 'under_review', v_first_at, v_hash, v_template);
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaReview', v_first.attempt_id, v_first_ref, 'under_review', v_first_at, repeat('f', 64), v_template),
    '55000', 'brand_business_verification_event_conflict');
  perform pg_temp.expect_persona_production_denied(format('select public.record_persona_production_brand_business_verification_event(%L,%L,%L,%L,%L,%L,%L)',
    'evt_LocalPersonaNewEventForSuperseded', v_first.attempt_id, v_first_ref, 'verified', v_first_at + interval '1 second', v_hash, v_template),
    '55000', 'brand_business_verification_attempt_not_active');
  reset role;

  update public.brand_memberships set revoked_at = clock_timestamp() where workspace_id = v_workspace and user_id = v_other_owner;
  set local role service_role;
  perform pg_temp.expect_persona_production_denied(format('select public.bind_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_second.attempt_id, v_other_owner, v_second_ref, clock_timestamp()), '42501', 'brand_workspace_owner_required');
  perform pg_temp.expect_persona_production_denied(format('select public.get_persona_production_brand_verification_creation_anchor(%L,%L,%L)',
    v_workspace, v_other_owner, v_second.attempt_id), '42501', 'brand_workspace_owner_required');
  v_second_at := clock_timestamp();
  if public.bind_brand_business_verification_live_attempt(v_second.attempt_id, v_owner, v_second_ref, v_second_at) is distinct from true then
    raise exception 'A different active workspace owner could not bind the exact inquiry currently reserved for the workspace';
  end if;
  perform pg_temp.expect_persona_production_denied(format('select public.bind_brand_business_verification_live_attempt(%L,%L,%L,%L)',
    v_second.attempt_id, v_other_owner, v_second_ref, v_second_at), '42501', 'brand_workspace_owner_required');
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_other_owner::text, true);
  set local role authenticated;
  perform pg_temp.expect_persona_production_denied(format('select * from public.get_my_brand_business_verification_live_status(%L)',
    v_workspace), '42501');
  reset role;
  update public.brand_memberships set revoked_at = null where workspace_id = v_workspace and user_id = v_other_owner;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);

  -- Against a deliberately inconsistent restore, an approved row pointing
  -- at another valid workspace's evidence must never unlock this obligation.
  begin
    update cosign_private.brand_business_verification_live_attempts set status = 'verified', last_event_id = 'evt_LocalPersonaOtherApproved'
      where id = v_second.attempt_id;
    set local role authenticated;
    perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L)',
      v_deal.obligation_id), '55000', 'brand_business_verification_required');
    reset role;
    raise exception 'Restore the real pending inquiry before provider verification' using errcode = 'P5082';
  exception when sqlstate 'P5082' then null;
  end;

  v_second_at := v_second_at + interval '2 seconds';
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaExactApproved', v_second.attempt_id,
    v_second_ref, 'verified', v_second_at, v_hash, v_template);
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_temp.assert_persona_production_projection(v_workspace, 'verified', true);
  select * into strict v_result from public.quote_my_stripe_live_payment_intent(v_deal.obligation_id);
  v_quote_id := v_result.quote_id;
  if v_quote_id is null or v_result.amount_minor is distinct from 5000::bigint
    or v_result.brand_total_minor is distinct from 5206::bigint or v_result.payment_intent_id is not null then
    raise exception 'Exact Production approval did not unlock only the signed Live fee quote';
  end if;
  reset role;
  insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled) values ('stripe_live', true);
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform * from public.bind_stripe_live_payment_intent_fee_quote(v_deal.obligation_id, v_quote_id, v_intent,
    5206, 'USD', 'requires_payment_method', true, v_deal.obligation_id, 2, v_quote_id);
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaLateRejection', v_second.attempt_id,
    v_second_ref, 'rejected', v_second_at - interval '1 second', repeat('b', 64), v_template);
  reset role;
  update cosign_private.brand_business_verification_live_policy set intake_enabled = false where singleton;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_temp.assert_persona_production_projection(v_workspace, 'verified', false);
  select * into strict v_result from public.quote_my_stripe_live_payment_intent(v_deal.obligation_id, v_quote_id, v_intent);
  if v_result.quote_id is distinct from v_quote_id or v_result.payment_intent_id is distinct from v_intent then
    raise exception 'An older rejection or paused intake changed the exact already verified checkout';
  end if;
  reset role;
  perform set_config('request.jwt.claim.role', '', true);
  set local role service_role;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaCurrentRejection', v_second.attempt_id,
    v_second_ref, 'rejected', v_second_at + interval '1 second', repeat('c', 64), v_template);
  perform public.record_persona_production_brand_business_verification_event('evt_LocalPersonaExactApproved', v_second.attempt_id,
    v_second_ref, 'verified', v_second_at, v_hash, v_template);
  reset role;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_temp.assert_persona_production_projection(v_workspace, 'rejected', false);
  perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L)',
    v_deal.obligation_id), '55000', 'brand_business_verification_required');
  perform pg_temp.expect_persona_production_denied(format('select * from public.quote_my_stripe_live_payment_intent(%L,%L,%L)',
    v_deal.obligation_id, v_quote_id, v_intent), '55000', 'brand_business_verification_required');
  if (select status from public.get_my_brand_business_verification_status(v_workspace)) is distinct from 'verified' then
    raise exception 'Production decisions rewrote independent Sandbox status';
  end if;
  reset role;
  if (select count(*) from cosign_private.brand_business_verification_live_events) <> 9
    or not exists (select from cosign_private.brand_business_verification_live_attempts where id = v_second.attempt_id
      and last_event_id = 'evt_LocalPersonaCurrentRejection' and status = 'rejected' and template_id = v_template)
    or (select count(*) from cosign_private.stripe_live_payment_quotes where obligation_id = v_deal.obligation_id) <> 1 then
    raise exception 'Denied or replayed verification changed exact Production evidence or added a checkout';
  end if;
end;
$$;

rollback;
select 'persona_production_brand_verification PASS' as result;

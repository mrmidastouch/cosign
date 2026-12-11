-- Rollback-only inquiries and provider evidence. Export through the actual
-- authenticated account RPC without contacting Persona or changing policy.
begin;

create function pg_temp.persona_export_provider_state()
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'live_attempts', (select jsonb_agg(row_data order by row_data.id)
      from cosign_private.brand_business_verification_live_attempts row_data),
    'live_events', (select jsonb_agg(row_data order by row_data.provider_event_id)
      from cosign_private.brand_business_verification_live_events row_data),
    'live_policy', (select jsonb_agg(row_data order by row_data.singleton)
      from cosign_private.brand_business_verification_live_policy row_data),
    'sandbox_statuses', (select jsonb_agg(row_data order by row_data.workspace_id)
      from cosign_private.brand_business_verifications row_data),
    'sandbox_attempts', (select jsonb_agg(row_data order by row_data.id)
      from cosign_private.brand_business_verification_attempts row_data),
    'sandbox_events', (select jsonb_agg(row_data order by row_data.provider_code, row_data.provider_event_id)
      from cosign_private.brand_business_verification_events row_data),
    'outbox', (select count(*) from cosign_private.notification_delivery_outbox)
  );
$$;

do $$
declare
  v_export_rpc constant text := 'public.export_my_account_data(uuid)';
  v_base_rpc constant text := 'cosign_private.export_my_account_data_live_verification_base(uuid)';
  v_owner constant uuid := 'd9800000-0000-4000-8000-000000000001';
  v_empty_owner constant uuid := 'd9800000-0000-4000-8000-000000000002';
  v_creating_owner constant uuid := 'd9800000-0000-4000-8000-000000000003';
  v_hidden_owner constant uuid := 'd9800000-0000-4000-8000-000000000004';
  v_editor constant uuid := 'd9800000-0000-4000-8000-000000000005';
  v_outsider constant uuid := 'd9800000-0000-4000-8000-000000000006';
  v_live_workspace constant uuid := 'd9810000-0000-4000-8000-000000000001';
  v_empty_workspace constant uuid := 'd9810000-0000-4000-8000-000000000002';
  v_creating_workspace constant uuid := 'd9810000-0000-4000-8000-000000000003';
  v_hidden_workspace constant uuid := 'd9810000-0000-4000-8000-000000000004';
  v_shared_export_request constant uuid := 'd9820000-0000-4000-8000-000000000001';
  v_live_request_first constant uuid := 'd9830000-0000-4000-8000-000000000001';
  v_live_request_final constant uuid := 'd9830000-0000-4000-8000-000000000002';
  v_live_request_creating constant uuid := 'd9830000-0000-4000-8000-000000000003';
  v_live_request_hidden constant uuid := 'd9830000-0000-4000-8000-000000000004';
  v_sandbox_request constant uuid := 'd9830000-0000-4000-8000-000000000005';
  v_template constant text := 'itmpl_LocalExportPrivateTemplate';
  v_first_ref constant text := 'inq_LocalExportPrivateFirst';
  v_final_ref constant text := 'inq_LocalExportPrivateFinal';
  v_hidden_ref constant text := 'inq_LocalExportPrivateHidden';
  v_sandbox_ref constant text := 'inq_LocalExportPrivateSandbox';
  v_hash constant text := repeat('a123b456', 8);
  v_actor uuid;
  v_role text;
  v_workspace record;
  v_profile uuid;
  v_first record;
  v_final record;
  v_creating record;
  v_hidden record;
  v_sandbox record;
  v_verified record;
  v_live_current jsonb;
  v_empty_current jsonb;
  v_creating_current jsonb;
  v_hidden_current jsonb;
  v_first_history jsonb;
  v_final_history jsonb;
  v_creating_history jsonb;
  v_hidden_history jsonb;
  v_sandbox_current jsonb;
  v_sandbox_history jsonb;
  v_export jsonb;
  v_retry jsonb;
  v_before jsonb;
  v_secret text;
begin
  if not has_function_privilege('authenticated', v_export_rpc, 'execute') then
    raise exception 'The normal authenticated export RPC is unavailable';
  end if;
  foreach v_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(v_role, v_base_rpc, 'execute')
      or (v_role <> 'authenticated' and has_function_privilege(v_role, v_export_rpc, 'execute')) then
      raise exception 'The account export or its old base grants direct access to %', v_role;
    end if;
  end loop;
  foreach v_actor in array array[v_owner, v_empty_owner, v_creating_owner, v_hidden_owner, v_editor, v_outsider] loop
    insert into auth.users (id, email, created_at, updated_at, confirmed_at)
      values (v_actor, 'production-persona-export-' || right(v_actor::text, 4) || '@example.test', now(), now(), now());
  end loop;
  for v_workspace in select * from (values (v_live_workspace, v_owner, 'live'), (v_empty_workspace, v_empty_owner, 'empty'),
    (v_creating_workspace, v_creating_owner, 'creating'), (v_hidden_workspace, v_hidden_owner, 'hidden'))
    row_data(id, owner_user_id, suffix) loop
    insert into public.profiles (kind, handle, display_name, owner_user_id)
      values ('brand', 'production_export_' || v_workspace.suffix, 'Production Export Brand', v_workspace.owner_user_id)
      returning id into strict v_profile;
    insert into public.brand_workspaces (id, profile_id, created_by_user_id)
      values (v_workspace.id, v_profile, v_workspace.owner_user_id);
    insert into public.brand_memberships (workspace_id, user_id, role)
      values (v_workspace.id, v_workspace.owner_user_id, 'owner');
  end loop;
  insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
  values (v_live_workspace, v_editor, 'editor', null), (v_empty_workspace, v_editor, 'editor', null),
    (v_creating_workspace, v_editor, 'owner', clock_timestamp()), (v_empty_workspace, v_owner, 'editor', null),
    (v_creating_workspace, v_owner, 'owner', null);
  insert into cosign_private.brand_business_verification_live_policy (singleton, intake_enabled) values (true, true)
    on conflict (singleton) do update set intake_enabled = excluded.intake_enabled;

  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select * into strict v_first from public.reserve_brand_business_verification_live_attempt(v_live_workspace, v_owner, v_live_request_first, v_template);
  if public.bind_brand_business_verification_live_attempt(v_first.attempt_id, v_owner, v_first_ref, clock_timestamp())
    is distinct from true then raise exception 'Could not bind first Production inquiry'; end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalExportPrivateAction', v_first.attempt_id,
    v_first_ref, 'action_required', clock_timestamp(), v_hash, v_template);
  select * into strict v_final from public.reserve_brand_business_verification_live_attempt(v_live_workspace, v_owner, v_live_request_final, v_template);
  if v_final.attempt_id = v_first.attempt_id
    or public.bind_brand_business_verification_live_attempt(v_final.attempt_id, v_owner, v_final_ref, clock_timestamp())
      is distinct from true then raise exception 'Could not bind replacement Production inquiry'; end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalExportPrivateVerified', v_final.attempt_id,
    v_final_ref, 'verified', clock_timestamp(), v_hash, v_template);
  select * into strict v_creating from public.reserve_brand_business_verification_live_attempt(v_creating_workspace, v_owner,
    v_live_request_creating, v_template);
  select * into strict v_hidden from public.reserve_brand_business_verification_live_attempt(v_hidden_workspace, v_hidden_owner,
    v_live_request_hidden, v_template);
  if public.bind_brand_business_verification_live_attempt(v_hidden.attempt_id, v_hidden_owner, v_hidden_ref, clock_timestamp())
    is distinct from true then raise exception 'Could not bind unrelated Production inquiry'; end if;
  perform public.record_persona_production_brand_business_verification_event('evt_LocalExportPrivateHidden', v_hidden.attempt_id,
    v_hidden_ref, 'verified', clock_timestamp(), v_hash, v_template);
  select * into strict v_sandbox from public.reserve_brand_business_verification_attempt(v_live_workspace, v_owner, v_sandbox_request);
  if public.bind_brand_business_verification_attempt(v_sandbox.attempt_id, v_owner, v_sandbox_ref, clock_timestamp())
    is distinct from true then raise exception 'Could not bind the independent Sandbox inquiry'; end if;
  perform public.record_persona_brand_business_verification_event('evt_LocalExportPrivateSandbox',
    v_live_workspace, v_sandbox_ref, 'verified', clock_timestamp(), v_hash);
  reset role;

  select * into strict v_verified from cosign_private.brand_business_verification_live_attempts where id = v_final.attempt_id;
  v_live_current := jsonb_build_object('workspace_id', v_live_workspace, 'status', 'verified',
    'provider_code', 'persona_production', 'updated_at', v_verified.updated_at);
  v_final_history := jsonb_build_object('workspace_id', v_live_workspace, 'status', 'verified',
    'created_at', v_verified.created_at, 'updated_at', v_verified.updated_at, 'provider_occurred_at', v_verified.provider_occurred_at);
  select * into strict v_verified from cosign_private.brand_business_verification_live_attempts where id = v_first.attempt_id;
  v_first_history := jsonb_build_object('workspace_id', v_live_workspace, 'status', 'superseded',
    'created_at', v_verified.created_at, 'updated_at', v_verified.updated_at, 'provider_occurred_at', v_verified.provider_occurred_at);
  select * into strict v_verified from cosign_private.brand_business_verification_live_attempts where id = v_creating.attempt_id;
  v_creating_current := jsonb_build_object('workspace_id', v_creating_workspace, 'status', 'pending',
    'provider_code', 'persona_production', 'updated_at', v_verified.updated_at);
  v_creating_history := jsonb_build_object('workspace_id', v_creating_workspace, 'status', 'pending',
    'created_at', v_verified.created_at, 'updated_at', v_verified.updated_at);
  select * into strict v_verified from cosign_private.brand_business_verification_live_attempts where id = v_hidden.attempt_id;
  v_hidden_current := jsonb_build_object('workspace_id', v_hidden_workspace, 'status', 'verified',
    'provider_code', 'persona_production', 'updated_at', v_verified.updated_at);
  v_hidden_history := jsonb_build_object('workspace_id', v_hidden_workspace, 'status', 'verified',
    'created_at', v_verified.created_at, 'updated_at', v_verified.updated_at, 'provider_occurred_at', v_verified.provider_occurred_at);
  v_empty_current := jsonb_build_object('workspace_id', v_empty_workspace, 'status', 'not_started');
  select * into strict v_verified from cosign_private.brand_business_verifications where workspace_id = v_live_workspace;
  v_sandbox_current := jsonb_build_object('workspace_id', v_live_workspace, 'status', 'verified', 'provider_code', 'persona',
    'provider_occurred_at', v_verified.provider_occurred_at, 'verified_at', v_verified.verified_at, 'updated_at', v_verified.updated_at);
  select * into strict v_verified from cosign_private.brand_business_verification_attempts where id = v_sandbox.attempt_id;
  v_sandbox_history := jsonb_build_object('workspace_id', v_live_workspace, 'status', 'verified',
    'created_at', v_verified.created_at, 'updated_at', v_verified.updated_at, 'provider_occurred_at', v_verified.provider_occurred_at);
  v_before := pg_temp.persona_export_provider_state();

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.auth_time', extract(epoch from now())::bigint::text, true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_export := public.export_my_account_data(v_shared_export_request);
  v_retry := public.export_my_account_data(v_shared_export_request);
  if v_export->>'status' is distinct from 'ready' or v_export->>'export_version' is distinct from '2026-12-03.v1'
    or v_export->>'request_id' is distinct from v_shared_export_request::text
    or v_export #> '{data,brand_business_verifications_live}'
      is distinct from jsonb_build_array(v_live_current, v_empty_current, v_creating_current)
    or v_export #> '{data,brand_business_verification_live_attempts}'
      is distinct from jsonb_build_array(v_first_history, v_final_history, v_creating_history)
    or v_export #> '{data,brand_business_verifications}'
      is distinct from jsonb_build_array(v_sandbox_current, v_empty_current,
        jsonb_build_object('workspace_id', v_creating_workspace, 'status', 'not_started'))
    or v_export #> '{data,brand_business_verification_attempts}' is distinct from jsonb_build_array(v_sandbox_history)
    or v_retry #> '{data,brand_business_verifications_live}' is distinct from v_export #> '{data,brand_business_verifications_live}'
    or v_retry #> '{data,brand_business_verification_live_attempts}' is distinct from v_export #> '{data,brand_business_verification_live_attempts}' then
    raise exception 'Owner export omitted coarse current state or scoped history, changed Sandbox fields, or failed replay';
  end if;

  foreach v_secret in array array[v_template, v_first_ref, v_final_ref, v_hidden_ref, v_sandbox_ref, v_hash,
    'evt_LocalExportPrivateAction', 'evt_LocalExportPrivateVerified', 'evt_LocalExportPrivateSandbox', 'evt_LocalExportPrivateHidden',
    v_first.attempt_id::text, v_final.attempt_id::text, v_creating.attempt_id::text, v_hidden.attempt_id::text,
    v_live_request_first::text, v_live_request_final::text, v_live_request_creating::text,
    v_live_request_hidden::text, v_sandbox_request::text, 'intake_enabled'] loop
    if position(v_secret in v_export::text) <> 0 then
      raise exception 'Export leaked a private Persona value';
    end if;
  end loop;

  -- The same request identifier stays account-scoped. Membership conveys the
  -- workspace-visible current row but does not grant Production history.
  perform set_config('request.jwt.claim.sub', v_editor::text, true);
  v_export := public.export_my_account_data(v_shared_export_request);
  if v_export #>> '{account,email}' is distinct from 'production-persona-export-0005@example.test'
    or v_export #> '{data,brand_business_verifications_live}' is distinct from jsonb_build_array(v_live_current, v_empty_current)
    or v_export #> '{data,brand_business_verification_live_attempts}' is distinct from '[]'::jsonb
    or v_export #> '{data,brand_business_verifications}' is distinct from jsonb_build_array(v_sandbox_current, v_empty_current)
    or v_export #> '{data,brand_business_verification_attempts}' is distinct from '[]'::jsonb then
    raise exception 'An editor export crossed account scope or exposed owner/revoked inquiry history';
  end if;

  perform set_config('request.jwt.claim.sub', v_hidden_owner::text, true);
  v_export := public.export_my_account_data(v_shared_export_request);
  if v_export #> '{data,brand_business_verifications_live}' is distinct from jsonb_build_array(v_hidden_current)
    or v_export #> '{data,brand_business_verification_live_attempts}' is distinct from jsonb_build_array(v_hidden_history) then
    raise exception 'An independent workspace owner did not receive only their own Production rows';
  end if;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  v_export := public.export_my_account_data(v_shared_export_request);
  if v_export #> '{data,brand_business_verifications_live}' is distinct from '[]'::jsonb
    or v_export #> '{data,brand_business_verification_live_attempts}' is distinct from '[]'::jsonb
    or v_export #> '{data,brand_business_verifications}' is distinct from '[]'::jsonb
    or v_export #> '{data,brand_business_verification_attempts}' is distinct from '[]'::jsonb then
    raise exception 'An unrelated account received Brand verification data';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.export_my_account_data(v_shared_export_request);
    raise exception 'An account export succeeded without an authenticated owner claim';
  exception when invalid_authorization_specification then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
  reset role;

  update public.brand_memberships set revoked_at = clock_timestamp()
    where workspace_id = v_creating_workspace and user_id = v_owner;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_export := public.export_my_account_data(v_shared_export_request);
  if v_export #> '{data,brand_business_verifications_live}' is distinct from jsonb_build_array(v_live_current, v_empty_current)
    or v_export #> '{data,brand_business_verification_live_attempts}' is distinct from jsonb_build_array(v_first_history, v_final_history)
    or v_export #> '{data,brand_business_verifications}' is distinct from jsonb_build_array(v_sandbox_current, v_empty_current)
    or v_export #> '{data,brand_business_verification_attempts}' is distinct from jsonb_build_array(v_sandbox_history) then
    raise exception 'Reusing an existing export request kept access revoked from its former workspace owner';
  end if;
  reset role;

  foreach v_actor in array array[v_owner, v_editor, v_hidden_owner, v_outsider] loop
    if (select count(*) from cosign_private.account_data_export_requests where owner_user_id = v_actor
        and request_id = v_shared_export_request and export_version = '2026-12-03.v1') <> 1
      or (select count(*) from public.audit_events where actor_user_id = v_actor and action = 'account_data_export_requested'
        and subject_type = 'account_data_export_request' and subject_id = v_shared_export_request) <> 1 then
      raise exception 'Export replay did not preserve one versioned request and audit event per account';
    end if;
  end loop;
  if pg_temp.persona_export_provider_state() is distinct from v_before then
    raise exception 'Reading account data mutated Production or Sandbox verification or delivery';
  end if;
end;
$$;

rollback;
select 'account_export_production_brand_verification PASS' as result;

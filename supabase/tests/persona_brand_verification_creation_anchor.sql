-- Verify the service-only recovery timestamp for an exact unbound Persona reservation.
begin;

insert into auth.users (id, email) values
  ('ca140000-0000-4000-8000-000000000001', 'persona-anchor-owner@example.test'),
  ('ca140000-0000-4000-8000-000000000002', 'persona-anchor-editor@example.test'),
  ('ca140000-0000-4000-8000-000000000003', 'persona-anchor-primary-owner@example.test');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('ca140000-0000-4000-8000-000000000010', 'brand', 'persona-anchor-fixture',
    'Disposable Persona Brand', 'ca140000-0000-4000-8000-000000000003'),
  ('ca140000-0000-4000-8000-000000000011', 'brand', 'persona-anchor-other-workspace',
    'Disposable Other Persona Brand', 'ca140000-0000-4000-8000-000000000001');
insert into public.brand_workspaces (id, profile_id, created_by_user_id) values
  ('ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000010',
    'ca140000-0000-4000-8000-000000000003'),
  ('ca140000-0000-4000-8000-000000000021', 'ca140000-0000-4000-8000-000000000011',
    'ca140000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role) values
  ('ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000001', 'owner'),
  ('ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000002', 'editor'),
  ('ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000003', 'owner'),
  ('ca140000-0000-4000-8000-000000000021', 'ca140000-0000-4000-8000-000000000001', 'owner');

do $$
declare
  v_signature text := 'public.get_persona_brand_verification_creation_anchor(uuid,uuid,uuid)';
  v_role text;
begin
  if has_function_privilege('anon', v_signature, 'execute')
      or has_function_privilege('authenticated', v_signature, 'execute')
      or not has_function_privilege('service_role', v_signature, 'execute') then
    raise exception 'Persona creation anchor RPC grants are incorrect';
  end if;
  foreach v_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_any_column_privilege(v_role, 'cosign_private.brand_business_verification_attempts', 'select') then
      raise exception '% can read the private Persona attempt table', v_role;
    end if;
  end loop;
end;
$$;

select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
select set_config('cosign.test.persona_anchor_attempt', attempt_id::text, true)
  from public.reserve_brand_business_verification_attempt(
    'ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000001',
    'ca140000-0000-4000-8000-000000000030');
select set_config('cosign.test.persona_anchor_other_attempt', attempt_id::text, true)
  from public.reserve_brand_business_verification_attempt(
    'ca140000-0000-4000-8000-000000000021', 'ca140000-0000-4000-8000-000000000001',
    'ca140000-0000-4000-8000-000000000030');
reset role;

-- Separate updated_at from the persisted creation time to catch a sliding retry window.
update cosign_private.brand_business_verification_attempts
  set updated_at = created_at + interval '2 hours'
  where id = current_setting('cosign.test.persona_anchor_attempt')::uuid;
select set_config('cosign.test.persona_anchor_created_at', created_at::text, true)
  from cosign_private.brand_business_verification_attempts
  where id = current_setting('cosign.test.persona_anchor_attempt')::uuid;

set local role service_role;
do $$
declare
  v_workspace uuid := 'ca140000-0000-4000-8000-000000000020';
  v_other_workspace uuid := 'ca140000-0000-4000-8000-000000000021';
  v_owner uuid := 'ca140000-0000-4000-8000-000000000001';
  v_attempt uuid := current_setting('cosign.test.persona_anchor_attempt')::uuid;
  v_other_attempt uuid := current_setting('cosign.test.persona_anchor_other_attempt')::uuid;
  v_created_at timestamptz := current_setting('cosign.test.persona_anchor_created_at')::timestamptz;
  v_jwt_role text;
begin
  if v_created_at is null
      or public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner, v_attempt)
        is distinct from v_created_at
      or (select attempt_id from public.reserve_brand_business_verification_attempt(
        v_workspace, v_owner, 'ca140000-0000-4000-8000-000000000030')) is distinct from v_attempt
      or public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner, v_attempt)
        is distinct from v_created_at then
    raise exception 'Persona recovery failed to return the original immutable reservation time';
  end if;

  if public.get_persona_brand_verification_creation_anchor(v_other_workspace, v_owner, v_attempt) is not null
      or public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner, v_other_attempt) is not null
      or public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner,
        'ca140000-0000-4000-8000-000000000099') is not null then
    raise exception 'Persona creation anchor crossed workspaces or accepted another attempt';
  end if;

  begin
    perform public.get_persona_brand_verification_creation_anchor(v_workspace,
      'ca140000-0000-4000-8000-000000000002', v_attempt);
    raise exception 'An editor could read the Persona creation anchor';
  exception when insufficient_privilege then null;
  end;
  foreach v_jwt_role in array array['authenticated', ''] loop
    perform set_config('request.jwt.claim.role', v_jwt_role, true);
    begin
      perform public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner, v_attempt);
      raise exception 'A non-service JWT could read the Persona creation anchor';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.role', 'service_role', true);
end;
$$;
reset role;

update public.brand_memberships set revoked_at = clock_timestamp()
  where workspace_id = 'ca140000-0000-4000-8000-000000000020'
    and user_id = 'ca140000-0000-4000-8000-000000000001';
set local role service_role;
do $$
begin
  perform public.get_persona_brand_verification_creation_anchor(
    'ca140000-0000-4000-8000-000000000020', 'ca140000-0000-4000-8000-000000000001',
    current_setting('cosign.test.persona_anchor_attempt')::uuid);
  raise exception 'A revoked Brand owner could read the Persona creation anchor';
exception when insufficient_privilege then null;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = null
  where workspace_id = 'ca140000-0000-4000-8000-000000000020'
    and user_id = 'ca140000-0000-4000-8000-000000000001';
set local role service_role;
do $$
declare
  v_workspace uuid := 'ca140000-0000-4000-8000-000000000020';
  v_owner uuid := 'ca140000-0000-4000-8000-000000000001';
  v_attempt uuid := current_setting('cosign.test.persona_anchor_attempt')::uuid;
begin
  if not public.bind_brand_business_verification_attempt(v_attempt, v_owner,
      'inq_PersonaCreationAnchorFixture', clock_timestamp()) then
    raise exception 'The real Persona reservation could not be bound';
  end if;
  if public.get_persona_brand_verification_creation_anchor(v_workspace, v_owner, v_attempt) is not null then
    raise exception 'A bound Persona inquiry could still enter creation recovery';
  end if;
end;
$$;
reset role;
rollback;

select 'persona_brand_verification_creation_anchor PASS' as result;

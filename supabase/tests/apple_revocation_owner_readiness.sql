-- All Auth identities and credential envelopes are synthetic and roll back.
begin;

create function pg_temp.apple_readiness_state(p_owners uuid[])
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'owners', (select jsonb_agg(owner_row order by owner_row.id)
      from auth.users owner_row where owner_row.id = any(p_owners)),
    'identities', (select jsonb_agg(identity_row order by identity_row.user_id, identity_row.provider, identity_row.provider_id)
      from auth.identities identity_row where identity_row.user_id = any(p_owners)),
    'credentials', (select jsonb_agg(credential order by credential.owner_user_id)
      from cosign_private.apple_sign_in_revocation_credentials credential),
    'deletion_requests', (select jsonb_agg(request order by request.request_id)
      from cosign_private.account_deletion_requests request),
    'audits', (select count(*) from public.audit_events)
  );
$$;

do $$
declare
  v_first constant uuid := 'd8500000-0000-4000-8000-000000000001';
  v_second constant uuid := 'd8500000-0000-4000-8000-000000000002';
  v_google constant uuid := 'd8500000-0000-4000-8000-000000000003';
  v_unsaved constant uuid := 'd8500000-0000-4000-8000-000000000004';
  v_first_subject constant text := 'qa-readiness-apple-one';
  v_second_subject constant text := 'qa-readiness-apple-two';
  v_changed_subject constant text := 'QA-READINESS-APPLE-ONE';
  v_owners constant uuid[] := array[v_first, v_second, v_google, v_unsaved];
  v_rpc constant regprocedure := 'public.get_my_apple_sign_in_revocation_readiness()'::regprocedure;
  v_first_envelope constant text := 'v1.' || repeat('a', 16) || '.' || repeat('b', 24);
  v_second_envelope constant text := 'v1.' || repeat('a', 16) || '.' || repeat('c', 24);
  v_updated_envelope constant text := 'v1.' || repeat('a', 16) || '.' || repeat('d', 24);
  v_stage record;
  v_owner record;
  v_before jsonb;
begin
  if not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('service_role', v_rpc, 'execute')
      or has_table_privilege('authenticated', 'cosign_private.apple_sign_in_revocation_credentials', 'select')
      or not exists (select from pg_catalog.pg_proc routine where routine.oid = v_rpc
        and routine.pronargs = 0 and routine.prorettype = 'boolean'::regtype
        and not routine.proretset) then
    raise exception 'Readiness must be an authenticated, owner-only scalar Boolean';
  end if;

  insert into auth.users (id) values (v_first), (v_second), (v_google), (v_unsaved);
  insert into auth.identities (provider_id, user_id, provider) values
    (v_first_subject, v_first, 'apple'),
    (v_second_subject, v_second, 'apple'),
    ('qa-readiness-other-provider', v_second, 'google'),
    (v_second_subject, v_google, 'google'),
    ('qa-readiness-apple-unsaved', v_unsaved, 'apple');
  perform set_config('request.jwt.claim.role', 'service_role', true);
  set local role service_role;
  if public.store_apple_sign_in_revocation_credential(
      v_first, v_first_subject, 'd8600000-0000-4000-8000-000000000001', v_first_envelope) is distinct from true
      or public.store_apple_sign_in_revocation_credential(
        v_second, v_second_subject, 'd8600000-0000-4000-8000-000000000002', v_second_envelope) is distinct from true then
    raise exception 'Could not seed two independent synthetic Apple grants';
  end if;
  reset role;

  for v_stage in select * from (values
    (1, 'exact grant', true),
    (2, 'multiple Apple identities', false),
    (3, 'case-changed subject', false),
    (4, 'corrected grant', true),
    (5, 'unlinked Apple identity with a stale grant', false),
    (6, 'linked Apple identity with a removed grant', false)
  ) as stages(step, label, first_ready) order by step loop
    case v_stage.step
      when 2 then
        -- The Auth pair (provider_id, provider) is unique. These are different subjects.
        insert into auth.identities (provider_id, user_id, provider)
          values ('qa-readiness-apple-one-extra', v_first, 'apple');
      when 3 then
        delete from auth.identities where user_id = v_first and provider_id = 'qa-readiness-apple-one-extra';
        update auth.identities set provider_id = v_changed_subject where user_id = v_first and provider = 'apple';
      when 4 then
        perform set_config('request.jwt.claim.role', 'service_role', true);
        set local role service_role;
        if public.store_apple_sign_in_revocation_credential(
            v_first, v_changed_subject, 'd8600000-0000-4000-8000-000000000003', v_updated_envelope) is distinct from true then
          raise exception 'Could not correct the synthetic grant after relinking';
        end if;
        reset role;
      when 5 then
        delete from auth.identities where user_id = v_first and provider = 'apple';
      when 6 then
        insert into auth.identities (provider_id, user_id, provider) values (v_changed_subject, v_first, 'apple');
        delete from cosign_private.apple_sign_in_revocation_credentials where owner_user_id = v_first;
      else
        null;
    end case;

    v_before := pg_temp.apple_readiness_state(v_owners);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    set local role authenticated;
    for v_owner in select * from (values
      (v_first, v_stage.first_ready), (v_second, true), (v_google, false), (v_unsaved, false)
    ) as owners(id, ready) loop
      perform set_config('request.jwt.claim.sub', v_owner.id::text, true);
      if public.get_my_apple_sign_in_revocation_readiness() is distinct from v_owner.ready then
        raise exception 'Readiness used the wrong provider, grant or owner in case %', v_stage.label;
      end if;
    end loop;

    perform set_config('request.jwt.claim.sub', '', true);
    begin
      perform public.get_my_apple_sign_in_revocation_readiness();
      raise exception 'The authenticated database role could read readiness without an owner claim';
    exception when invalid_authorization_specification then
      if sqlerrm <> 'authentication_required' then raise; end if;
    end;
    reset role;
    if pg_temp.apple_readiness_state(v_owners) is distinct from v_before then
      raise exception 'Readiness modified Auth, credential, deletion or audit state in case %', v_stage.label;
    end if;
  end loop;
end;
$$;

rollback;
select 'apple_revocation_owner_readiness PASS' as result;

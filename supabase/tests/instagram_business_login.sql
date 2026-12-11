-- Disposable-only regression. No Meta calls or hosted writes are performed.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.instagram_oauth_attempts'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.instagram_connection_credentials'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.instagram_provider_callback_receipts'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.instagram_data_deletion_requests'::regclass)
      or has_table_privilege('anon', 'cosign_private.instagram_oauth_attempts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.instagram_connection_credentials', 'select')
      or has_table_privilege('service_role', 'cosign_private.instagram_connection_credentials', 'select')
      or has_table_privilege('anon', 'cosign_private.instagram_data_deletion_requests', 'select')
      or has_table_privilege('authenticated', 'cosign_private.instagram_data_deletion_requests', 'select')
      or has_table_privilege('service_role', 'cosign_private.instagram_data_deletion_requests', 'select')
      or has_column_privilege('authenticated', 'public.creator_social_connections',
        'provider_account_id', 'select')
      or has_function_privilege('anon', 'public.create_instagram_oauth_attempt(text,uuid)', 'execute')
      or has_function_privilege('anon', 'public.create_instagram_oauth_attempt_for_surface(text,uuid,text)', 'execute')
      or has_function_privilege('authenticated', 'public.claim_instagram_oauth_attempt(text)', 'execute')
      or has_function_privilege('anon', 'public.store_instagram_oauth_connection(text,text,text,text,text,text,timestamptz,text[])', 'execute')
      or has_function_privilege('authenticated', 'public.revoke_instagram_oauth_connections(text,text)', 'execute')
      or has_function_privilege('anon', 'public.complete_instagram_data_deletion(text,text,text)', 'execute')
      or has_function_privilege('authenticated', 'public.get_instagram_data_deletion_status(text)', 'execute')
      or not has_function_privilege('service_role', 'public.create_instagram_oauth_attempt(text,uuid)', 'execute')
      or not has_function_privilege('service_role', 'public.create_instagram_oauth_attempt_for_surface(text,uuid,text)', 'execute')
      or not has_function_privilege('service_role', 'public.claim_instagram_oauth_attempt(text)', 'execute')
      or not has_function_privilege('service_role', 'public.revoke_instagram_oauth_connections(text,text)', 'execute')
      or not has_function_privilege('service_role', 'public.complete_instagram_data_deletion(text,text,text)', 'execute')
      or not has_function_privilege('service_role', 'public.get_instagram_data_deletion_status(text)', 'execute') then
    raise exception 'Instagram private token access, safe column grants, or service-only RPC grants are wrong';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('61000000-0000-4000-8000-000000000001', 'instagram-owner@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('62000000-0000-4000-8000-000000000001', 'creator', 'instagram-test-owner',
  'Instagram Test Owner', '61000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('61000000-0000-4000-8000-000000000001',
  '62000000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
-- Call service-only RPCs as the test owner while the JWT claim carries the
-- service_role identity. The owner can then verify that private token rows are
-- actually deleted without granting the service_role table-level reads.
do $$
declare
  v_state constant text := pg_catalog.repeat('a', 64);
  v_wrong_scope_state constant text := pg_catalog.repeat('b', 64);
  v_claim_count integer;
  v_surface text;
  v_connection jsonb;
  v_connection_id uuid;
begin
  perform public.create_instagram_oauth_attempt(
    v_state, '61000000-0000-4000-8000-000000000001');
  select count(*) into v_claim_count
    from public.claim_instagram_oauth_attempt(v_state);
  if v_claim_count <> 1 then
    raise exception 'Instagram OAuth state could not be claimed once';
  end if;
  select count(*) into v_claim_count
    from public.claim_instagram_oauth_attempt(v_state);
  if v_claim_count <> 0 then
    raise exception 'Instagram OAuth state could be replayed';
  end if;

  perform public.create_instagram_oauth_attempt_for_surface(
    pg_catalog.repeat('9', 64), '61000000-0000-4000-8000-000000000001', 'web');
  select completion_surface into v_surface
    from public.claim_instagram_oauth_attempt(pg_catalog.repeat('9', 64));
  if v_surface <> 'web' then
    raise exception 'Instagram web OAuth attempt did not retain its completion surface';
  end if;

  perform public.create_instagram_oauth_attempt(
    v_wrong_scope_state, '61000000-0000-4000-8000-000000000001');
  perform public.claim_instagram_oauth_attempt(v_wrong_scope_state);
  begin
    perform public.store_instagram_oauth_connection(
      v_wrong_scope_state, '17900000000000001', '17841400000000001',
      'scope_test', pg_catalog.repeat('A', 48), 'abcdefghijklmnop',
      now() + interval '60 days',
      array['instagram_business_basic', 'instagram_business_manage_messages']);
    raise exception 'Instagram credential store accepted a scope beyond basic identity';
  exception when sqlstate '22023' then
    null;
  end;

  v_connection := public.store_instagram_oauth_connection(
    v_state, '17900000000000000', '17841400000000000',
    'cosign_qa_creator', pg_catalog.repeat('B', 48), 'abcdefghijklmnop',
    now() + interval '60 days', array['instagram_business_basic']);
  if v_connection ->> 'platform' <> 'instagram'
      or v_connection ->> 'state' <> 'connected'
      or v_connection ->> 'display_handle' <> 'cosign_qa_creator'
      or v_connection ? 'provider_account_id'
      or v_connection ? 'access_token' then
    raise exception 'Instagram verified connection returned unsafe or incomplete metadata';
  end if;
  v_connection_id := (v_connection ->> 'id')::uuid;

  perform public.disconnect_instagram_oauth_connection(
    '61000000-0000-4000-8000-000000000001', v_connection_id);
  if exists (
    select 1 from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = v_connection_id
  ) then
    raise exception 'Instagram disconnect retained server-side credentials';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.role', 'service_role', false);
do $$
declare
  v_state constant text := pg_catalog.repeat('c', 64);
  v_delete_state constant text := pg_catalog.repeat('e', 64);
  v_callback_hash constant text := pg_catalog.repeat('f', 64);
  v_confirmation_code_hash constant text := pg_catalog.repeat('1', 64);
  v_connection_id uuid;
  v_delete_connection_id uuid;
  v_connection jsonb;
  v_deletion jsonb;
  v_audit_count integer;
begin
  perform public.create_instagram_oauth_attempt(
    v_state, '61000000-0000-4000-8000-000000000001');
  perform public.claim_instagram_oauth_attempt(v_state);
  v_connection := public.store_instagram_oauth_connection(
    v_state, '17900000000000000', '17841400000000000',
    'cosign_qa_creator', pg_catalog.repeat('C', 48), 'ponmlkjihgfedcba',
    now() + interval '60 days', array['instagram_business_basic']);
  v_connection_id := (v_connection ->> 'id')::uuid;
  if public.revoke_instagram_oauth_connections(
      pg_catalog.repeat('d', 64), '17841400000000000') <> 1 then
    raise exception 'Instagram deauthorization did not revoke the verified account';
  end if;
  if public.revoke_instagram_oauth_connections(
      pg_catalog.repeat('d', 64), '17841400000000000') <> 0 then
    raise exception 'Instagram deauthorization replay was not ignored';
  end if;
  if exists (
    select 1 from cosign_private.instagram_connection_credentials credentials
    where credentials.connection_id = v_connection_id
  ) then
    raise exception 'Instagram deauthorization retained server-side credentials';
  end if;

  perform public.create_instagram_oauth_attempt(
    v_delete_state, '61000000-0000-4000-8000-000000000001');
  perform public.claim_instagram_oauth_attempt(v_delete_state);
  v_connection := public.store_instagram_oauth_connection(
    v_delete_state, '17900000000000002', '17841400000000002',
    'delete_test_creator', pg_catalog.repeat('D', 48), 'ponmlkjihgfedcba',
    now() + interval '60 days', array['instagram_business_basic']);
  v_delete_connection_id := (v_connection ->> 'id')::uuid;
  insert into public.creator_featured_social_accounts (creator_user_id, connection_id)
  values ('61000000-0000-4000-8000-000000000001', v_delete_connection_id);

  v_deletion := public.complete_instagram_data_deletion(
    v_callback_hash, v_confirmation_code_hash, '17841400000000002');
  if v_deletion ->> 'status' <> 'completed' then
    raise exception 'Meta Instagram data deletion did not complete';
  end if;
  select count(*) into v_audit_count from public.audit_events
    where action = 'instagram_provider_data_deleted'
      and subject_id = v_delete_connection_id;
  if v_audit_count <> 1 then
    raise exception 'Instagram data deletion audit record is missing or duplicated';
  end if;
  if exists (
      select 1 from public.creator_social_connections connection
      where connection.id = v_delete_connection_id
        and (connection.platform <> 'instagram'
          or connection.state <> 'provider_unavailable'
          or connection.provider_account_id is not null
          or connection.display_handle is not null
          or connection.provider_display_name is not null
          or connection.ownership_verified_at is not null
          or connection.last_synced_at is not null
          or connection.disconnected_at is null)
    ) or exists (
      select 1 from cosign_private.instagram_connection_credentials credentials
      where credentials.connection_id = v_delete_connection_id
    ) or exists (
      select 1 from public.creator_featured_social_accounts featured
      where featured.connection_id = v_delete_connection_id
    ) then
    raise exception 'Instagram data deletion retained provider identity, credentials, or featured selection';
  end if;
  if not exists (
      select 1 from public.creator_social_connections connection
      where connection.id = v_delete_connection_id
        and connection.creator_user_id = '61000000-0000-4000-8000-000000000001'
    ) or not exists (
      select 1 from auth.users where id = '61000000-0000-4000-8000-000000000001'
    ) then
    raise exception 'Instagram data deletion removed Cosign account/history rows';
  end if;
  if exists (
      select 1 from public.audit_events event
      where event.action = 'instagram_provider_data_deleted'
        and event.subject_id = v_delete_connection_id
        and (event.actor_user_id is not null
          or event.details::text like '%17841400000000002%'
          or event.details::text like '%delete_test_creator%')
    ) then
    raise exception 'Instagram deletion audit retained provider identity or user identity';
  end if;
  if public.complete_instagram_data_deletion(
      v_callback_hash, v_confirmation_code_hash, '17841400000000002')
      ->> 'status' <> 'completed'
      or (select count(*) from public.audit_events event
        where event.action = 'instagram_provider_data_deleted'
          and event.subject_id = v_delete_connection_id) <> 1 then
    raise exception 'Meta data deletion retry was not idempotent';
  end if;
  if public.get_instagram_data_deletion_status(v_confirmation_code_hash)
      <> 'completed' then
    raise exception 'Meta data deletion status did not return completed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '61000000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare
  v_snapshot jsonb;
begin
  v_snapshot := public.get_my_creator_account_settings(
    '62000000-0000-4000-8000-000000000001');
  if not exists (
      select 1 from jsonb_array_elements(v_snapshot -> 'connections') as item(value)
      where item.value ->> 'platform' = 'instagram'
        and item.value ->> 'display_handle' = 'cosign_qa_creator'
        and item.value ->> 'state' = 'revoked'
        and item.value ->> 'ownership_verified_at' is not null
    ) then
    raise exception 'Creator settings did not expose safe Instagram connection status';
  end if;
  if pg_catalog.strpos(v_snapshot::text, '17841400000000000') > 0
      or pg_catalog.strpos(v_snapshot::text, '17900000000000000') > 0
      or v_snapshot::text like '%encrypted_tokens%'
      or v_snapshot::text like '%access_token%' then
    raise exception 'Creator settings leaked Instagram provider identifiers or credentials';
  end if;
end;
$$;
reset role;

rollback;
select 'instagram_business_login PASS' as result;


-- Disposable-only regression. No provider calls, real credentials, or hosted
-- database writes are performed by this file.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.tiktok_oauth_attempts'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.tiktok_connection_credentials'::regclass)
      or has_table_privilege('anon', 'cosign_private.tiktok_oauth_attempts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.tiktok_connection_credentials', 'select')
      or has_table_privilege('service_role', 'cosign_private.tiktok_connection_credentials', 'select')
      or has_column_privilege('authenticated', 'public.creator_social_connections',
        'provider_account_id', 'select')
      or not has_column_privilege('authenticated', 'public.creator_social_connections',
        'provider_display_name', 'select') then
    raise exception 'TikTok private token access or safe column grants are wrong';
  end if;
  if has_function_privilege('anon', 'public.create_tiktok_oauth_attempt(text,uuid,text)', 'execute')
      or has_function_privilege('authenticated', 'public.claim_tiktok_oauth_attempt(text,text,uuid)', 'execute')
      or has_function_privilege('anon', 'public.store_tiktok_oauth_connection(text,text,text,text,text,timestamptz,timestamptz,text[])', 'execute')
      or not has_function_privilege('service_role', 'public.create_tiktok_oauth_attempt(text,uuid,text)', 'execute')
      or not has_function_privilege('service_role', 'public.claim_tiktok_oauth_attempt(text,text,uuid)', 'execute') then
    raise exception 'TikTok security-definer RPC grants are not service-only';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('61000000-0000-4000-8000-000000000001', 'tiktok-owner@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('62000000-0000-4000-8000-000000000001', 'creator', 'tiktok-export-owner',
  'TikTok Export Owner', '61000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('61000000-0000-4000-8000-000000000001',
  '62000000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_state_ios constant text := pg_catalog.repeat('a', 64);
  v_state_web constant text := pg_catalog.repeat('b', 64);
  v_connection jsonb;
  v_reconnected jsonb;
  v_connection_id uuid;
  v_claim_count integer;
begin
  perform public.create_tiktok_oauth_attempt(
    v_state_ios, '61000000-0000-4000-8000-000000000001', 'ios');
  if exists (
      select 1 from public.claim_tiktok_oauth_attempt(
        v_state_ios, 'ios', '61000000-0000-4000-8000-000000000002')
    ) then
    raise exception 'native callback claimed another Creator’s state';
  end if;
  select count(*) into v_claim_count from public.claim_tiktok_oauth_attempt(
    v_state_ios, 'ios', '61000000-0000-4000-8000-000000000001');
  if v_claim_count <> 1 then
    raise exception 'owner could not consume its own native OAuth state';
  end if;
  if exists (
      select 1 from public.claim_tiktok_oauth_attempt(
        v_state_ios, 'ios', '61000000-0000-4000-8000-000000000001')
    ) then
    raise exception 'native OAuth state was consumed more than once';
  end if;

  perform public.create_tiktok_oauth_attempt(
    v_state_web, '61000000-0000-4000-8000-000000000001', 'web');
  select count(*) into v_claim_count from public.claim_tiktok_oauth_attempt(
    v_state_web, 'web', null);
  if v_claim_count <> 1 then
    raise exception 'web callback could not claim its own one-time state';
  end if;

  perform public.create_tiktok_oauth_attempt(
    pg_catalog.repeat('c', 64), '61000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    pg_catalog.repeat('c', 64), 'ios', '61000000-0000-4000-8000-000000000001');
  begin
    perform public.store_tiktok_oauth_connection(
      pg_catalog.repeat('c', 64), 'unexpected-performance-open-id', 'Unrequested Video Scope',
      pg_catalog.repeat('V', 48), 'abcdefghijklmnop', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'identity-only TikTok attempt accepted an unrequested video.list grant';
  exception when sqlstate '22023' then
    null;
  end;
  begin
    perform public.store_tiktok_oauth_connection(
      pg_catalog.repeat('c', 64), 'unexpected-scope-open-id', 'Unapproved Scope',
      pg_catalog.repeat('X', 48), 'abcdefghijklmnop', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'user.info.profile']);
    raise exception 'TikTok credential store accepted an unapproved scope';
  exception when sqlstate '22023' then
    null;
  end;
  v_connection := public.store_tiktok_oauth_connection(
    pg_catalog.repeat('c', 64), 'verified-open-id-test-only', 'Verified Display Name',
    pg_catalog.repeat('A', 48), 'abcdefghijklmnop', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  if v_connection ->> 'state' <> 'connected'
      or v_connection ->> 'provider_display_name' <> 'Verified Display Name'
      or v_connection -> 'display_handle' <> 'null'::jsonb
      or v_connection ? 'provider_account_id' then
    raise exception 'server verified connection returned an unsafe or incomplete record';
  end if;
  v_connection_id := (v_connection ->> 'id')::uuid;
  perform public.get_tiktok_disconnect_material(
    '61000000-0000-4000-8000-000000000001', v_connection_id);
  begin
    perform public.replace_tiktok_disconnect_credentials(
      '61000000-0000-4000-8000-000000000001', v_connection_id,
      pg_catalog.repeat('R', 48), 'ponmlkjihgfedcba', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'TikTok refresh granted video.list to an identity-only connection';
  exception when sqlstate '22023' then
    null;
  end;
  perform public.finish_tiktok_disconnect(
    '61000000-0000-4000-8000-000000000001', v_connection_id, true
  );
  perform public.create_tiktok_oauth_attempt(
    pg_catalog.repeat('d', 64), '61000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    pg_catalog.repeat('d', 64), 'ios', '61000000-0000-4000-8000-000000000001');
  v_reconnected := public.store_tiktok_oauth_connection(
    pg_catalog.repeat('d', 64), 'verified-open-id-test-only', 'Reconnected Display Name',
    pg_catalog.repeat('B', 48), 'ponmlkjihgfedcba', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  if (v_reconnected ->> 'id')::uuid <> v_connection_id
      or v_reconnected ->> 'provider_display_name' <> 'Reconnected Display Name' then
    raise exception 'same-owner TikTok reconnect duplicated the connection record';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (
      select 1
      from cosign_private.tiktok_connection_credentials credentials
      join public.creator_social_connections connection
        on connection.id = credentials.connection_id
      where connection.provider_account_id = 'verified-open-id-test-only'
        and credentials.creator_user_id = '61000000-0000-4000-8000-000000000001'
        and credentials.encrypted_tokens = pg_catalog.repeat('B', 48)
    ) then
    raise exception 'server-side encrypted provider credential record was not stored';
  end if;
  if (select count(*) from public.creator_social_connections connection
      where connection.creator_user_id = '61000000-0000-4000-8000-000000000001'
        and connection.platform = 'tiktok'
        and connection.provider_account_id = 'verified-open-id-test-only') <> 1 then
    raise exception 'same-owner TikTok reconnect duplicated the connection record';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '61000000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare
  v_snapshot jsonb;
  v_connection uuid;
  v_revision bigint;
begin
  v_snapshot := public.get_my_creator_account_settings(
    '62000000-0000-4000-8000-000000000001');
  if not exists (
      select 1 from jsonb_array_elements(v_snapshot -> 'connections') as item(value)
      where item.value ->> 'provider_display_name' = 'Reconnected Display Name'
        and item.value -> 'display_handle' = 'null'::jsonb
    ) then
    raise exception 'owner account settings omitted provider display name or invented a handle';
  end if;
  select (item.value ->> 'connection_id')::uuid into v_connection
    from jsonb_array_elements(v_snapshot -> 'connections') as item(value)
    where item.value ->> 'provider_display_name' = 'Reconnected Display Name';
  v_revision := (v_snapshot ->> 'profile_revision')::bigint;
  perform public.set_my_creator_featured_accounts(
    '62000000-0000-4000-8000-000000000001', v_revision,
    '64000000-0000-4000-8000-000000000001', array[v_connection]);
end;
$$;
reset role;

set role anon;
do $$
begin
  if not exists (
      select 1 from public.list_public_creator_featured_accounts('tiktok-export-owner') account
      where account.platform = 'tiktok'
        and account.provider_display_name = 'Reconnected Display Name'
        and account.display_handle is null
    ) then
    raise exception 'public featured account list omitted its safe display name';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '61000000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare
  v_export jsonb;
begin
  v_export := public.export_my_account_data('65000000-0000-4000-8000-000000000001');
  if v_export ->> 'export_version' <> '2026-10-23.v1'
      or not exists (
        select 1 from jsonb_array_elements(v_export #> '{data,creator_social_accounts}') as item(value)
        where item.value ->> 'platform' = 'tiktok'
          and item.value ->> 'provider_display_name' = 'Reconnected Display Name'
          and item.value ->> 'state' = 'connected'
          and item.value ? 'ownership_verified_at'
          and item.value ? 'last_synced_at'
          and item.value ? 'disconnected_at'
      ) then
    raise exception 'account export omitted its safe TikTok connection fields';
  end if;
  if pg_catalog.strpos(v_export::text, 'provider_account_id') > 0
      or v_export::text like '%verified-open-id-test-only%'
      or v_export::text like '%tiktok-oauth-secret-test-only%'
      or exists (
        select 1 from jsonb_array_elements(v_export #> '{data,creator_social_accounts}') as item(value)
        where item.value ? 'encrypted_tokens' or item.value ? 'access_token'
          or item.value ? 'refresh_token' or item.value ? 'nonce'
      ) then
    raise exception 'account export leaked provider identifiers or credentials';
  end if;
end;
$$;
reset role;

rollback;
select 'tiktok_connection_oauth PASS' as result;

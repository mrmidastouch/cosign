-- Disposable-only regression for Unified Login tokens and selected assets.
begin;

do $$
begin
  if not has_function_privilege(
      'service_role',
      'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])',
      'execute')
      or has_function_privilege(
        'authenticated',
        'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])',
        'execute')
      or exists (
        select 1 from pg_catalog.pg_indexes
        where schemaname = 'cosign_private'
          and indexname = 'instagram_credentials_app_scoped_user_idx'
      ) then
    raise exception 'Unified Login store grants or multi-asset identity index are incorrect';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('61000000-0000-4000-8000-000000000001', 'instagram-unified@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('62000000-0000-4000-8000-000000000001', 'creator', 'instagram-unified-test',
  'Instagram Unified Test', '61000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('61000000-0000-4000-8000-000000000001',
  '62000000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
do $$
declare
  v_state constant text := pg_catalog.repeat('d', 64);
  v_rows jsonb;
  v_revoked integer;
begin
  perform public.create_instagram_oauth_attempt(
    v_state, '61000000-0000-4000-8000-000000000001');
  perform public.claim_instagram_oauth_attempt(v_state);

  v_rows := public.store_instagram_unified_oauth_connections(
    v_state,
    '17700000000000000',
    '17841400000000000',
    '123456789012345',
    '[
      {"provider_account_id":"17900000000000000","display_handle":"unified_one","encrypted_tokens":"BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB","nonce":"abcdefghijklmnop"},
      {"provider_account_id":"17900000000000001","display_handle":"unified_two","encrypted_tokens":"CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC","nonce":"bcdefghijklmnopq"}
    ]'::jsonb,
    now() + interval '60 days',
    array['instagram_basic']
  );
  if pg_catalog.jsonb_array_length(v_rows) <> 2
      or exists (
        select 1 from pg_catalog.jsonb_array_elements(v_rows) as row_value(value)
        where row_value.value ->> 'platform' <> 'instagram'
          or row_value.value ->> 'state' <> 'connected'
          or row_value.value ? 'access_token'
          or row_value.value ? 'provider_account_id'
      ) then
    raise exception 'Unified Login did not return safe metadata for each selected account';
  end if;
  if (select pg_catalog.count(*) from cosign_private.instagram_connection_credentials)
      <> 2
      or exists (
        select 1 from cosign_private.instagram_connection_credentials credentials
        where credentials.granted_scopes <> array['instagram_basic']::text[]
          or credentials.client_business_id <> '17700000000000000'
          or credentials.config_id <> '123456789012345'
          or credentials.app_scoped_user_id <> '17841400000000000'
      ) then
    raise exception 'Unified Login credential binding or exact scope check failed';
  end if;
  begin
    perform public.store_instagram_unified_oauth_connections(
      v_state,
      '17700000000000000',
      '17841400000000000',
      '123456789012345',
      '[]'::jsonb,
      now() + interval '60 days',
      array['instagram_basic', 'instagram_manage_messages']
    );
    raise exception 'Unified Login accepted a non-read scope';
  exception when sqlstate '22023' then
    null;
  end;
  v_revoked := public.revoke_instagram_oauth_connections(
    pg_catalog.repeat('e', 64), '17841400000000000');
  if v_revoked <> 2
      or exists (
        select 1 from public.creator_social_connections connection
        where connection.platform = 'instagram'
          and connection.creator_user_id = '61000000-0000-4000-8000-000000000001'
          and connection.state <> 'revoked'
      )
      or exists (select 1 from cosign_private.instagram_connection_credentials) then
    raise exception 'Unified Login deauthorization did not revoke every selected account';
  end if;
end;
$$;
reset role;
rollback;
select 'instagram_unified_login PASS' as result;

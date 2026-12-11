begin;

insert into auth.users (id) values
  ('a1000000-0000-0000-0000-000000000001'),
  ('a1000000-0000-0000-0000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('a2000000-0000-0000-0000-000000000001', 'creator', 'apns_creator',
    'APNs Creator', 'a1000000-0000-0000-0000-000000000001', now()),
  ('a2000000-0000-0000-0000-000000000002', 'brand', 'apns_brand_one',
    'APNs Brand One', 'a1000000-0000-0000-0000-000000000001', now()),
  ('a2000000-0000-0000-0000-000000000003', 'brand', 'apns_brand_two',
    'APNs Brand Two', 'a1000000-0000-0000-0000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('a1000000-0000-0000-0000-000000000001',
  'a2000000-0000-0000-0000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id) values
  ('a3000000-0000-0000-0000-000000000001',
    'a2000000-0000-0000-0000-000000000002',
    'a1000000-0000-0000-0000-000000000001'),
  ('a3000000-0000-0000-0000-000000000002',
    'a2000000-0000-0000-0000-000000000003',
    'a1000000-0000-0000-0000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role) values
  ('a3000000-0000-0000-0000-000000000001',
    'a1000000-0000-0000-0000-000000000001', 'owner'),
  ('a3000000-0000-0000-0000-000000000002',
    'a1000000-0000-0000-0000-000000000002', 'owner');

do $$
begin
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'apns_device_registrations'
        and rowsecurity) <> 1
      or has_table_privilege('authenticated',
        'cosign_private.apns_device_registrations', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.apns_device_registrations', 'insert')
      or has_function_privilege('anon', 'public.has_my_push_notification_consent()', 'execute')
      or has_function_privilege('anon',
        'public.register_my_apns_device(uuid,text,text,text)', 'execute')
      or has_function_privilege('anon', 'public.revoke_my_apns_device(uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.claim_notification_push_jobs(integer,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.claim_notification_push_jobs(integer,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.finish_notification_push_job(uuid,uuid,text,text)', 'execute')
      or not has_function_privilege('service_role',
        'public.claim_notification_push_jobs(integer,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.finish_notification_push_job(uuid,uuid,text,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.has_my_push_notification_consent()', 'execute')
      or not has_function_privilege('authenticated',
        'public.register_my_apns_device(uuid,text,text,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.revoke_my_apns_device(uuid)', 'execute') then
    raise exception 'APNs registry grants or RLS are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'a1000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_categories jsonb := '{
    "campaigns": true, "deals": false, "payments": false,
    "community": false, "progression": false, "support": false
  }'::jsonb;
  v_device uuid := 'a4000000-0000-0000-0000-000000000001';
  v_token text := pg_catalog.repeat('a', 64);
  v_rotated_token text := pg_catalog.repeat('b', 64);
begin
  if public.has_my_push_notification_consent() is not false then
    raise exception 'push consent did not default off';
  end if;
  begin
    perform public.register_my_apns_device(
      v_device, v_token, 'development', 'com.join-cosign.ios'
    );
    raise exception 'registration without explicit consent was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'push_consent_required' then raise; end if;
  end;

  perform * from public.save_my_notification_preferences(
    'creator', true, v_categories, 0,
    'a5000000-0000-0000-0000-000000000001'
  );
  if public.has_my_push_notification_consent() is not true then
    raise exception 'push opt-in with one enabled category was not recognized';
  end if;

  if public.register_my_apns_device(
      v_device, pg_catalog.upper(v_token), 'development', 'com.join-cosign.ios'
    ) is not true then
    raise exception 'owner-scoped APNs token registration failed';
  end if;

  -- Same installation ID with a rotated token replaces its previous token.
  perform public.register_my_apns_device(
    v_device, v_rotated_token, 'development', 'com.join-cosign.ios'
  );
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.apns_device_registrations
      where user_id = 'a1000000-0000-0000-0000-000000000001') <> 1
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = 'a1000000-0000-0000-0000-000000000001'
          and device_id = 'a4000000-0000-0000-0000-000000000001'
          and device_token = pg_catalog.repeat('b', 64)) then
    raise exception 'APNs token registration or rotation left stale rows';
  end if;
end;
$$;

-- A second authorized account on the same physical installation takes over its
-- token so a previous account can no longer receive device pushes after switch.
select set_config('request.jwt.claim.sub',
  'a1000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare
  v_categories jsonb := '{
    "campaigns": true, "deals": true, "payments": true, "support": true
  }'::jsonb;
  v_device uuid := 'a4000000-0000-0000-0000-000000000001';
  v_token text := pg_catalog.repeat('c', 64);
begin
  perform * from public.save_my_notification_preferences(
    'brand', true, v_categories, 0,
    'a5000000-0000-0000-0000-000000000002'
  );
  perform public.register_my_apns_device(
    v_device, v_token, 'development', 'com.join-cosign.ios'
  );
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.apns_device_registrations
      where device_id = 'a4000000-0000-0000-0000-000000000001') <> 1
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = 'a1000000-0000-0000-0000-000000000002'
          and device_id = 'a4000000-0000-0000-0000-000000000001'
          and device_token = pg_catalog.repeat('c', 64)) then
    raise exception 'account switch with a rotated token did not transfer the installation';
  end if;
end;
$$;
set role authenticated;
do $$
begin
  perform * from public.save_my_notification_preferences(
    'brand', true,
    '{"campaigns":false,"deals":false,"payments":false,"support":false}'::jsonb,
    1, 'a5000000-0000-0000-0000-000000000003'
  );
end;
$$;
reset role;
do $$
begin
  if exists (select 1 from cosign_private.apns_device_registrations
      where user_id = 'a1000000-0000-0000-0000-000000000002') then
    raise exception 'all categories disabled but APNs registration remained';
  end if;
end;
$$;
set role authenticated;
do $$
declare
  v_categories jsonb := '{
    "campaigns": true, "deals": true, "payments": true, "support": true
  }'::jsonb;
  v_device uuid := 'a4000000-0000-0000-0000-000000000001';
  v_token text := pg_catalog.repeat('c', 64);
begin

  perform * from public.save_my_notification_preferences(
    'brand', true, v_categories, 2,
    'a5000000-0000-0000-0000-000000000004'
  );
  perform public.register_my_apns_device(
    v_device, v_token, 'development', 'com.join-cosign.ios'
  );
  if public.revoke_my_apns_device(v_device) is not true
      or public.revoke_my_apns_device(v_device) is not false then
    raise exception 'owner-scoped APNs revocation was not idempotent';
  end if;
end;
$$;
reset role;

-- The original account cannot revoke a registration owned by the new account.
select set_config('request.jwt.claim.sub',
  'a1000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if public.revoke_my_apns_device('a4000000-0000-0000-0000-000000000001') is not false then
    raise exception 'one owner revoked another account device';
  end if;
  begin
    perform public.register_my_apns_device(
      'a4000000-0000-0000-0000-000000000002', 'not-a-token',
      'development', 'com.join-cosign.ios'
    );
    raise exception 'invalid APNs token accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_apns_device_registration' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'apns_device_registration PASS' as result;

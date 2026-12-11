-- The signed-in account may clear only another owner's registration for this
-- exact app installation and production bundle. It never registers a token or
-- changes push consent. This test uses synthetic rows and rolls back entirely.

begin;

insert into auth.users (id) values
  ('b1000000-0000-0000-0000-000000000001'),
  ('b1000000-0000-0000-0000-000000000002'),
  ('b1000000-0000-0000-0000-000000000003');

insert into cosign_private.apns_device_registrations (
  user_id, device_id, environment, bundle_id, device_token
) values
  ('b1000000-0000-0000-0000-000000000001',
   'b2000000-0000-0000-0000-000000000001', 'development',
   'com.join-cosign.ios', pg_catalog.repeat('a', 64)),
  ('b1000000-0000-0000-0000-000000000001',
   'b2000000-0000-0000-0000-000000000002', 'development',
   'com.join-cosign.ios', pg_catalog.repeat('b', 64)),
  ('b1000000-0000-0000-0000-000000000002',
   'b2000000-0000-0000-0000-000000000001', 'development',
   'com.join-cosign.ios', pg_catalog.repeat('c', 64)),
  ('b1000000-0000-0000-0000-000000000003',
   'b2000000-0000-0000-0000-000000000001', 'development',
   'com.join-cosign.ios.widget', pg_catalog.repeat('d', 64));

do $$
begin
  if has_function_privilege(
       'anon', 'public.clear_previous_owner_apns_installation(uuid,text)', 'execute'
     )
     or has_function_privilege(
       'service_role', 'public.clear_previous_owner_apns_installation(uuid,text)', 'execute'
     )
     or not has_function_privilege(
       'authenticated', 'public.clear_previous_owner_apns_installation(uuid,text)', 'execute'
     ) then
    raise exception 'APNs installation cleanup grants are incorrect';
  end if;
  if (select prosecdef from pg_catalog.pg_proc
      where oid = 'public.clear_previous_owner_apns_installation(uuid,text)'::regprocedure) is not true then
    raise exception 'APNs installation cleanup must remain SECURITY DEFINER';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub', '', true);
set local role authenticated;
do $$
begin
  begin
    perform public.clear_previous_owner_apns_installation(
      'b2000000-0000-0000-0000-000000000001', 'com.join-cosign.ios'
    );
    raise exception 'unauthenticated APNs cleanup was accepted';
  exception when sqlstate '28000' then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config(
  'request.jwt.claim.sub', 'b1000000-0000-0000-0000-000000000002', true
);
set local role authenticated;
do $$
begin
  if public.clear_previous_owner_apns_installation(
       'b2000000-0000-0000-0000-000000000001', 'com.join-cosign.ios'
     ) is not true then
    raise exception 'stale owner registration was not cleared';
  end if;
  if public.clear_previous_owner_apns_installation(
       'b2000000-0000-0000-0000-000000000001', 'com.join-cosign.ios'
     ) is not false then
    raise exception 'idempotent APNs cleanup reported a deletion twice';
  end if;
  begin
    perform public.clear_previous_owner_apns_installation(
      'b2000000-0000-0000-0000-000000000001', 'com.join-cosign.ios.widget'
    );
    raise exception 'cleanup accepted a different app bundle';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_apns_device_registration' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if exists (
       select 1 from cosign_private.apns_device_registrations
       where user_id = 'b1000000-0000-0000-0000-000000000001'
         and device_id = 'b2000000-0000-0000-0000-000000000001'
         and bundle_id = 'com.join-cosign.ios'
     )
     or not exists (
       select 1 from cosign_private.apns_device_registrations
       where user_id = 'b1000000-0000-0000-0000-000000000002'
         and device_id = 'b2000000-0000-0000-0000-000000000001'
         and bundle_id = 'com.join-cosign.ios'
     )
     or not exists (
       select 1 from cosign_private.apns_device_registrations
       where user_id = 'b1000000-0000-0000-0000-000000000001'
         and device_id = 'b2000000-0000-0000-0000-000000000002'
     )
     or not exists (
       select 1 from cosign_private.apns_device_registrations
       where user_id = 'b1000000-0000-0000-0000-000000000003'
         and device_id = 'b2000000-0000-0000-0000-000000000001'
         and bundle_id = 'com.join-cosign.ios.widget'
     ) then
    raise exception 'APNs cleanup changed an unrelated installation or bundle';
  end if;
end;
$$;

rollback;
select 'apns_foreign_installation_cleanup PASS' as result;

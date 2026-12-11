-- Run after 20261105000200_staff_account_lookup.sql in the disposable
-- migration chain. Search terms and profile fixtures are synthetic.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8f700000-0000-0000-0000-000000000001', 'lookup-owner-a@example.test', now()),
  ('8f700000-0000-0000-0000-000000000002', 'lookup-owner-b@example.test', now());
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('8f700000-0000-0000-0000-000000000101', 'brand', 'stafflookup_brand', 'StaffLookup Brand',
   '8f700000-0000-0000-0000-000000000001', now()),
  ('8f700000-0000-0000-0000-000000000102', 'creator', 'stafflookup_creator', 'StaffLookup Creator',
   '8f700000-0000-0000-0000-000000000002', null);

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  perform * from public.set_cosign_staff_access(
    '8f000000-0000-0000-0000-000000000002', true,
    array[
      'creator_safety_reports:review', 'support_tickets:review',
      'product_analytics:read', 'account_deletion:review',
      'referral_program:review', 'staff_access:manage',
      'audit_trail:read', 'account_lookup:read'
    ],
    '8f700000-0000-0000-0000-000000000201'
  );
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_name text;
  v_id uuid;
  v_failed boolean := false;
begin
  select count(*) into v_count
  from public.search_staff_account_profiles(' StaffLookup ', null, null, null, 21);
  if v_count <> 2 then raise exception 'Profile search expected 2 fixture roles, found %', v_count; end if;

  select count(*) into v_count
  from public.search_staff_account_profiles('stafflookup', 'brand', null, null, 21);
  if v_count <> 1 then raise exception 'Kind filter did not restrict profile search'; end if;

  select display_name, profile_id into v_name, v_id
  from public.search_staff_account_profiles('stafflookup', null, null, null, 21)
  limit 1;
  select count(*) into v_count
  from public.search_staff_account_profiles('stafflookup', null, v_name, v_id, 21);
  if v_count <> 1 then raise exception 'Profile cursor did not advance exactly once'; end if;

  select count(*) into v_count
  from public.search_staff_account_profiles('%%%', null, null, null, 21);
  if v_count <> 0 then raise exception 'Search wildcards were interpreted as patterns'; end if;

  begin
    perform * from public.search_staff_account_profiles('Fi', null, null, null, 21);
  exception when invalid_parameter_value then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Two-character search was accepted'; end if;

  select count(*) into v_count
  from public.search_staff_account_profiles('stafflookup', null, null, null, 21)
  where profile_id is not null;
  if v_count <> 2 then raise exception 'Bounded search omitted valid profile rows'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform * from public.search_staff_account_profiles('stafflookup', null, null, null, 21);
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'Staff without account-lookup capability searched profiles'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f000000-0000-0000-0000-000000000002', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform * from public.search_staff_account_profiles('stafflookup', null, null, null, 21);
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 staff searched profiles'; end if;
end;
$$;
reset role;

do $$
begin
  if has_function_privilege('anon',
      'public.search_staff_account_profiles(text,text,text,uuid,integer)', 'execute') then
    raise exception 'Anonymous users can search staff account profiles';
  end if;
  if not exists (
    select 1 from public.audit_events
    where action = 'staff_account_lookup'
      and subject_type = 'staff_account_lookup'
      and actor_user_id = '8f000000-0000-0000-0000-000000000002'
      and details ->> 'result_count' = '2'
      and details ->> 'query_length' = '11'
      and details::text not ilike '%stafflookup%'
  ) then
    raise exception 'Lookup audit event is missing or stores the search term';
  end if;
  if exists (
    select 1
    from pg_catalog.pg_proc procedure
    join pg_catalog.pg_namespace namespace on namespace.oid = procedure.pronamespace
    cross join lateral pg_catalog.unnest(procedure.proargnames) as argument_name(name)
    where namespace.nspname = 'public'
      and procedure.proname = 'search_staff_account_profiles'
      and argument_name.name = 'owner_user_id'
  ) then
    raise exception 'Private account owner data appears in the search output signature';
  end if;
end;
$$;
rollback;

-- Disposable PostgreSQL contract for owner-selected public Creator accounts.
do $$
begin
  if has_function_privilege('anon',
      'public.get_my_creator_account_settings(uuid)', 'execute')
      or has_function_privilege('anon',
        'public.set_my_creator_featured_accounts(uuid,bigint,uuid,uuid[])', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_creator_account_settings(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.set_my_creator_featured_accounts(uuid,bigint,uuid,uuid[])', 'execute')
      or not has_function_privilege('anon',
        'public.list_public_creator_featured_accounts(text)', 'execute')
      or has_table_privilege('authenticated',
        'public.creator_featured_social_accounts', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.creator_featured_account_requests', 'select')
      or has_column_privilege('authenticated', 'public.profiles',
        'profile_revision', 'select') then
    raise exception 'featured account grants expose private rows or revisions';
  end if;
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'public.creator_featured_social_accounts'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.creator_featured_account_requests'::regclass) then
    raise exception 'featured account RLS is not enabled';
  end if;
end;
$$;

insert into auth.users (id) values
  ('51000000-0000-0000-0000-000000000001'),
  ('51000000-0000-0000-0000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('52000000-0000-0000-0000-000000000001', 'creator', 'featured_creator',
   'Featured Creator', '51000000-0000-0000-0000-000000000001', now()),
  ('52000000-0000-0000-0000-000000000002', 'creator', 'other_creator',
   'Other Creator', '51000000-0000-0000-0000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('51000000-0000-0000-0000-000000000001',
   '52000000-0000-0000-0000-000000000001', 'complete'),
  ('51000000-0000-0000-0000-000000000002',
   '52000000-0000-0000-0000-000000000002', 'complete');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('53000000-0000-0000-0000-000000000001',
   '51000000-0000-0000-0000-000000000001', 'instagram', 'secret-provider-a',
   '@featured_a', 'healthy', now()),
  ('53000000-0000-0000-0000-000000000002',
   '51000000-0000-0000-0000-000000000001', 'tiktok', 'secret-provider-b',
   '@featured_b', 'connected', now()),
  ('53000000-0000-0000-0000-000000000003',
   '51000000-0000-0000-0000-000000000001', 'youtube', 'secret-provider-c',
   '@disconnected', 'disconnected', now()),
  ('53000000-0000-0000-0000-000000000004',
   '51000000-0000-0000-0000-000000000002', 'instagram', 'secret-provider-d',
   '@other_creator', 'healthy', now());

select set_config('request.jwt.claim.sub',
  '51000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_profile uuid := '52000000-0000-0000-0000-000000000001';
  v_one uuid := '53000000-0000-0000-0000-000000000001';
  v_two uuid := '53000000-0000-0000-0000-000000000002';
  v_other uuid := '53000000-0000-0000-0000-000000000004';
  v_disconnected uuid := '53000000-0000-0000-0000-000000000003';
  v_revision bigint;
  v_snapshot jsonb;
begin
  v_snapshot := public.get_my_creator_account_settings(v_profile);
  if (v_snapshot ->> 'profile_revision')::bigint <> 1
      or jsonb_array_length(v_snapshot -> 'connections') <> 3
      or exists (select 1 from jsonb_array_elements(v_snapshot -> 'connections') as items(item)
        where (item ->> 'is_featured')::boolean) then
    raise exception 'owner account settings omitted or leaked connection rows';
  end if;
  begin
    perform public.get_my_creator_account_settings(
      '52000000-0000-0000-0000-000000000002');
    raise exception 'creator loaded another owner account settings';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_profile_unavailable' then raise; end if;
  end;

  v_revision := public.set_my_creator_featured_accounts(
    v_profile, 1, '54000000-0000-0000-0000-000000000001', array[v_one]);
  if v_revision <> 2 then raise exception 'featured edit did not advance revision'; end if;
  if public.set_my_creator_featured_accounts(
      v_profile, 1, '54000000-0000-0000-0000-000000000001', array[v_one]) <> 2 then
    raise exception 'exact featured edit retry did not return its original revision';
  end if;
  begin
    perform public.set_my_creator_featured_accounts(
      v_profile, 2, '54000000-0000-0000-0000-000000000001', array[v_two]);
    raise exception 'featured request key accepted a different payload';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.set_my_creator_featured_accounts(
      v_profile, 1, '54000000-0000-0000-0000-000000000002', array[v_two]);
    raise exception 'stale featured edit was accepted';
  exception when sqlstate '40001' then null;
  end;
  begin
    perform public.set_my_creator_featured_accounts(
      v_profile, 2, '54000000-0000-0000-0000-000000000003', array[v_disconnected]);
    raise exception 'disconnected account was featured';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.set_my_creator_featured_accounts(
      v_profile, 2, '54000000-0000-0000-0000-000000000004', array[v_other]);
    raise exception 'another Creator account was featured';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.set_my_creator_featured_accounts(
      v_profile, 2, '54000000-0000-0000-0000-000000000005', array[v_one, v_one]);
    raise exception 'duplicate account selection was accepted';
  exception when sqlstate '22023' then null;
  end;

  v_snapshot := public.get_my_creator_account_settings(v_profile);
  if not exists (select 1 from jsonb_array_elements(v_snapshot -> 'connections') as items(item)
      where item ->> 'connection_id' = v_one::text
        and (item ->> 'is_featured')::boolean
        and item ->> 'state' = 'healthy'
        and item ->> 'display_handle' = '@featured_a') then
    raise exception 'owner read did not confirm featured account state';
  end if;
  v_revision := public.set_my_creator_featured_accounts(
    v_profile, 2, '54000000-0000-0000-0000-000000000006', array[v_two, v_one]);
  v_snapshot := public.get_my_creator_account_settings(v_profile);
  if v_revision <> 3 or (select count(*) from jsonb_array_elements(
      v_snapshot -> 'connections') as items(item) where (item ->> 'is_featured')::boolean) <> 2 then
    raise exception 'selection update failed or used a duplicate record';
  end if;
  if public.set_my_creator_featured_accounts(
      v_profile, 3, '54000000-0000-0000-0000-000000000006', array[v_one, v_two]) <> 3 then
    raise exception 'order-only retry changed the selected set';
  end if;
end;
$$;
reset role;

set role anon;
do $$
declare
  v_row record;
begin
  if (select count(*) from public.list_public_creator_featured_accounts('featured_creator')) <> 2
      or (select count(*) from public.list_public_creator_featured_accounts('other_creator')) <> 0
      or (select count(*) from public.list_public_creator_featured_accounts('missing')) <> 0 then
    raise exception 'public account list exposed unselected or unrelated accounts';
  end if;
  select * into v_row from public.list_public_creator_featured_accounts('featured_creator')
    where platform = 'instagram';
  if v_row.display_handle <> '@featured_a'
      or (pg_catalog.to_jsonb(v_row) ? 'provider_account_id') then
    raise exception 'public featured result omitted its handle or leaked provider identity';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '51000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_snapshot jsonb;
begin
  if public.set_my_creator_featured_accounts(
      '52000000-0000-0000-0000-000000000001', 3,
      '54000000-0000-0000-0000-000000000007', array[]::uuid[]) <> 4 then
    raise exception 'clearing featured accounts did not advance revision';
  end if;
  v_snapshot := public.get_my_creator_account_settings(
    '52000000-0000-0000-0000-000000000001');
  if exists (select 1 from jsonb_array_elements(v_snapshot -> 'connections') as items(item)
      where (item ->> 'is_featured')::boolean) then
    raise exception 'Creator could not clear featured account selections';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where actor_user_id = '51000000-0000-0000-0000-000000000001'
        and action = 'creator_featured_accounts_updated') <> 3 then
    raise exception 'featured changes were not audited once per state change';
  end if;
end;
$$;
select 'creator_featured_accounts PASS' as result;

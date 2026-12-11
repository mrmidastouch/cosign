-- Run after 20261023000800. Exercise the added route categories using only
-- disposable Creator/Brand records and opt-in test preferences.
begin;
insert into auth.users (id) values
  ('f8000000-0000-4000-8000-000000000001'),
  ('f8000000-0000-4000-8000-000000000002');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('f8100000-0000-4000-8000-000000000001', 'creator', 'analytics_routes_creator',
    'Analytics Routes Creator', 'f8000000-0000-4000-8000-000000000001'),
  ('f8100000-0000-4000-8000-000000000002', 'brand', 'analytics_routes_brand',
    'Analytics Routes Brand', 'f8000000-0000-4000-8000-000000000002');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('f8000000-0000-4000-8000-000000000001', 'f8100000-0000-4000-8000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('f8200000-0000-4000-8000-000000000002', 'f8100000-0000-4000-8000-000000000002',
  'f8000000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('f8200000-0000-4000-8000-000000000002', 'f8000000-0000-4000-8000-000000000002', 'owner');

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(true, 0, 'f8300000-0000-4000-8000-000000000001');
do $$
begin
  if not public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000001', 'f8500000-0000-4000-8000-000000000001',
      'creator', 'workspace_page_viewed', 'creator_profile_settings') then
    raise exception 'Creator profile settings page view was not accepted';
  end if;
  if not public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000002', 'f8500000-0000-4000-8000-000000000001',
      'creator', 'profile_saved', 'creator_profile_settings') then
    raise exception 'Creator profile save event was not accepted on its page';
  end if;
  if not public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000003', 'f8500000-0000-4000-8000-000000000001',
      'creator', 'workspace_page_viewed', 'creator_social_accounts') then
    raise exception 'Creator social accounts page view was not accepted';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(true, 0, 'f8300000-0000-4000-8000-000000000002');
do $$
begin
  if not public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000004', 'f8500000-0000-4000-8000-000000000002',
      'brand', 'workspace_page_viewed', 'brand_billing') then
    raise exception 'Brand billing page view was not accepted';
  end if;
  if not public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000005', 'f8500000-0000-4000-8000-000000000002',
      'brand', 'profile_saved', 'brand_profile_settings') then
    raise exception 'Brand profile save event was not accepted on its page';
  end if;
  begin
    perform public.record_my_product_analytics_event(
      'f8400000-0000-4000-8000-000000000006', 'f8500000-0000-4000-8000-000000000002',
      'brand', 'workspace_page_viewed', 'creator_profile_settings');
    raise exception 'The new route allowlist accepted a cross-role route';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.product_analytics_events) <> 5
      or exists (
        select 1 from public.product_analytics_events
        where route_key not in (
          'creator_profile_settings', 'creator_social_accounts',
          'brand_billing', 'brand_profile_settings'
        )
      ) then
    raise exception 'Account-route analytics events escaped their bounded category contract';
  end if;
end;
$$;
rollback;
select 'product_analytics_account_routes PASS' as result;

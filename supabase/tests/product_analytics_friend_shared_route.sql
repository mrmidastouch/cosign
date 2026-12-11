-- Run after 20261023001100. Exercise the new page-view category with a
-- disposable Creator and verify that duplicate IDs remain idempotent.
begin;
insert into auth.users (id) values
  ('fb000000-0000-4000-8000-000000000001');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('fb100000-0000-4000-8000-000000000001', 'creator',
  'analytics_friend_route_creator', 'Analytics Friend Route Creator',
  'fb000000-0000-4000-8000-000000000001');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('fb000000-0000-4000-8000-000000000001',
  'fb100000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.sub', 'fb000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(
  true, 0, 'fb300000-0000-4000-8000-000000000001');
do $$
begin
  if not public.record_my_product_analytics_event(
      'fb400000-0000-4000-8000-000000000001',
      'fb500000-0000-4000-8000-000000000001',
      'creator', 'workspace_page_viewed', 'creator_friend_shared_analytics') then
    raise exception 'Shared Creator analytics page view was not accepted';
  end if;
  if public.record_my_product_analytics_event(
      'fb400000-0000-4000-8000-000000000001',
      'fb500000-0000-4000-8000-000000000001',
      'creator', 'workspace_page_viewed', 'creator_friend_shared_analytics') then
    raise exception 'Duplicate shared analytics page view was counted twice';
  end if;
  begin
    perform public.record_my_product_analytics_event(
      'fb400000-0000-4000-8000-000000000002',
      'fb500000-0000-4000-8000-000000000001',
      'brand', 'workspace_page_viewed', 'creator_friend_shared_analytics');
    raise exception 'Brand identity accepted the Creator-only shared analytics route';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.product_analytics_events
      where actor_user_id = 'fb000000-0000-4000-8000-000000000001'
        and route_key = 'creator_friend_shared_analytics') <> 1 then
    raise exception 'Shared analytics route event was duplicated or missing';
  end if;
end;
$$;
rollback;
select 'product_analytics_friend_shared_route PASS' as result;

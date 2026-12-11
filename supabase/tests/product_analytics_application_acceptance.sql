-- Run after 20261023001000. Exercise the Brand acceptance event on disposable
-- identities. No application or deal identifiers are supplied to analytics.
begin;
insert into auth.users (id) values
  ('fa000000-0000-4000-8000-000000000001'),
  ('fa000000-0000-4000-8000-000000000002');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('fa100000-0000-4000-8000-000000000001', 'creator', 'analytics_accept_creator',
    'Analytics Acceptance Creator', 'fa000000-0000-4000-8000-000000000001'),
  ('fa100000-0000-4000-8000-000000000002', 'brand', 'analytics_accept_brand',
    'Analytics Acceptance Brand', 'fa000000-0000-4000-8000-000000000002');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('fa000000-0000-4000-8000-000000000001', 'fa100000-0000-4000-8000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('fa200000-0000-4000-8000-000000000002', 'fa100000-0000-4000-8000-000000000002',
  'fa000000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('fa200000-0000-4000-8000-000000000002', 'fa000000-0000-4000-8000-000000000002', 'owner');

select set_config('request.jwt.claim.sub', 'fa000000-0000-4000-8000-000000000002', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(true, 0, 'fa300000-0000-4000-8000-000000000002');
do $$
begin
  if not public.record_my_product_analytics_event(
      'fa400000-0000-4000-8000-000000000001', 'fa500000-0000-4000-8000-000000000002',
      'brand', 'campaign_application_accepted', 'brand_applicants') then
    raise exception 'Confirmed Brand acceptance event was not accepted';
  end if;
  if public.record_my_product_analytics_event(
      'fa400000-0000-4000-8000-000000000001', 'fa500000-0000-4000-8000-000000000002',
      'brand', 'campaign_application_accepted', 'brand_applicants') then
    raise exception 'Duplicate event ID was counted twice';
  end if;
  begin
    perform public.record_my_product_analytics_event(
      'fa400000-0000-4000-8000-000000000002', 'fa500000-0000-4000-8000-000000000002',
      'creator', 'campaign_application_accepted', 'creator_board');
    raise exception 'Creator route accepted a Brand acceptance event';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
  begin
    perform public.record_my_product_analytics_event(
      'fa400000-0000-4000-8000-000000000003', 'fa500000-0000-4000-8000-000000000002',
      'brand', 'campaign_application_accepted', 'brand_campaigns');
    raise exception 'A non-applicant route accepted a Brand acceptance event';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'fa000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(true, 0, 'fa300000-0000-4000-8000-000000000001');
do $$
begin
  begin
    perform public.record_my_product_analytics_event(
      'fa400000-0000-4000-8000-000000000004', 'fa500000-0000-4000-8000-000000000001',
      'creator', 'campaign_application_accepted', 'brand_applicants');
    raise exception 'Creator identity accepted an event for the Brand route';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.product_analytics_events
      where event_name = 'campaign_application_accepted') <> 1 then
    raise exception 'Acceptance analytics included duplicate or invalid events';
  end if;
end;
$$;
rollback;
select 'product_analytics_application_acceptance PASS' as result;

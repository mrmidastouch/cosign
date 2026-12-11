-- Run after 20261023001400 against the disposable migration database.
-- Only aggregate, consented Brand review outcomes are recorded.
begin;
insert into auth.users (id) values
  ('fc000000-0000-4000-8000-000000000001');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('fc100000-0000-4000-8000-000000000001', 'brand',
  'analytics_deliverable_brand', 'Analytics Deliverable Brand',
  'fc000000-0000-4000-8000-000000000001');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('fc200000-0000-4000-8000-000000000001',
  'fc100000-0000-4000-8000-000000000001',
  'fc000000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('fc200000-0000-4000-8000-000000000001',
  'fc000000-0000-4000-8000-000000000001', 'owner');

select set_config('request.jwt.claim.sub', 'fc000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select * from public.save_my_product_analytics_preference(
  true, 0, 'fc300000-0000-4000-8000-000000000001');
do $$
begin
  if not public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000001',
      'fc500000-0000-4000-8000-000000000001',
      'brand', 'deliverable_approved', 'brand_deal_messages') then
    raise exception 'Confirmed approval outcome was not recorded';
  end if;
  if public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000001',
      'fc500000-0000-4000-8000-000000000001',
      'brand', 'deliverable_approved', 'brand_deal_messages') then
    raise exception 'A retry counted the confirmed approval twice';
  end if;
  if not public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000002',
      'fc500000-0000-4000-8000-000000000001',
      'brand', 'deliverable_revision_requested', 'brand_deal_messages') then
    raise exception 'Confirmed revision outcome was not recorded';
  end if;
  begin
    perform public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000003',
      'fc500000-0000-4000-8000-000000000001',
      'creator', 'deliverable_approved', 'creator_deal_detail');
    raise exception 'Creator role accepted a Brand review outcome';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
  begin
    perform public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000004',
      'fc500000-0000-4000-8000-000000000001',
      'brand', 'deliverable_revision_requested', 'brand_contracts');
    raise exception 'A non-deal route accepted a Brand review outcome';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
select * from public.save_my_product_analytics_preference(
  false, 1, 'fc300000-0000-4000-8000-000000000002');
do $$
begin
  if public.record_my_product_analytics_event(
      'fc400000-0000-4000-8000-000000000005',
      'fc500000-0000-4000-8000-000000000001',
      'brand', 'deliverable_approved', 'brand_deal_messages') then
    raise exception 'Analytics was accepted after consent was revoked';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.product_analytics_events
      where actor_user_id = 'fc000000-0000-4000-8000-000000000001') <> 0 then
    raise exception 'Opt-out did not delete the owner’s analytics events';
  end if;
  if has_table_privilege('authenticated', 'public.product_analytics_events', 'insert') then
    raise exception 'Authenticated clients can directly insert analytics rows';
  end if;
end;
$$;
rollback;
select 'product_analytics_deliverable_review_outcomes PASS' as result;

-- Run after 20261104000300 on a disposable migration database.
begin;
insert into auth.users (id) values
  ('f8000000-0000-4000-8000-000000000001'),
  ('f8000000-0000-4000-8000-000000000002');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values
  ('f8100000-0000-4000-8000-000000000001', 'creator', 'room_analytics_creator',
    'Room Analytics Creator', 'f8000000-0000-4000-8000-000000000001', now()),
  ('f8100000-0000-4000-8000-000000000002', 'brand', 'room_analytics_brand',
    'Room Analytics Brand', 'f8000000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('f8000000-0000-4000-8000-000000000001',
  'f8100000-0000-4000-8000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('f8200000-0000-4000-8000-000000000002',
  'f8100000-0000-4000-8000-000000000002', 'f8000000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('f8200000-0000-4000-8000-000000000002',
  'f8000000-0000-4000-8000-000000000002', 'owner');

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_recorded boolean;
begin
  v_recorded := public.record_my_product_analytics_event(
    'f8300000-0000-4000-8000-000000000001',
    'f8400000-0000-4000-8000-000000000001',
    'creator', 'campaign_room_message_sent', 'creator_campaign_room'
  );
  if v_recorded then raise exception 'campaign-room send bypassed default-off consent'; end if;
  perform * from public.save_my_product_analytics_preference(
    true, 0, 'f8500000-0000-4000-8000-000000000001'
  );
  v_recorded := public.record_my_product_analytics_event(
    'f8300000-0000-4000-8000-000000000002',
    'f8400000-0000-4000-8000-000000000001',
    'creator', 'campaign_room_message_sent', 'creator_campaign_room'
  );
  if not v_recorded then raise exception 'consented Creator campaign-room event was rejected'; end if;
  begin
    perform public.record_my_product_analytics_event(
      'f8300000-0000-4000-8000-000000000003',
      'f8400000-0000-4000-8000-000000000001',
      'creator', 'campaign_room_message_sent', 'creator_deal_messages'
    );
    raise exception 'campaign-room event accepted on a deal-message route';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_recorded boolean;
begin
  perform * from public.save_my_product_analytics_preference(
    true, 0, 'f8500000-0000-4000-8000-000000000002'
  );
  v_recorded := public.record_my_product_analytics_event(
    'f8300000-0000-4000-8000-000000000004',
    'f8400000-0000-4000-8000-000000000002',
    'brand', 'campaign_room_message_sent', 'brand_campaign_room'
  );
  if not v_recorded then raise exception 'consented Brand campaign-room event was rejected'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.product_analytics_events
      where event_name = 'campaign_room_message_sent') <> 2
      or exists (
        select 1 from public.product_analytics_events
        where event_name = 'deal_message_sent'
      ) then
    raise exception 'campaign-room and deal-message events were not kept distinct';
  end if;
end;
$$;
rollback;
select 'product_analytics_campaign_room_messages PASS' as result;

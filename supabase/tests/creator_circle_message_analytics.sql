-- Run after migration 20261023000500 in the full disposable migration chain.
begin;
insert into auth.users (id) values
  ('f7000000-0000-4000-8000-000000000001');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('f7100000-0000-4000-8000-000000000001', 'creator', 'circle_analytics_creator',
  'Circle Analytics Creator', 'f7000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('f7000000-0000-4000-8000-000000000001',
  'f7100000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_recorded boolean;
begin
  v_recorded := public.record_my_product_analytics_event(
    'f7200000-0000-4000-8000-000000000001',
    'f7300000-0000-4000-8000-000000000001',
    'creator', 'creator_circle_message_sent', 'creator_community'
  );
  if v_recorded then raise exception 'Circle send event bypassed default-off consent'; end if;

  perform * from public.save_my_product_analytics_preference(
    true, 0, 'f7400000-0000-4000-8000-000000000001'
  );
  v_recorded := public.record_my_product_analytics_event(
    'f7200000-0000-4000-8000-000000000002',
    'f7300000-0000-4000-8000-000000000001',
    'creator', 'creator_circle_message_sent', 'creator_community'
  );
  if not v_recorded then raise exception 'consented Circle message event was not recorded'; end if;

  begin
    perform public.record_my_product_analytics_event(
      'f7200000-0000-4000-8000-000000000003',
      'f7300000-0000-4000-8000-000000000001',
      'brand', 'creator_circle_message_sent', 'creator_community'
    );
    raise exception 'Circle event accepted a mismatched role and route';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_product_analytics_event' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.product_analytics_events) <> 1
      or not exists (
        select 1 from public.product_analytics_events
        where event_name = 'creator_circle_message_sent'
          and route_key = 'creator_community'
          and actor_user_id = 'f7000000-0000-4000-8000-000000000001'
      ) then
    raise exception 'Circle analytics event was not stored within the bounded contract';
  end if;
end;
$$;

rollback;
select 'creator_circle_message_analytics PASS' as result;

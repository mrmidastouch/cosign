-- Realtime consent invalidations carry no preference value and remain private
-- even when another permissive policy is added to the shared messages table.
begin;

do $$ begin
  if has_function_privilege('anon', 'public.save_my_product_analytics_preference_web(boolean,integer,uuid)', 'execute')
    or not has_function_privilege('authenticated', 'public.save_my_product_analytics_preference_web(boolean,integer,uuid)', 'execute') then
    raise exception 'unexpected wrapper privileges';
  end if;
end $$;

create policy test_product_analytics_topic_broad_read
  on realtime.messages as permissive for select to authenticated using (true);

delete from public.product_analytics_events
  where actor_user_id in (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000006'
  );
delete from cosign_private.product_analytics_preference_requests
  where actor_user_id in (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000006'
  );
delete from public.product_analytics_preferences
  where user_id in (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000006'
  );

set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select set_config('realtime.topic',
  'user:00000000-0000-0000-0000-000000000001:product-analytics', true);
select * from public.save_my_product_analytics_preference_web(
  true, 0, 'f2900000-0000-4000-8000-000000000001'
);
do $$
begin
  if not public.record_my_product_analytics_event(
    'f2900000-0000-4000-8000-000000000011',
    'f2900000-0000-4000-8000-000000000021',
    'creator', 'workspace_page_viewed', 'creator_desk'
  ) then
    raise exception 'opted-in Creator event was not stored';
  end if;
end;
$$;
do $$
declare v_event jsonb; v_count integer;
begin
  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_count <> 1
      or v_event ->> 'event' <> 'product_analytics_preference_changed'
      or v_event -> 'payload' <> '{}'::jsonb
      or (select count(*) from jsonb_object_keys(v_event)) <> 2 then
    raise exception 'opt-in did not emit a single empty private invalidation';
  end if;

  perform set_config('realtime.topic',
    'user:00000000-0000-0000-0000-000000000006:product-analytics', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Creator read a Brand preference topic';
  end if;
end;
$$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select * from public.save_my_product_analytics_preference_web(
  false, 1, 'f2900000-0000-4000-8000-000000000002'
);
select set_config('realtime.topic',
  'user:00000000-0000-0000-0000-000000000001:product-analytics', true);
do $$
declare
  v_count integer;
  v_receipt record;
  v_current record;
begin
  select * into strict v_receipt from public.save_my_product_analytics_preference_web(
    true, 0, 'f2900000-0000-4000-8000-000000000001'
  );
  select * into strict v_current from public.get_my_product_analytics_preference();
  if not v_receipt.enabled or v_receipt.version <> 1
      or v_current.enabled or v_current.version <> 2 then
    raise exception 'exact replay did not confirm opt-in while preserving the later opt-out';
  end if;

  begin
    perform * from public.save_my_product_analytics_preference_web(
      true, 0, 'f2900000-0000-4000-8000-000000000003'
    );
    raise exception 'an uncommitted attempt received a save receipt';
  exception when raise_exception then
    if sqlerrm <> 'stale_product_analytics_preference' then raise; end if;
  end;

  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  if v_count <> 2 then
    raise exception 'opt-out or idempotent replay emitted unexpected preference invalidations';
  end if;
  if public.record_my_product_analytics_event(
      'f2900000-0000-4000-8000-000000000012',
      'f2900000-0000-4000-8000-000000000022',
      'creator', 'workspace_page_viewed', 'creator_desk'
  ) then
    raise exception 'opt-out still accepted a new product analytics event';
  end if;

  perform set_config('realtime.topic',
    'user:00000000-0000-0000-0000-000000000006:product-analytics', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'a broad permissive policy exposed another user’s topic';
  end if;

  begin
    insert into realtime.messages (topic, extension, payload)
    values (realtime.topic(), 'broadcast', '{}'::jsonb);
    raise exception 'authenticated user published an analytics invalidation';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

-- The preference mutation removes previously stored owner events. Inspect the
-- private table only after leaving the authenticated role because clients
-- intentionally have no direct SELECT permission on it.
do $$
begin
  if exists (select 1 from public.product_analytics_events
      where actor_user_id = '00000000-0000-0000-0000-000000000001') then
    raise exception 'opt-out did not remove the owner’s previously stored events';
  end if;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform * from realtime.messages;
    raise exception 'anonymous user read private analytics broadcasts';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
rollback;

select 'web_product_analytics_conflict_response PASS' as result;

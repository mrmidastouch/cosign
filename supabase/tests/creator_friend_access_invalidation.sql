-- Disposable-only regression for empty Friend access invalidations. All rows,
-- Realtime events, and the injected Realtime failure are rolled back.

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'realtime.messages'::regclass)
      or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_notification_broadcast_owner'
          and permissive = 'PERMISSIVE'
      )
      or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_notification_broadcast_owner_guard'
          and permissive = 'RESTRICTIVE'
      )
      or has_function_privilege('authenticated',
        'realtime.send(jsonb,text,text,boolean)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.broadcast_creator_friend_access_change()', 'execute')
      or has_table_privilege('authenticated',
        'public.creator_friend_connections', 'select') then
    raise exception 'Friend invalidation or existing private notification RLS is unsafe';
  end if;
  if not exists (
      select 1 from pg_catalog.pg_trigger trigger_row
      where trigger_row.tgrelid = 'public.creator_friend_connections'::regclass
        and trigger_row.tgname = 'creator_friend_access_realtime_invalidation'
        and not trigger_row.tgisinternal
    ) then
    raise exception 'Friend access invalidation trigger is missing';
  end if;
end;
$$;

begin;

-- Simulate an unrelated permissive policy: the existing restrictive owner
-- guard must still prevent another user from reading these notification topics.
create policy test_creator_friend_notification_topic_broad_read
  on realtime.messages as permissive for select to authenticated using (true);

insert into auth.users (id)
select ('e9200000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid
from pg_catalog.generate_series(1, 11) as sample(i);
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
)
select
  ('e9210000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid,
  'creator', 'friend_access_' || sample.i,
  'Disposable Friend Access ' || sample.i,
  ('e9200000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid,
  pg_catalog.now()
from pg_catalog.generate_series(1, 11) as sample(i);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select profile.owner_user_id, profile.id, 'complete'
from public.profiles profile
where profile.handle like 'friend_access_%';

insert into public.creator_friend_connections (
  id, user_low_id, user_high_id, requested_by_user_id, state, version, decided_at
) values
  ('e9220000-0000-4000-8000-000000000001',
    'e9200000-0000-4000-8000-000000000001',
    'e9200000-0000-4000-8000-000000000002',
    'e9200000-0000-4000-8000-000000000001', 'accepted', 2, pg_catalog.now()),
  ('e9220000-0000-4000-8000-000000000002',
    'e9200000-0000-4000-8000-000000000003',
    'e9200000-0000-4000-8000-000000000004',
    'e9200000-0000-4000-8000-000000000003', 'accepted', 4, pg_catalog.now()),
  ('e9220000-0000-4000-8000-000000000003',
    'e9200000-0000-4000-8000-000000000005',
    'e9200000-0000-4000-8000-000000000006',
    'e9200000-0000-4000-8000-000000000005', 'pending', 1, null),
  ('e9220000-0000-4000-8000-000000000004',
    'e9200000-0000-4000-8000-000000000007',
    'e9200000-0000-4000-8000-000000000008',
    'e9200000-0000-4000-8000-000000000007', 'removed', 3, pg_catalog.now()),
  ('e9220000-0000-4000-8000-000000000005',
    'e9200000-0000-4000-8000-000000000010',
    'e9200000-0000-4000-8000-000000000011',
    'e9200000-0000-4000-8000-000000000010', 'accepted', 2, pg_catalog.now());

create temporary table creator_friend_access_side_effect_baseline as
select
  (select pg_catalog.count(*)
   from public.in_app_notifications notification
   where notification.recipient_user_id in (
     select ('e9200000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid
     from pg_catalog.generate_series(1, 11) as sample(i)
   )) as notice_count,
  (select pg_catalog.count(*)
   from cosign_private.notification_delivery_outbox delivery
   where delivery.recipient_user_id in (
     select ('e9200000-0000-4000-8000-' || pg_catalog.lpad(sample.i::text, 12, '0'))::uuid
     from pg_catalog.generate_series(1, 11) as sample(i)
   )) as delivery_count;

set local role authenticated;
select pg_catalog.set_config(
  'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000001', true
);
do $$
declare
  v_result record;
begin
  select * into v_result from public.transition_creator_friend_connection(
    'e9220000-0000-4000-8000-000000000001', 'remove', 2,
    'e9230000-0000-4000-8000-000000000001'
  );
  if v_result.state <> 'removed' or v_result.version <> 3 then
    raise exception 'normal unfriend did not remove the accepted connection';
  end if;
  select * into v_result from public.transition_creator_friend_connection(
    'e9220000-0000-4000-8000-000000000001', 'remove', 2,
    'e9230000-0000-4000-8000-000000000001'
  );
  if v_result.state <> 'removed' or v_result.version <> 3 then
    raise exception 'exact unfriend replay did not return the original result';
  end if;
end;
$$;

select pg_catalog.set_config(
  'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000003', true
);
do $$
begin
  if not public.block_creator(
      'e9210000-0000-4000-8000-000000000004',
      'e9230000-0000-4000-8000-000000000002'
    )
      or not public.block_creator(
        'e9210000-0000-4000-8000-000000000004',
        'e9230000-0000-4000-8000-000000000002'
      )
      or not public.block_creator(
        'e9210000-0000-4000-8000-000000000004',
        'e9230000-0000-4000-8000-000000000003'
      ) then
    raise exception 'normal block, exact replay, or no-op block failed';
  end if;
end;
$$;

select pg_catalog.set_config(
  'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000005', true
);
do $$
begin
  if not public.block_creator(
      'e9210000-0000-4000-8000-000000000006',
      'e9230000-0000-4000-8000-000000000004'
    ) then
    raise exception 'blocking a pending request failed';
  end if;
end;
$$;

select pg_catalog.set_config(
  'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000007', true
);
do $$
begin
  if not public.block_creator(
      'e9210000-0000-4000-8000-000000000008',
      'e9230000-0000-4000-8000-000000000005'
    ) then
    raise exception 'block against an already removed connection failed';
  end if;
end;
$$;

do $$
declare
  v_case record;
  v_event jsonb;
  v_count integer;
begin
  for v_case in
    select * from (values
      ('e9200000-0000-4000-8000-000000000001'::uuid, 1),
      ('e9200000-0000-4000-8000-000000000002'::uuid, 1),
      ('e9200000-0000-4000-8000-000000000003'::uuid, 1),
      ('e9200000-0000-4000-8000-000000000004'::uuid, 1),
      ('e9200000-0000-4000-8000-000000000005'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000006'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000007'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000008'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000009'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000010'::uuid, 0),
      ('e9200000-0000-4000-8000-000000000011'::uuid, 0)
    ) as expected(user_id, event_count)
  loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_case.user_id::text, true);
    perform pg_catalog.set_config(
      'realtime.topic', 'user:' || v_case.user_id::text || ':notifications', true
    );
    select pg_catalog.count(*)::integer into v_count
    from realtime.messages message
    where message.topic = realtime.topic()
      and message.extension = 'broadcast'
      and message.payload ->> 'event' = 'creator_friend_access_changed';
    if v_count <> v_case.event_count then
      raise exception 'recipient % saw % Friend invalidations, expected %',
        v_case.user_id, v_count, v_case.event_count;
    end if;
    if v_case.event_count = 1 then
      select message.payload into v_event
      from realtime.messages message
      where message.topic = realtime.topic()
        and message.extension = 'broadcast'
        and message.payload ->> 'event' = 'creator_friend_access_changed';
      if v_event is distinct from pg_catalog.jsonb_build_object(
          'event', 'creator_friend_access_changed', 'payload', '{}'::jsonb
        ) or (select pg_catalog.count(*)
              from pg_catalog.jsonb_object_keys(v_event)) <> 2 then
        raise exception 'Friend invalidation included private identifiers or content';
      end if;
    end if;
  end loop;

  -- The broad permissive test policy must not expose another recipient's event.
  perform pg_catalog.set_config(
    'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000009', true
  );
  perform pg_catalog.set_config(
    'realtime.topic', 'user:e9200000-0000-4000-8000-000000000001:notifications', true
  );
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'unrelated Creator read another participant notification topic';
  end if;

  perform pg_catalog.set_config(
    'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000001', true
  );
  perform pg_catalog.set_config(
    'realtime.topic', 'user:e9200000-0000-4000-8000-000000000002:notifications', true
  );
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'participant read the other participant notification topic';
  end if;

  begin
    insert into realtime.messages (topic, extension, payload)
    values (realtime.topic(), 'broadcast', '{}'::jsonb);
    raise exception 'authenticated user sent a Realtime message directly';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select pg_catalog.count(*) from public.in_app_notifications notice
      where notice.recipient_user_id between
        'e9200000-0000-4000-8000-000000000001'::uuid and
        'e9200000-0000-4000-8000-000000000011'::uuid)
      is distinct from (select notice_count from creator_friend_access_side_effect_baseline)
      or (select pg_catalog.count(*) from cosign_private.notification_delivery_outbox delivery
          where delivery.recipient_user_id between
            'e9200000-0000-4000-8000-000000000001'::uuid and
            'e9200000-0000-4000-8000-000000000011'::uuid)
        is distinct from (select delivery_count from creator_friend_access_side_effect_baseline) then
    raise exception 'Friend removal emitted a visible notice or delivery job';
  end if;
end;
$$;

-- Make the local Realtime adapter fail. Friend state transitions must still
-- commit within this test transaction because publication is best-effort.
create or replace function realtime.send(
  p_payload jsonb, p_event text, p_topic text, p_private boolean
)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'simulated Realtime publication failure';
end;
$$;

set local role authenticated;
select pg_catalog.set_config(
  'request.jwt.claim.sub', 'e9200000-0000-4000-8000-000000000010', true
);
do $$
begin
  if not public.block_creator(
      'e9210000-0000-4000-8000-000000000011',
      'e9230000-0000-4000-8000-000000000006'
    ) then
    raise exception 'Realtime failure prevented the block operation';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select connection.state from public.creator_friend_connections connection
      where connection.id = 'e9220000-0000-4000-8000-000000000005') <> 'removed'
      or exists (
        select 1 from realtime.messages message
        where message.topic in (
          'user:e9200000-0000-4000-8000-000000000010:notifications',
          'user:e9200000-0000-4000-8000-000000000011:notifications'
        ) and message.payload ->> 'event' = 'creator_friend_access_changed'
      ) then
    raise exception 'best-effort publication failure did not isolate the block';
  end if;
end;
$$;

rollback;

select 'creator_friend_access_invalidation PASS' as result;

do $$
begin
  if (select count(*) from pg_catalog.pg_policies
      where schemaname = 'realtime' and tablename = 'messages'
        and policyname in (
          'cosign_circle_message_broadcast_member',
          'cosign_circle_message_broadcast_member_guard',
          'cosign_circle_message_broadcast_no_anon_read'
        )) <> 3
      or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_circle_message_broadcast_member_guard'
          and permissive = 'RESTRICTIVE'
      )
      or not has_function_privilege('authenticated',
        'cosign_private.can_read_creator_circle_message_topic(text)', 'execute')
      or has_function_privilege('anon',
        'cosign_private.can_read_creator_circle_message_topic(text)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.broadcast_creator_circle_message_change()', 'execute') then
    raise exception 'Circle message Broadcast policy or helper grants are too broad or missing';
  end if;
end;
$$;

begin;
-- A deliberately broad policy simulates an unrelated feature. The restrictive
-- Circle guard must keep Circle topics member-only even when it is present.
create policy test_circle_message_topic_broad_read
  on realtime.messages as permissive for select to authenticated using (true);

insert into auth.users (id) values
  ('f6000000-0000-4000-8000-000000000001'),
  ('f6000000-0000-4000-8000-000000000002'),
  ('f6000000-0000-4000-8000-000000000003');
insert into public.creator_circles (
  id, owner_user_id, name, focus, purpose, visibility, invite_policy
) values (
  'f6100000-0000-4000-8000-000000000001',
  'f6000000-0000-4000-8000-000000000001',
  'Realtime test circle', 'shop', 'Transactional realtime authorization test.',
  'private', 'managers_only'
);
insert into public.creator_circle_memberships (
  circle_id, user_id, role, state, joined_at
) values
  ('f6100000-0000-4000-8000-000000000001',
   'f6000000-0000-4000-8000-000000000001', 'owner', 'member', now()),
  ('f6100000-0000-4000-8000-000000000001',
   'f6000000-0000-4000-8000-000000000002', 'member', 'member', now());
insert into public.creator_circle_channels (
  id, circle_id, name, kind, created_by_user_id
) values (
  'f6200000-0000-4000-8000-000000000001',
  'f6100000-0000-4000-8000-000000000001',
  'Main chat', 'main', 'f6000000-0000-4000-8000-000000000001'
);
insert into public.creator_circle_messages (
  id, circle_id, channel_id, sender_user_id, body
) values (
  'f6300000-0000-4000-8000-000000000001',
  'f6100000-0000-4000-8000-000000000001',
  'f6200000-0000-4000-8000-000000000001',
  'f6000000-0000-4000-8000-000000000001',
  'private message body must never enter the Broadcast payload'
);

set local role authenticated;
select set_config('request.jwt.claim.sub',
  'f6000000-0000-4000-8000-000000000001', true);
select set_config('realtime.topic',
  'circle:f6100000-0000-4000-8000-000000000001:channel:f6200000-0000-4000-8000-000000000001:messages', true);
do $$
declare
  v_count integer;
  v_event jsonb;
begin
  select count(*) into v_count from realtime.messages
    where topic = realtime.topic();
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_count <> 1
      or v_event ->> 'event' <> 'circle_messages_changed'
      or v_event -> 'payload' <> '{}'::jsonb
      or (select count(*) from pg_catalog.jsonb_object_keys(v_event)) <> 2
      or v_event::text like '%private message body%' then
    raise exception 'Circle message did not emit only an empty invalidation';
  end if;

  -- Another current member can read the invalidation for the same channel.
  perform set_config('request.jwt.claim.sub',
    'f6000000-0000-4000-8000-000000000002', true);
  if (select count(*) from realtime.messages where topic = realtime.topic()) <> 1 then
    raise exception 'Circle member could not subscribe to the shared channel';
  end if;

  -- The broad test policy must not expose a private channel to a non-member.
  perform set_config('request.jwt.claim.sub',
    'f6000000-0000-4000-8000-000000000003', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Non-member read a private Circle message invalidation';
  end if;
  perform set_config('realtime.topic',
    'circle:f6100000-0000-4000-8000-000000000001:channel:f6200000-0000-4000-8000-000000000099:messages', true);
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'Member subscribed to a channel outside the Circle';
  end if;

  begin
    insert into realtime.messages (topic, extension, payload)
    values (
      'circle:f6100000-0000-4000-8000-000000000001:channel:f6200000-0000-4000-8000-000000000001:messages',
      'broadcast', '{}'::jsonb
    );
    raise exception 'Authenticated user inserted a Realtime message directly';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

-- A redaction invalidates the same channel exactly once; a no-op update is quiet.
update public.creator_circle_messages
  set redacted_at = now(),
      redacted_by_user_id = 'f6000000-0000-4000-8000-000000000001',
      redaction_reason = 'test'
  where id = 'f6300000-0000-4000-8000-000000000001';
update public.creator_circle_messages
  set redacted_at = redacted_at
  where id = 'f6300000-0000-4000-8000-000000000001';

set local role authenticated;
select set_config('request.jwt.claim.sub',
  'f6000000-0000-4000-8000-000000000001', true);
select set_config('realtime.topic',
  'circle:f6100000-0000-4000-8000-000000000001:channel:f6200000-0000-4000-8000-000000000001:messages', true);
do $$
begin
  if (select count(*) from realtime.messages where topic = realtime.topic()) <> 2 then
    raise exception 'Circle redaction did not emit exactly one follow-up invalidation';
  end if;
end;
$$;
reset role;

set local role anon;
do $$
declare v_count integer;
begin
  begin
    select count(*) into v_count from realtime.messages
      where topic = 'circle:f6100000-0000-4000-8000-000000000001:channel:f6200000-0000-4000-8000-000000000001:messages';
    if v_count <> 0 then
      raise exception 'Anonymous user read a private Circle message invalidation';
    end if;
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
rollback;

select 'creator_circle_message_realtime PASS' as result;

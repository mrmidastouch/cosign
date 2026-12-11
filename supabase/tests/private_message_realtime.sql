-- Run after deal_private_messages.sql and campaign_rooms.sql in a disposable
-- database. Synthetic sends are transaction-scoped; no hosted project data is
-- read or modified.
do $$
begin
  if not coalesce((
    select relrowsecurity from pg_catalog.pg_class
    where oid = 'realtime.messages'::regclass
  ), false)
      or not has_table_privilege('authenticated',
        'realtime.messages', 'select')
      or has_table_privilege('anon', 'realtime.messages', 'select')
      or has_table_privilege('authenticated',
        'realtime.messages', 'insert')
      or has_table_privilege('authenticated',
        'public.deal_private_messages', 'select')
      or has_table_privilege('authenticated',
        'public.campaign_room_messages', 'select')
      or not has_function_privilege('authenticated',
        'cosign_private.can_read_private_message_topic(text)', 'execute')
      or has_function_privilege('anon',
        'cosign_private.can_read_private_message_topic(text)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.broadcast_deal_private_message_change()', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.broadcast_campaign_room_message_change()', 'execute')
      or (select count(*) from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname in (
            'cosign_private_message_broadcast_no_anon_read',
            'cosign_private_message_broadcast_reader',
            'cosign_private_message_broadcast_reader_guard'
          )) <> 3
      or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_private_message_broadcast_reader_guard'
          and permissive = 'RESTRICTIVE'
      ) or not exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'realtime' and tablename = 'messages'
          and policyname = 'cosign_private_message_broadcast_no_anon_read'
          and permissive = 'RESTRICTIVE'
      ) then
    raise exception 'private message Realtime grants or restrictive policy are missing or too broad';
  end if;
end;
$$;

begin;
-- Simulate an unrelated feature with a broad permissive read policy. The new
-- restrictive guard must still keep both private message namespaces scoped.
create policy test_private_message_topic_broad_read
  on realtime.messages as permissive for select to authenticated using (true);

do $$
declare
  v_deal_id uuid;
  v_campaign_id uuid;
  v_room_id uuid;
  v_workspace_id uuid;
begin
  select deal.id, deal.campaign_id, deal.brand_workspace_id
    into v_deal_id, v_campaign_id, v_workspace_id
  from public.deals deal
  where deal.creator_user_id = '00000000-0000-0000-0000-000000000001'
    and exists (
      select 1 from public.brand_workspaces workspace
      where workspace.id = deal.brand_workspace_id
        and workspace.created_by_user_id =
          '00000000-0000-0000-0000-000000000006'
    )
  order by deal.created_at, deal.id
  limit 1;
  select room.id into v_room_id from public.campaign_rooms room
    where room.campaign_id = v_campaign_id;

  if v_deal_id is null or v_campaign_id is null or v_room_id is null
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_workspace_id
          and membership.user_id =
            '00000000-0000-0000-0000-000000000006'
          and membership.revoked_at is null
      ) or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_workspace_id
          and membership.user_id =
            '00000000-0000-0000-0000-000000000003'
      ) then
    raise exception 'private message Realtime test fixtures are missing';
  end if;

  perform set_config('cosign.test.private_message_deal_id', v_deal_id::text, true);
  perform set_config('cosign.test.private_message_campaign_id', v_campaign_id::text, true);
  perform set_config('cosign.test.private_message_room_id', v_room_id::text, true);
  perform set_config('cosign.test.private_message_workspace_id', v_workspace_id::text, true);
end;
$$;

-- A revoked Brand team member remains in the workspace history, but no longer
-- qualifies as a reader. This update is rolled back with the test transaction.
update public.brand_memberships
  set revoked_at = coalesce(revoked_at, now())
  where workspace_id = current_setting(
    'cosign.test.private_message_workspace_id')::uuid
    and user_id = '00000000-0000-0000-0000-000000000003';

insert into public.deal_private_messages (
  id, deal_id, thread_id, sender_user_id, body
) values (
  'f9000000-0000-4000-8000-000000000001',
  current_setting('cosign.test.private_message_deal_id')::uuid,
  (select thread.id from public.deal_private_threads thread
   where thread.deal_id = current_setting(
     'cosign.test.private_message_deal_id')::uuid),
  '00000000-0000-0000-0000-000000000001',
  'deal body must remain behind the authorized list RPC'
);
insert into public.campaign_room_messages (
  id, campaign_id, room_id, channel, sender_user_id, sender_role, body
) values
  (
    'f9000000-0000-4000-8000-000000000002',
    current_setting('cosign.test.private_message_campaign_id')::uuid,
    current_setting('cosign.test.private_message_room_id')::uuid,
    'main', '00000000-0000-0000-0000-000000000001', 'creator',
    'main room body must remain behind the authorized list RPC'
  ),
  (
    'f9000000-0000-4000-8000-000000000003',
    current_setting('cosign.test.private_message_campaign_id')::uuid,
    current_setting('cosign.test.private_message_room_id')::uuid,
    'announcement', '00000000-0000-0000-0000-000000000006', 'brand',
    'announcement body must remain behind the authorized list RPC'
  );

-- Verify the trigger envelope carries no message content or identifiers.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select set_config('realtime.topic',
  'deal:' || current_setting('cosign.test.private_message_deal_id')
    || ':messages', true);
do $$
declare
  v_event jsonb;
begin
  if (select count(*) from realtime.messages
      where topic = realtime.topic()) <> 1 then
    raise exception 'deal message insert did not emit exactly one invalidation';
  end if;
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_event ->> 'event' is distinct from 'deal_messages_changed'
      or v_event -> 'payload' is distinct from '{}'::jsonb
      or (select count(*) from pg_catalog.jsonb_object_keys(v_event)) <> 2
      or v_event::text like '%deal body must remain%'
      or v_event::text like '%f9000000-0000-4000-8000-000000000001%' then
    raise exception 'deal Broadcast exposed content or more than the empty invalidation';
  end if;

  -- The participant may refetch the message through the established RPC; the
  -- table itself is not directly readable to clients.
  if (select body from public.list_deal_private_messages(
        current_setting('cosign.test.private_message_deal_id')::uuid)
        where message_id = 'f9000000-0000-4000-8000-000000000001'
      ) is distinct from 'deal body must remain behind the authorized list RPC' then
    raise exception 'authorized deal list RPC did not return message content';
  end if;
end;
$$;

-- The matching active Brand member reads the same deal invalidation.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
do $$
begin
  if (select count(*) from realtime.messages where topic = realtime.topic()) <> 1 then
    raise exception 'active Brand member could not subscribe to deal messages';
  end if;
end;
$$;

-- The Creator is authorized for both campaign room channels.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
select set_config('realtime.topic',
  'campaign:' || current_setting('cosign.test.private_message_campaign_id')
    || ':channel:main:messages', true);
do $$
declare
  v_event jsonb;
begin
  if (select count(*) from realtime.messages
      where topic = realtime.topic()) <> 1 then
    raise exception 'campaign main insert did not emit exactly one invalidation';
  end if;
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_event ->> 'event' is distinct from 'campaign_room_messages_changed'
      or v_event -> 'payload' is distinct from '{}'::jsonb
      or (select count(*) from pg_catalog.jsonb_object_keys(v_event)) <> 2
      or v_event::text like '%main room body must remain%'
      or v_event::text like '%f9000000-0000-4000-8000-000000000002%' then
    raise exception 'campaign main Broadcast exposed content or more than the empty invalidation';
  end if;

  if (select body from public.list_campaign_room_messages(
        current_setting('cosign.test.private_message_campaign_id')::uuid,
        'main')
        where message_id = 'f9000000-0000-4000-8000-000000000002'
      ) is distinct from 'main room body must remain behind the authorized list RPC' then
    raise exception 'authorized campaign list RPC did not return message content';
  end if;
end;
$$;
select set_config('realtime.topic',
  'campaign:' || current_setting('cosign.test.private_message_campaign_id')
    || ':channel:announcement:messages', true);
do $$
declare
  v_event jsonb;
begin
  if (select count(*) from realtime.messages where topic = realtime.topic()) <> 1 then
    raise exception 'Creator could not subscribe to campaign announcements';
  end if;
  select payload into v_event from realtime.messages
    where topic = realtime.topic() limit 1;
  if v_event ->> 'event' is distinct from 'campaign_room_messages_changed'
      or v_event -> 'payload' is distinct from '{}'::jsonb
      or (select count(*) from pg_catalog.jsonb_object_keys(v_event)) <> 2
      or v_event::text like '%announcement body must remain%'
      or v_event::text like '%f9000000-0000-4000-8000-000000000003%' then
    raise exception 'campaign announcement Broadcast exposed content or more than the empty invalidation';
  end if;
end;
$$;

-- The Brand member can subscribe to both channels too.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
do $$
begin
  if (select count(*) from realtime.messages where topic = realtime.topic()) <> 1 then
    raise exception 'active Brand member could not subscribe to campaign announcements';
  end if;
end;
$$;

-- A passed applicant, unrelated user, and revoked Brand member must all be
-- denied even under the unrelated broad permissive policy above.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'passed applicant read a campaign message invalidation';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'unrelated user read a campaign message invalidation';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'revoked Brand member read a campaign message invalidation';
  end if;
end;
$$;

-- Try the same unauthorized identities against the deal topic.
select set_config('realtime.topic',
  'deal:' || current_setting('cosign.test.private_message_deal_id')
    || ':messages', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'revoked Brand member read a deal message invalidation';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'unrelated user read a deal message invalidation';
  end if;
end;
$$;
select set_config('realtime.topic',
  'deal:not-a-uuid:messages', true);
do $$
begin
  if exists (select 1 from realtime.messages where topic = realtime.topic()) then
    raise exception 'broad permissive policy exposed a malformed deal topic';
  end if;
end;
$$;

do $$
begin
  insert into realtime.messages (topic, extension, payload)
  values (realtime.topic(), 'broadcast', '{}'::jsonb);
  raise exception 'authenticated user inserted a Realtime message directly';
exception when insufficient_privilege then
  null;
end;
$$;
reset role;

set local role anon;
do $$
begin
  begin
    perform * from realtime.messages;
    raise exception 'anonymous user read private message invalidations';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
rollback;

select 'private_message_realtime PASS' as result;

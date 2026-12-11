-- Disposable fixture for private, payload-free Circle cache invalidation.
begin;

insert into auth.users (id) values
  ('e9700000-0000-4000-8000-000000000001'),
  ('e9700000-0000-4000-8000-000000000002'),
  ('e9700000-0000-4000-8000-000000000003');
insert into public.profiles (id, owner_user_id, kind, handle, display_name, published_at) values
  ('e9710000-0000-4000-8000-000000000001', 'e9700000-0000-4000-8000-000000000001',
    'creator', 'visibility_realtime_actor', 'Visibility Realtime Actor', now()),
  ('e9710000-0000-4000-8000-000000000002', 'e9700000-0000-4000-8000-000000000002',
    'creator', 'visibility_realtime_target', 'Visibility Realtime Target', now()),
  ('e9710000-0000-4000-8000-000000000003', 'e9700000-0000-4000-8000-000000000003',
    'creator', 'visibility_realtime_bystander', 'Visibility Realtime Bystander', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
  select profile.owner_user_id, profile.id, 'complete' from public.profiles profile
  where profile.id in ('e9710000-0000-4000-8000-000000000001',
    'e9710000-0000-4000-8000-000000000002', 'e9710000-0000-4000-8000-000000000003');

-- The local stub does not otherwise preserve its private argument. A public
-- send or injected failure for one exact topic must produce no stored event.
create or replace function realtime.send(
  p_payload jsonb, p_event text, p_topic text, p_private boolean
)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_event = 'creator_circle_visibility_changed' and (
    p_private is distinct from true
    or p_topic = current_setting('cosign.test.circle_visibility_failure_topic', true)
  ) then
    raise exception 'simulated private Realtime send failure';
  end if;
  insert into realtime.messages (topic, extension, payload)
  values (p_topic, 'broadcast', jsonb_build_object('event', p_event, 'payload', p_payload));
end;
$$;

-- A broad permissive policy still must not allow cross-recipient reads.
create policy test_circle_visibility_broad_read on realtime.messages
  as permissive for select to authenticated using (true);

do $$
declare
  v_actor constant uuid := 'e9700000-0000-4000-8000-000000000001';
  v_target constant uuid := 'e9700000-0000-4000-8000-000000000002';
  v_bystander constant uuid := 'e9700000-0000-4000-8000-000000000003';
  v_target_profile constant uuid := 'e9710000-0000-4000-8000-000000000002';
  v_actor_topic constant text := 'user:' || v_actor::text || ':notifications';
  v_target_topic constant text := 'user:' || v_target::text || ':notifications';
  v_payload constant jsonb := '{"event":"creator_circle_visibility_changed","payload":{}}';
  v_step record;
  v_result boolean;
  v_retry boolean;
  v_revision_users uuid[];
  v_revisions uuid[];
  v_prior_revisions uuid[] := array[]::uuid[];
  v_retry_revisions uuid[];
  v_message_before bigint;
  v_message_after bigint;
  v_topics text[];
  v_notice_count bigint := (select count(*) from public.in_app_notifications);
  v_outbox_count bigint := (select count(*) from cosign_private.notification_delivery_outbox);
  v_push_count bigint := (select count(*) from cosign_private.notification_push_target_deliveries);
begin
  if exists (select 1 from public.creator_friend_connections connection
      where connection.user_low_id = v_actor and connection.user_high_id = v_target)
      or has_function_privilege('authenticated', 'realtime.send(jsonb,text,text,boolean)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.advance_creator_circle_visibility_revision()', 'execute')
      or has_table_privilege('anon', 'realtime.messages', 'select') then
    raise exception 'fixture must be never-friends and broadcast authority remains private';
  end if;

  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  for v_step in select * from (values
    (1, true, 'available', 'e9720000-0000-4000-8000-000000000001'::uuid, array[v_actor_topic, v_target_topic]),
    (2, false, 'available', 'e9720000-0000-4000-8000-000000000002'::uuid, array[v_actor_topic, v_target_topic]),
    (3, true, 'partial_failure', 'e9720000-0000-4000-8000-000000000003'::uuid, array[v_actor_topic]),
    (4, false, 'missing', 'e9720000-0000-4000-8000-000000000004'::uuid, array[]::text[])
  ) step(number, block, transport, request_id, topics) order by number
  loop
    if v_step.transport = 'partial_failure' then
      perform set_config('cosign.test.circle_visibility_failure_topic', v_target_topic, true);
    elsif v_step.transport = 'missing' then
      alter function realtime.send(jsonb, text, text, boolean) rename to test_circle_visibility_send_unavailable;
    end if;
    select coalesce(max(id), 0) into v_message_before from realtime.messages;
    set local role authenticated;
    if v_step.block then
      v_result := public.block_creator(v_target_profile, v_step.request_id);
    else
      v_result := public.unblock_creator(v_target_profile, v_step.request_id);
    end if;
    reset role;

    select array_agg(user_id order by user_id), array_agg(revision order by user_id)
      into v_revision_users, v_revisions from cosign_private.creator_circle_visibility_revisions
      where user_id in (v_actor, v_target, v_bystander);
    select coalesce(array_agg(topic order by topic), array[]::text[]), coalesce(max(id), v_message_before)
      into v_topics, v_message_after from realtime.messages where id > v_message_before;
    if v_result is distinct from true
        or (exists (select 1 from public.creator_friend_blocks
          where blocker_user_id = v_actor and blocked_user_id = v_target)) is distinct from v_step.block
        or v_revision_users is distinct from array[v_actor, v_target]
        or v_revisions[1] = v_revisions[2]
        or v_revisions[1] is not distinct from v_prior_revisions[1]
        or v_revisions[2] is not distinct from v_prior_revisions[2]
        or v_topics is distinct from v_step.topics
        or exists (select 1 from realtime.messages where id > v_message_before
          and (extension <> 'broadcast' or payload is distinct from v_payload)) then
      raise exception 'visibility transition % changed the wrong revision, topic or payload', v_step.number;
    end if;

    set local role authenticated;
    if v_step.block then
      v_retry := public.block_creator(v_target_profile, v_step.request_id);
    else
      v_retry := public.unblock_creator(v_target_profile, v_step.request_id);
    end if;
    reset role;
    select array_agg(revision order by user_id) into v_retry_revisions
      from cosign_private.creator_circle_visibility_revisions where user_id in (v_actor, v_target, v_bystander);
    if v_retry is distinct from true or v_retry_revisions is distinct from v_revisions
        or exists (select 1 from realtime.messages where id > v_message_after)
        or (select count(*) from public.audit_events audit
          where audit.actor_user_id = v_actor and audit.request_id = v_step.request_id
            and audit.action = case when v_step.block then 'creator_block_created'
              else 'creator_block_removed' end) <> 1 then
      raise exception 'visibility transition % replay duplicated or changed state', v_step.number;
    end if;
    v_prior_revisions := v_revisions;
  end loop;

  set local role authenticated;
  perform set_config('realtime.topic', v_actor_topic, true);
  if (select count(*) from realtime.messages where topic = v_actor_topic and payload = v_payload) <> 3 then
    raise exception 'actor did not receive both normal signals and the surviving partial-outage signal';
  end if;
  perform set_config('realtime.topic', v_target_topic, true);
  if exists (select 1 from realtime.messages where topic = v_target_topic) then
    raise exception 'one participant could read the other participant topic';
  end if;
  perform set_config('request.jwt.claim.sub', v_target::text, true);
  if (select count(*) from realtime.messages where topic = v_target_topic and payload = v_payload) <> 2 then
    raise exception 'target did not receive exactly the two normal private signals';
  end if;
  perform set_config('request.jwt.claim.sub', v_bystander::text, true);
  if exists (select 1 from realtime.messages where topic in (v_actor_topic, v_target_topic)) then
    raise exception 'bystander could read a participant visibility signal';
  end if;
  reset role;

  if (select count(*) from public.in_app_notifications) <> v_notice_count
      or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_count
      or (select count(*) from cosign_private.notification_push_target_deliveries) <> v_push_count then
    raise exception 'visibility transition produced an in-app notification, email or push delivery';
  end if;
end;
$$;

rollback;
select 'creator_circle_visibility_realtime PASS' as result;

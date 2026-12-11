-- Run after migrations through 20260929061535 in an empty local database.
begin;

insert into auth.users (id) values
  ('c0000000-0000-0000-0000-000000000051'),
  ('c0000000-0000-0000-0000-000000000052'),
  ('c0000000-0000-0000-0000-000000000053');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('c1000000-0000-0000-0000-000000000051','creator','dana_creator','Dana','c0000000-0000-0000-0000-000000000051',now()),
  ('c1000000-0000-0000-0000-000000000052','creator','eli_creator','Eli','c0000000-0000-0000-0000-000000000052',now()),
  ('c1000000-0000-0000-0000-000000000053','creator','faye_creator','Faye','c0000000-0000-0000-0000-000000000053',now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('c0000000-0000-0000-0000-000000000051','c1000000-0000-0000-0000-000000000051','complete'),
  ('c0000000-0000-0000-0000-000000000052','c1000000-0000-0000-0000-000000000052','complete'),
  ('c0000000-0000-0000-0000-000000000053','c1000000-0000-0000-0000-000000000053','complete');

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'public.creator_friend_threads'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'public.creator_friend_messages'::regclass)
      or has_table_privilege('authenticated','public.creator_friend_threads','select')
      or has_table_privilege('authenticated','public.creator_friend_messages','select')
      or has_table_privilege('authenticated','cosign_private.creator_friend_message_notification_outbox','select')
      or has_function_privilege('anon','public.send_creator_friend_message(uuid,uuid,text)','execute')
      or not has_function_privilege('authenticated','public.send_creator_friend_message(uuid,uuid,text)','execute') then
    raise exception 'friend chat grants or RLS are unsafe';
  end if;
end;
$$;

insert into public.creator_friend_connections (
  user_low_id, user_high_id, requested_by_user_id, state
) values (
  'c0000000-0000-0000-0000-000000000051',
  'c0000000-0000-0000-0000-000000000052',
  'c0000000-0000-0000-0000-000000000051', 'pending'
);
select set_config('cosign.test.friend_chat_connection', (
  select id::text from public.creator_friend_connections
  where user_low_id = 'c0000000-0000-0000-0000-000000000051'
    and user_high_id = 'c0000000-0000-0000-0000-000000000052'
), false);

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000051',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_creator_friend_thread(
      'c1000000-0000-0000-0000-000000000052')) <> 0 then
    raise exception 'pending request exposed a friend thread';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000052',false);
set role authenticated;
do $$
declare accepted record;
begin
  select * into accepted from public.transition_creator_friend_connection(
    current_setting('cosign.test.friend_chat_connection')::uuid,
    'accept', 1, 'a0000000-0000-0000-0000-000000000051');
  if accepted.state <> 'accepted' or accepted.version <> 2
      or (select count(*) from public.get_creator_friend_thread(
        'c1000000-0000-0000-0000-000000000051')) <> 1 then
    raise exception 'acceptance did not create one persistent chat thread';
  end if;
end;
$$;
reset role;

select set_config('cosign.test.friend_chat_thread', (
  select id::text from public.creator_friend_threads
  where connection_id = current_setting('cosign.test.friend_chat_connection')::uuid
), false);
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000051',false);
set role authenticated;
do $$
declare
  thread record;
  message_id uuid := 'd0000000-0000-0000-0000-000000000051';
  sent uuid;
begin
  select * into thread from public.get_creator_friend_thread(
    'c1000000-0000-0000-0000-000000000052');
  if thread.thread_id <> current_setting('cosign.test.friend_chat_thread')::uuid
      or thread.handle <> 'eli_creator' then
    raise exception 'accepted friend thread header is not scoped';
  end if;
  sent := public.send_creator_friend_message(thread.thread_id, message_id,
    '  Hey Eli, glad we connected.  ');
  if sent <> message_id
      or public.send_creator_friend_message(thread.thread_id, message_id,
        'Hey Eli, glad we connected.') <> message_id
      or (select count(*) from public.list_creator_friend_messages(thread.thread_id)) <> 1
      or (select body from public.list_creator_friend_messages(thread.thread_id))
        <> 'Hey Eli, glad we connected.' then
    raise exception 'friend message or exact retry failed';
  end if;
  begin
    perform public.send_creator_friend_message(thread.thread_id, message_id,
      'Changed retry body');
    raise exception 'message key accepted changed body';
  exception when unique_violation then
    if sqlerrm <> 'creator_friend_message_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.in_app_notifications notification
      where notification.source_kind = 'friend'
        and notification.source_message_id = 'd0000000-0000-0000-0000-000000000051'
        and notification.recipient_user_id = 'c0000000-0000-0000-0000-000000000052'
        and notification.event_type = 'creator_friend_message'
        and notification.recipient_role = 'creator'
        and notification.campaign_id is null and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.target_path =
          '/app/creator/community/friends/c1000000-0000-0000-0000-000000000051/messages') <> 1
      or exists (select 1 from public.in_app_notifications
        where target_path like '%Hey Eli%' or target_path like '%creator_friend_threads%') then
    raise exception 'friend message notification copied private content or wrong context';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000052',false);
set role authenticated;
do $$
declare
  thread_id uuid := current_setting('cosign.test.friend_chat_thread')::uuid;
  notification_id uuid;
begin
  if (select count(*) from public.list_creator_friend_messages(thread_id)) <> 1
      or (select body from public.list_creator_friend_messages(thread_id))
        <> 'Hey Eli, glad we connected.' then
    raise exception 'friend participant could not read durable message';
  end if;
  select notification.notification_id into notification_id
    from public.list_my_in_app_notifications_for_role('creator') notification
    where notification.source_message_id = 'd0000000-0000-0000-0000-000000000051'
      and notification.event_type = 'creator_friend_message';
  if notification_id is null
      or public.count_my_unread_in_app_notifications_for_role('creator') < 1
      or public.mark_my_in_app_notification_read(notification_id) is null then
    raise exception 'friend message notification was not private and actionable';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000053',false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_friend_messages(
      current_setting('cosign.test.friend_chat_thread')::uuid);
    raise exception 'unrelated Creator read friend messages';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_creator_friend_message(
      current_setting('cosign.test.friend_chat_thread')::uuid,
      'd0000000-0000-0000-0000-000000000053',
      'An unrelated Creator must not send into this thread'
    );
    raise exception 'unrelated Creator sent friend messages';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Removing a friendship closes access but preserves the thread for a later
-- accepted reconnection. Re-accepting restores the same history.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000051',false);
set role authenticated;
do $$
declare removed record;
begin
  select * into removed from public.transition_creator_friend_connection(
    current_setting('cosign.test.friend_chat_connection')::uuid,
    'remove', 2, 'a0000000-0000-0000-0000-000000000052');
  if removed.state <> 'removed' then raise exception 'friend removal failed'; end if;
  if (select count(*) from public.get_creator_friend_thread(
      'c1000000-0000-0000-0000-000000000052')) <> 0 then
    raise exception 'removed friend still opened a conversation';
  end if;
  begin
    perform * from public.list_creator_friend_messages(
      current_setting('cosign.test.friend_chat_thread')::uuid);
    raise exception 'removed friend read retained message history';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_creator_friend_message(
      current_setting('cosign.test.friend_chat_thread')::uuid,
      'd0000000-0000-0000-0000-000000000054',
      'A removed friend must not send a new message'
    );
    raise exception 'removed friend sent a new message';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  select * into removed from public.send_creator_friend_request(
    'c1000000-0000-0000-0000-000000000052',
    'a0000000-0000-0000-0000-000000000053');
  if removed.state <> 'pending' then raise exception 'reconnection request failed'; end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000052',false);
set role authenticated;
do $$
declare accepted record;
begin
  select * into accepted from public.transition_creator_friend_connection(
    current_setting('cosign.test.friend_chat_connection')::uuid,
    'accept', 4, 'a0000000-0000-0000-0000-000000000054');
  if accepted.state <> 'accepted'
      or (select count(*) from public.list_creator_friend_messages(
        current_setting('cosign.test.friend_chat_thread')::uuid)) <> 1 then
    raise exception 'reaccepted friendship lost its persistent message history';
  end if;
end;
$$;
reset role;

-- Idempotent retries are allowed at the send cap, while a new send is blocked.
insert into cosign_private.creator_friend_message_rate_events (
  actor_user_id, message_id, occurred_at
)
select 'c0000000-0000-0000-0000-000000000051',
  ('d1000000-0000-0000-0000-' || pg_catalog.lpad(n::text,12,'0'))::uuid, now()
from pg_catalog.generate_series(1,29) as series(n)
on conflict do nothing;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000051',false);
set role authenticated;
do $$
declare
  thread_id uuid := current_setting('cosign.test.friend_chat_thread')::uuid;
begin
  if public.send_creator_friend_message(thread_id,
      'd0000000-0000-0000-0000-000000000051',
      'Hey Eli, glad we connected.') <> 'd0000000-0000-0000-0000-000000000051' then
    raise exception 'exact retry was blocked by the rate cap';
  end if;
  begin
    perform public.send_creator_friend_message(thread_id,
      'd0000000-0000-0000-0000-000000000052','One more message');
    raise exception 'friend message rate limit was not enforced';
  exception when sqlstate '54000' then
    if sqlerrm <> 'creator_friend_message_rate_limited' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000052',false);
set role authenticated;
select public.block_creator('c1000000-0000-0000-0000-000000000051',
  'a0000000-0000-0000-0000-000000000055');
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
        where source_message_id = 'd0000000-0000-0000-0000-000000000051') <> 0 then
    raise exception 'blocking did not revoke the friend thread and notification';
  end if;
  begin
    perform * from public.list_creator_friend_messages(
      current_setting('cosign.test.friend_chat_thread')::uuid);
    raise exception 'blocked Creator retained message history access';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_creator_friend_message(
      current_setting('cosign.test.friend_chat_thread')::uuid,
      'd0000000-0000-0000-0000-000000000056',
      'The blocking Creator must not send a new message'
    );
    raise exception 'blocking Creator sent a new message';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000051',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_creator_friend_thread(
      'c1000000-0000-0000-0000-000000000052')) <> 0 then
    raise exception 'blocked Creator retained friend thread access';
  end if;
  begin
    perform * from public.list_creator_friend_messages(
      current_setting('cosign.test.friend_chat_thread')::uuid);
    raise exception 'blocked Creator read friend history';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_creator_friend_message(
      current_setting('cosign.test.friend_chat_thread')::uuid,
      'd0000000-0000-0000-0000-000000000055',
      'The blocked side must not send a new message'
    );
    raise exception 'blocked Creator sent a new message';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'creator_friend_private_messages PASS' as result;

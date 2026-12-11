begin;

insert into auth.users (id) values
  ('7f950000-0000-4000-8000-000000000001'),
  ('7f950000-0000-4000-8000-000000000002'),
  ('7f950000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'friend_notice_' || right(id::text, 1),
  'Disposable Notice Creator ' || right(id::text, 1), id, now()
from auth.users where id::text like '7f950000-0000-4000-8000-00000000000%';
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'friend_notice_%';

do $$
declare
  v_sender constant uuid := '7f950000-0000-4000-8000-000000000001';
  v_recipient constant uuid := '7f950000-0000-4000-8000-000000000002';
  v_outsider constant uuid := '7f950000-0000-4000-8000-000000000003';
  v_old_message constant uuid := '7f950000-0000-4000-8001-000000000001';
  v_old_body constant text := 'Disposable older message linked from a Friend notification.';
  v_sender_profile uuid;
  v_recipient_profile uuid;
  v_connection uuid;
  v_thread uuid;
  v_notice uuid;
  v_newer_notice uuid;
  v_newer_message uuid;
  v_other_actor uuid;
  v_request_version integer;
  v_record record;
begin
  if has_function_privilege('anon', 'public.get_my_creator_friend_message_notice(uuid,uuid,uuid)', 'execute') then
    raise exception 'anonymous actors can open Friend notifications';
  end if;
  select id into strict v_sender_profile from public.profiles where owner_user_id = v_sender;
  select id into strict v_recipient_profile from public.profiles where owner_user_id = v_recipient;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  select connection_id into strict v_connection
    from public.send_creator_friend_request(v_recipient_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.transition_creator_friend_connection(v_connection, 'accept', 1, gen_random_uuid());
  select thread_id into strict v_thread from public.get_creator_friend_thread(v_sender_profile);
  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  perform public.send_creator_friend_message(v_thread, v_old_message, v_old_body);
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  select notification_id into strict v_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_old_message and event_type = 'creator_friend_message';

  -- The first message has the lowest ID. The later messages fall above it
  -- even when default send timestamps share this transaction's timestamp.
  for i in 1..16 loop
    perform set_config('request.jwt.claim.sub', v_recipient::text, true);
    perform public.send_creator_friend_message(v_thread,
      ('7f960000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'Recipient reply ' || i);
    perform set_config('request.jwt.claim.sub', v_sender::text, true);
    v_newer_message := ('7f970000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid;
    perform public.send_creator_friend_message(v_thread, v_newer_message, 'Sender reply ' || i);
  end loop;

  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  if exists (select 1 from public.list_creator_friend_messages(v_thread, null, null, 30)
      where message_id = v_old_message) then
    raise exception 'the notice fixture did not move the original message off page one';
  end if;
  select * into strict v_record
    from public.get_my_creator_friend_message_notice(v_notice, v_sender_profile, v_old_message);
  if v_record.message_id <> v_old_message or v_record.profile_id <> v_sender_profile
      or v_record.body <> v_old_body or v_record.sender_display_name <> 'Disposable Notice Creator 1' then
    raise exception 'the recipient received the wrong message or sender';
  end if;
  select notification_id into strict v_newer_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_newer_message and event_type = 'creator_friend_message';
  if exists (select 1 from public.get_my_creator_friend_message_notice(v_newer_notice, v_sender_profile, v_old_message))
      or exists (select 1 from public.get_my_creator_friend_message_notice(v_notice, v_sender_profile, v_newer_message))
      or exists (select 1 from public.get_my_creator_friend_message_notice(v_notice, v_recipient_profile, v_old_message)) then
    raise exception 'the recipient could substitute a notice, message, or profile';
  end if;
  foreach v_other_actor in array ARRAY[v_sender, v_outsider] loop
    perform set_config('request.jwt.claim.sub', v_other_actor::text, true);
    if exists (select 1 from public.get_my_creator_friend_message_notice(
      v_notice, v_sender_profile, v_old_message
    )) then
      raise exception 'the message sender or an unrelated Creator could open the recipient notice';
    end if;
  end loop;

  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.transition_creator_friend_connection(v_connection, 'remove', 2, gen_random_uuid());
  if exists (select 1 from public.get_my_creator_friend_message_notice(v_notice, v_sender_profile, v_old_message)) then
    raise exception 'the notice continued to expose the message after friendship removal';
  end if;

  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  select version into strict v_request_version
    from public.send_creator_friend_request(v_recipient_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.transition_creator_friend_connection(v_connection, 'accept', v_request_version, gen_random_uuid());
  if not exists (select 1 from public.get_my_creator_friend_message_notice(v_notice, v_sender_profile, v_old_message)) then
    raise exception 'the recipient could not reopen the old notice after the friendship was restored';
  end if;

  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  perform public.block_creator(v_recipient_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  if exists (select 1 from public.get_my_creator_friend_message_notice(v_notice, v_sender_profile, v_old_message)) then
    raise exception 'the notice continued to expose the message after the sender blocked the recipient';
  end if;
end;
$$;

rollback;
select 'creator_friend_message_notice PASS' as result;

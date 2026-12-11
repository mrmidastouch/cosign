begin;

insert into auth.users (id) values
  ('7f920000-0000-4000-8000-000000000001'),
  ('7f920000-0000-4000-8000-000000000002'),
  ('7f920000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'friend_receipt_' || right(id::text, 1),
  'Disposable Friend ' || right(id::text, 1), id, now()
from auth.users where id::text like '7f920000-0000-4000-8000-00000000000%';
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'friend_receipt_%';

do $$
declare
  v_sender uuid := '7f920000-0000-4000-8000-000000000001';
  v_recipient uuid := '7f920000-0000-4000-8000-000000000002';
  v_unrelated uuid := '7f920000-0000-4000-8000-000000000003';
  v_sender_profile uuid;
  v_recipient_profile uuid;
  v_unrelated_profile uuid;
  v_friendship uuid;
  v_thread uuid;
  v_message uuid := '7f920000-0000-4000-8001-000000000001';
  v_body text := 'Disposable private message awaiting confirmation.';
  v_message_count integer;
  v_audit_count integer;
begin
  if has_function_privilege('anon',
      'public.get_my_creator_friend_message_receipt(uuid,uuid,uuid,text)', 'execute') then
    raise exception 'anonymous actors can call the friend receipt';
  end if;
  select id into strict v_sender_profile from public.profiles where owner_user_id = v_sender;
  select id into strict v_recipient_profile from public.profiles where owner_user_id = v_recipient;
  select id into strict v_unrelated_profile from public.profiles where owner_user_id = v_unrelated;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  select connection_id into strict v_friendship
    from public.send_creator_friend_request(v_recipient_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.transition_creator_friend_connection(v_friendship, 'accept', 1, gen_random_uuid());
  select thread_id into strict v_thread from public.get_creator_friend_thread(v_sender_profile);
  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  perform public.send_creator_friend_message(v_thread, v_message, '  ' || v_body || '  ');
  -- Give the first request a lower ID so it sorts behind every reply even
  -- when the sends share a transaction timestamp.
  for i in 1..16 loop
    perform set_config('request.jwt.claim.sub', v_sender::text, true);
    perform public.send_creator_friend_message(v_thread,
      ('7f930000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'Sender reply ' || i);
    perform set_config('request.jwt.claim.sub', v_recipient::text, true);
    perform public.send_creator_friend_message(v_thread,
      ('7f940000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'Recipient reply ' || i);
  end loop;
  if public.get_my_creator_friend_message_receipt(v_sender_profile, v_thread, v_message, v_body) then
    raise exception 'recipient obtained the sender receipt';
  end if;

  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  if exists (select 1 from public.list_creator_friend_messages(v_thread, null, null, 30)
      where message_id = v_message)
      or not public.get_my_creator_friend_message_receipt(v_recipient_profile, v_thread, v_message, v_body)
      or public.get_my_creator_friend_message_receipt(v_recipient_profile, v_thread, v_message, v_body || ' changed')
      or public.get_my_creator_friend_message_receipt(v_recipient_profile, v_thread, gen_random_uuid(), v_body) then
    raise exception 'receipt did not recover only the exact send beyond the latest 30 messages';
  end if;
  begin
    perform public.get_my_creator_friend_message_receipt(v_unrelated_profile, v_thread, v_message, v_body);
    raise exception 'receipt accepted the wrong profile';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_my_creator_friend_message_receipt(v_recipient_profile, gen_random_uuid(), v_message, v_body);
    raise exception 'receipt accepted the wrong thread';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_unrelated::text, true);
  begin
    perform public.get_my_creator_friend_message_receipt(v_recipient_profile, v_thread, v_message, v_body);
    raise exception 'unrelated Creator could confirm a private send';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.block_creator(v_sender_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_sender::text, true);
  begin
    perform public.get_my_creator_friend_message_receipt(v_recipient_profile, v_thread, v_message, v_body);
    raise exception 'a block left the old receipt accessible';
  exception when insufficient_privilege then null;
  end;

  reset role;
  select count(*) into v_message_count from public.creator_friend_messages where id = v_message;
  select count(*) into v_audit_count from public.audit_events
    where request_id = v_message and action = 'creator_friend_message_sent';
  if v_message_count <> 1 or v_audit_count <> 1 then
    raise exception 'receipt checks changed the original send or its audit records';
  end if;
end;
$$;

rollback;
select 'creator_friend_message_receipt PASS' as result;

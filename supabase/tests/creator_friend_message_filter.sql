-- Independent Friend fixture and synthetic phrases. Roll all state back.
begin;

select pg_catalog.set_config('request.jwt.claim.sub', '', true);
select pg_catalog.set_config('request.jwt.claim.role', '', true);
select pg_catalog.set_config('request.jwt.claims', '', true);

do $$
declare
  v_role text;
  v_privilege text;
begin
  if exists (select 1 from cosign_private.creator_friend_message_filter_rules) then
    raise exception 'Friend message filter ships with an unapproved rule';
  end if;
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_privilege in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE'] loop
      if has_table_privilege(v_role, 'cosign_private.creator_friend_message_filter_rules', v_privilege) then
        raise exception 'A client role can access the private Friend filter rules';
      end if;
    end loop;
  end loop;
  if not exists (select 1 from pg_catalog.pg_class
      where oid = 'cosign_private.creator_friend_message_filter_rules'::regclass and relrowsecurity) then
    raise exception 'Friend message filter rules lack RLS';
  end if;
end;
$$;

insert into auth.users (id) values
  ('7f9d0000-0000-4000-8000-000000000001'),
  ('7f9d0000-0000-4000-8000-000000000002'),
  ('7f9d0000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select pg_catalog.gen_random_uuid(), 'creator', 'friend_filter_fixture_' || right(id::text, 1),
  'Filter Fixture Creator ' || right(id::text, 1), id, pg_catalog.now()
from auth.users where id in (
  '7f9d0000-0000-4000-8000-000000000001',
  '7f9d0000-0000-4000-8000-000000000002',
  '7f9d0000-0000-4000-8000-000000000003'
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles
where handle in ('friend_filter_fixture_1', 'friend_filter_fixture_2', 'friend_filter_fixture_3');

do $$
declare
  v_sender constant uuid := '7f9d0000-0000-4000-8000-000000000001';
  v_recipient constant uuid := '7f9d0000-0000-4000-8000-000000000002';
  v_recipient_profile uuid;
  v_connection uuid;
  v_thread uuid;
  v_message constant uuid := '7f9d0000-0000-4000-8000-000000000101';
begin
  select id into strict v_recipient_profile from public.profiles where owner_user_id = v_recipient;
  perform pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_sender::text, true);
  select connection_id into strict v_connection
    from public.send_creator_friend_request(v_recipient_profile, pg_catalog.gen_random_uuid());
  perform pg_catalog.set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.transition_creator_friend_connection(v_connection, 'accept', 1, pg_catalog.gen_random_uuid());
  perform pg_catalog.set_config('request.jwt.claim.sub', v_sender::text, true);
  select thread_id into strict v_thread from public.get_creator_friend_thread(v_recipient_profile);
  if public.send_creator_friend_message(v_thread, v_message, 'Earlier Friend fixture wording.') is distinct from v_message then
    raise exception 'Initial Friend message did not get an exact send receipt';
  end if;
  perform pg_catalog.set_config('cosign.test.friend_filter_thread', v_thread::text, true);
  reset role;
end;
$$;

insert into cosign_private.creator_friend_message_filter_rules (phrase, approval_reference) values
  ('earlier friend fixture wording', 'disposable fixture'), ('qa sample words', 'disposable fixture');
insert into cosign_private.creator_circle_message_filter_rules (phrase, approval_reference)
values ('separate circle fixture', 'disposable fixture');
insert into cosign_private.creator_friend_message_rate_events (actor_user_id, message_id, occurred_at) values (
  '7f9d0000-0000-4000-8000-000000000001', '7f9d0000-0000-4000-8000-000000000199',
  pg_catalog.now() - interval '2 minutes'
);

set local role authenticated;
do $$
declare
  v_thread constant uuid := current_setting('cosign.test.friend_filter_thread')::uuid;
  v_original constant uuid := '7f9d0000-0000-4000-8000-000000000101';
  v_filtered constant uuid := '7f9d0000-0000-4000-8000-000000000102';
  v_filtered_body constant text := 'One ＱＡ---ＳＡＭＰＬＥ WORDS for this fixture.';
begin
  if public.send_creator_friend_message(v_thread, v_original, '  Earlier Friend fixture wording.  ')
      is distinct from v_original then
    raise exception 'Adding a filter rule invalidated a prior exact Friend send';
  end if;
  begin
    perform public.send_creator_friend_message(v_thread, v_original, v_filtered_body);
    raise exception 'An altered message reused an existing Friend send ID';
  exception when unique_violation then
    if sqlerrm <> 'creator_friend_message_request_conflict' then raise; end if;
  end;
  begin
    perform public.send_creator_friend_message(v_thread, v_filtered, v_filtered_body);
    raise exception 'A normalized blocked phrase was posted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_friend_message_filtered' then raise; end if;
  end;
  perform pg_catalog.set_config('request.jwt.claim.sub', '7f9d0000-0000-4000-8000-000000000003', true);
  begin
    perform public.send_creator_friend_message(v_thread, v_filtered, v_filtered_body);
    raise exception 'An unrelated Creator sent to a private Friend thread';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if not exists (select 1 from cosign_private.creator_friend_message_rate_events
      where message_id = '7f9d0000-0000-4000-8000-000000000199') then
    raise exception 'Rejected Friend send changed prior rate-limit state';
  end if;
end;
$$;

do $$
declare
  v_thread constant uuid := current_setting('cosign.test.friend_filter_thread')::uuid;
  v_sender constant uuid := '7f9d0000-0000-4000-8000-000000000001';
  v_recipient constant uuid := '7f9d0000-0000-4000-8000-000000000002';
  v_allowed constant uuid := '7f9d0000-0000-4000-8000-000000000103';
  v_sender_profile uuid;
begin
  select id into strict v_sender_profile from public.profiles where owner_user_id = v_sender;
  set local role authenticated;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_sender::text, true);
  if public.send_creator_friend_message(
      v_thread, v_allowed, 'QA sample wordsmiths and a separate Circle fixture.'
    ) is distinct from v_allowed then
    raise exception 'Friend filter matched an incomplete phrase or incorrectly applied Circle rules';
  end if;
  perform pg_catalog.set_config('request.jwt.claim.sub', v_recipient::text, true);
  perform public.block_creator(v_sender_profile, pg_catalog.gen_random_uuid());
  perform pg_catalog.set_config('request.jwt.claim.sub', v_sender::text, true);
  begin
    perform public.send_creator_friend_message(
      v_thread, '7f9d0000-0000-4000-8000-000000000104', 'QA sample words.'
    );
    raise exception 'A block left the send path open';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_thread_unavailable' then raise; end if;
  end;
  reset role;
end;
$$;

do $$
declare
  v_thread constant uuid := current_setting('cosign.test.friend_filter_thread')::uuid;
  v_original constant uuid := '7f9d0000-0000-4000-8000-000000000101';
  v_allowed constant uuid := '7f9d0000-0000-4000-8000-000000000103';
  v_rejected constant uuid[] := array[
    '7f9d0000-0000-4000-8000-000000000102'::uuid, '7f9d0000-0000-4000-8000-000000000104'::uuid
  ];
  v_message uuid;
begin
  if (select count(*) from public.creator_friend_messages where thread_id = v_thread) <> 2
      or exists (select 1 from public.creator_friend_messages where id = any(v_rejected))
      or exists (select 1 from cosign_private.creator_friend_message_rate_events where message_id = any(v_rejected))
      or exists (select 1 from public.audit_events where request_id = any(v_rejected))
      or exists (select 1 from cosign_private.creator_friend_message_notification_outbox where message_id = any(v_rejected))
      or exists (select 1 from public.in_app_notifications where source_kind = 'friend' and source_message_id = any(v_rejected)) then
    raise exception 'A denied Friend send affected messages, rate limits, audit, or delivery';
  end if;
  foreach v_message in array array[v_original, v_allowed] loop
    if (select count(*) from cosign_private.creator_friend_message_rate_events where message_id = v_message) <> 1
        or (select count(*) from public.audit_events where action = 'creator_friend_message_sent' and request_id = v_message) <> 1
        or (select count(*) from cosign_private.creator_friend_message_notification_outbox where message_id = v_message) <> 1
        or (select count(*) from public.in_app_notifications where source_kind = 'friend' and source_message_id = v_message) <> 1 then
      raise exception 'Accepted and replayed Friend sends must have one rate event, audit, outbox entry, and notice';
    end if;
  end loop;
end;
$$;

rollback;
select 'PASS Creator Friend message filtering, exact replay, privacy, and delivery isolation' as result;

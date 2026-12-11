-- Disposable notification routing checks using real Creator friend actions.
begin;

insert into auth.users (id) values
  ('fae10000-0000-4000-8000-000000000001'),
  ('fae10000-0000-4000-8000-000000000002'),
  ('fae10000-0000-4000-8000-000000000003'),
  ('fae10000-0000-4000-8000-000000000004');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('fae20000-0000-4000-8000-000000000001','creator','friend_notice_fox','Notice Fox','fae10000-0000-4000-8000-000000000001',now()),
  ('fae20000-0000-4000-8000-000000000002','creator','friend_notice_robin','Notice Robin','fae10000-0000-4000-8000-000000000002',now()),
  ('fae20000-0000-4000-8000-000000000003','creator','friend_notice_wren','Notice Wren','fae10000-0000-4000-8000-000000000003',now()),
  ('fae20000-0000-4000-8000-000000000004','creator','friend_notice_finch','Notice Finch','fae10000-0000-4000-8000-000000000004',now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select profile.owner_user_id, profile.id, 'complete'
  from public.profiles profile
  where profile.id in ('fae20000-0000-4000-8000-000000000001','fae20000-0000-4000-8000-000000000002',
    'fae20000-0000-4000-8000-000000000003','fae20000-0000-4000-8000-000000000004');

set local role authenticated;
do $$
declare
  v_requester constant uuid := 'fae10000-0000-4000-8000-000000000001';
  v_recipient constant uuid := 'fae10000-0000-4000-8000-000000000002';
  v_requester_profile constant uuid := 'fae20000-0000-4000-8000-000000000001';
  v_recipient_profile constant uuid := 'fae20000-0000-4000-8000-000000000002';
  v_original_event uuid := gen_random_uuid();
  v_accept_event uuid := gen_random_uuid();
  v_reapply_event uuid := gen_random_uuid();
  v_reaccept_event uuid := gen_random_uuid();
  v_other_event constant uuid := 'fae30000-0000-4000-8000-000000000001';
  v_connection uuid;
  v_other_connection uuid;
  v_action record;
  v_notice record;
  v_listed record;
begin
  if has_function_privilege('anon','public.get_my_creator_friend_notice_connection(uuid,uuid)','execute') then
    raise exception 'anonymous callers can invoke the Creator friend notice lookup';
  end if;
  perform set_config('request.jwt.claim.sub',v_requester::text,true);
  select * into strict v_action from public.send_creator_friend_request(v_recipient_profile,v_original_event);
  v_connection := v_action.connection_id;
  if v_action.state is distinct from 'pending' or v_action.version is distinct from 1 then
    raise exception 'the first friend request did not create pending version one';
  end if;
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_original_event,v_connection)) then
    raise exception 'the outgoing Creator opened the incoming recipient notice';
  end if;

  perform set_config('request.jwt.claim.sub','fae10000-0000-4000-8000-000000000003',true);
  select connection_id into strict v_other_connection from public.send_creator_friend_request(v_recipient_profile,v_other_event);
  perform set_config('request.jwt.claim.sub',v_recipient::text,true);
  select * into strict v_notice from public.get_my_creator_friend_notice_connection(v_original_event,v_connection);
  select * into strict v_listed from public.list_my_creator_friend_connections('incoming') row
    where row.connection_id = v_connection;
  if v_notice is distinct from v_listed or v_notice.version is distinct from 1
    or v_notice.state is distinct from 'pending' or v_notice.direction is distinct from 'incoming'
    or v_notice.profile_id is distinct from v_requester_profile then
    raise exception 'the original notice did not resolve the exact incoming Creator record';
  end if;
  if not exists (select 1 from public.get_my_creator_friend_notice_connection(v_other_event,v_other_connection)
      where profile_id = 'fae20000-0000-4000-8000-000000000003' and version = 1)
    or exists (select 1 from public.get_my_creator_friend_notice_connection(v_original_event,v_other_connection))
    or exists (select 1 from public.get_my_creator_friend_notice_connection(v_other_event,v_connection))
    or exists (select 1 from public.get_my_creator_friend_notice_connection(gen_random_uuid(),v_connection)) then
    raise exception 'an unrelated event or connection resolved a pending Creator notice';
  end if;

  perform * from public.transition_creator_friend_connection(v_connection,'accept',1,v_accept_event);
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_original_event,v_connection))
    or exists (select 1 from public.get_my_creator_friend_notice_connection(v_accept_event,v_connection)) then
    raise exception 'the accepted request left a live incoming notice or exposed the other recipient''s acceptance';
  end if;
  perform set_config('request.jwt.claim.sub',v_requester::text,true);
  select * into strict v_notice from public.get_my_creator_friend_notice_connection(v_accept_event,v_connection);
  select * into strict v_listed from public.list_my_creator_friend_connections('friends') row
    where row.connection_id = v_connection;
  if v_notice is distinct from v_listed or v_notice.version is distinct from 2
    or v_notice.state is distinct from 'accepted' or v_notice.direction is distinct from 'friends'
    or v_notice.profile_id is distinct from v_recipient_profile then
    raise exception 'the first acceptance notice did not resolve the exact accepted Creator record';
  end if;

  perform * from public.transition_creator_friend_connection(v_connection,'remove',2,gen_random_uuid());
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_accept_event,v_connection)) then
    raise exception 'the acceptance notice still resolved a removed connection';
  end if;
  select * into strict v_action from public.send_creator_friend_request(v_recipient_profile,v_reapply_event);
  if v_action.connection_id is distinct from v_connection or v_action.version is distinct from 4
    or v_action.state is distinct from 'pending' then
    raise exception 'reapplying did not create a newer pending version of the same connection';
  end if;
  perform set_config('request.jwt.claim.sub',v_recipient::text,true);
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_original_event,v_connection))
    or not exists (select 1 from public.get_my_creator_friend_notice_connection(v_reapply_event,v_connection)
      where state = 'pending' and direction = 'incoming' and version = 4 and profile_id = v_requester_profile) then
    raise exception 'reapplication left a stale notice live or failed to resolve its new pending version';
  end if;

  perform * from public.transition_creator_friend_connection(v_connection,'accept',4,v_reaccept_event);
  perform set_config('request.jwt.claim.sub',v_requester::text,true);
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_accept_event,v_connection))
    or not exists (select 1 from public.get_my_creator_friend_notice_connection(v_reaccept_event,v_connection)
      where state = 'accepted' and direction = 'friends' and version = 5 and profile_id = v_recipient_profile) then
    raise exception 'the old acceptance selected a replacement friendship or the latest notice failed to resolve';
  end if;
  perform set_config('request.jwt.claim.sub',v_recipient::text,true);
  if public.block_creator(v_requester_profile,gen_random_uuid()) is distinct from true then
    raise exception 'the recipient could not block the requester';
  end if;
  perform set_config('request.jwt.claim.sub',v_requester::text,true);
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_reaccept_event,v_connection)) then
    raise exception 'the last acceptance notice survived a real block';
  end if;
end;
$$;
select 'web_creator_friend_notice_connection_lifecycle PASS' as result;

do $$
declare
  v_event constant uuid := 'fae30000-0000-4000-8000-000000000001';
  v_wren_profile constant uuid := 'fae20000-0000-4000-8000-000000000003';
  v_recipient_profile constant uuid := 'fae20000-0000-4000-8000-000000000002';
  v_wren_connection uuid;
  v_finch_connection uuid;
begin
  -- Client request IDs are unique per actor. The notification belongs to the
  -- first action even when a second actor uses the same client request ID.
  perform set_config('request.jwt.claim.sub','fae10000-0000-4000-8000-000000000004',true);
  select connection_id into strict v_finch_connection from public.send_creator_friend_request(v_recipient_profile,v_event);
  perform set_config('request.jwt.claim.sub','fae10000-0000-4000-8000-000000000002',true);
  select connection_id into strict v_wren_connection from public.list_my_creator_friend_connections('incoming')
    where profile_id = v_wren_profile;
  if not exists (select 1 from public.get_my_creator_friend_notice_connection(v_event,v_wren_connection)
      where profile_id = v_wren_profile and version = 1) then
    raise exception 'the persisted notice did not resolve the connection named in its original target';
  end if;
  if exists (select 1 from public.get_my_creator_friend_notice_connection(v_event,v_finch_connection)) then
    raise exception 'a reused actor-scoped event ID allowed substitution of a different connection';
  end if;
end;
$$;
rollback;
select 'web_creator_friend_notice_connection_exact_target PASS' as result;

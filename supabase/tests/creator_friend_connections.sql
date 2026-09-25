-- Run after migrations through 20260926050000 in an empty local database.
insert into auth.users (id) values
 ('c0000000-0000-0000-0000-000000000041'),
 ('c0000000-0000-0000-0000-000000000042'),
 ('c0000000-0000-0000-0000-000000000043'),
 ('c0000000-0000-0000-0000-000000000044');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('c1000000-0000-0000-0000-000000000041','creator','alice_creator','Alice','c0000000-0000-0000-0000-000000000041',now()),
 ('c1000000-0000-0000-0000-000000000042','creator','bea_creator','Bea','c0000000-0000-0000-0000-000000000042',now()),
 ('c1000000-0000-0000-0000-000000000043','creator','carol_creator','Carol','c0000000-0000-0000-0000-000000000043',now()),
 ('c1000000-0000-0000-0000-000000000044','brand','brand_handle','Brand','c0000000-0000-0000-0000-000000000044',now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
 ('c0000000-0000-0000-0000-000000000041','c1000000-0000-0000-0000-000000000041','complete'),
 ('c0000000-0000-0000-0000-000000000042','c1000000-0000-0000-0000-000000000042','complete'),
 ('c0000000-0000-0000-0000-000000000043','c1000000-0000-0000-0000-000000000043','complete');

do $$
begin
 if has_function_privilege('anon','public.search_creators_for_friends(text)','execute')
  or not has_function_privilege('authenticated','public.search_creators_for_friends(text)','execute')
  or has_table_privilege('authenticated','public.creator_friend_connections','select')
  or has_table_privilege('authenticated','public.creator_friend_connections','insert')
  or has_table_privilege('authenticated','public.creator_friend_blocks','select')
  or has_table_privilege('authenticated','cosign_private.creator_safety_reports','select') then
  raise exception 'friend/community grants expose private state';
 end if;
 if not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_friend_connections'::regclass)
  or not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_friend_blocks'::regclass)
  or not (select relrowsecurity from pg_catalog.pg_class where oid='cosign_private.creator_safety_reports'::regclass) then
  raise exception 'friend/community RLS is not enabled';
 end if;
end;
$$;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare s record; sent record; retry record;
begin
 select * into s from public.search_creators_for_friends(' @BEA_CREATOR ');
 if s.profile_id <> 'c1000000-0000-0000-0000-000000000042' or s.friendship_state <> 'none'
  or (select count(*) from public.search_creators_for_friends('bea')) <> 0
  or (select count(*) from public.search_creators_for_friends('brand_handle')) <> 0
  or (select count(*) from public.search_creators_for_friends('alice_creator')) <> 0 then
  raise exception 'exact Creator handle search scope is incorrect';
 end if;
 select * into sent from public.send_creator_friend_request(
  'c1000000-0000-0000-0000-000000000042','a0000000-0000-0000-0000-000000000001');
 select * into retry from public.send_creator_friend_request(
  'c1000000-0000-0000-0000-000000000042','a0000000-0000-0000-0000-000000000001');
 if sent.state <> 'pending' or sent.version <> 1 or sent.connection_id <> retry.connection_id
  or (select count(*) from public.list_my_creator_friend_connections('sent')) <> 1 then
  raise exception 'send request or exact retry failed';
 end if;
 begin
  perform * from public.send_creator_friend_request(
   'c1000000-0000-0000-0000-000000000043','a0000000-0000-0000-0000-000000000001');
  raise exception 'request key accepted changed target';
 exception when unique_violation then
  if sqlerrm <> 'creator_friend_request_conflict' then raise; end if;
 end;
 perform pg_catalog.set_config('cosign.test.friend_connection',sent.connection_id::text,false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000044',false);
set role authenticated;
do $$
begin
 begin
  perform * from public.search_creators_for_friends('alice_creator');
  raise exception 'Brand account used Creator friend search';
 exception when insufficient_privilege then
  if sqlerrm <> 'creator_account_unavailable' then raise; end if;
 end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000042',false);
set role authenticated;
do $$
declare cid uuid := current_setting('cosign.test.friend_connection')::uuid; incoming record; accepted record; retry record;
begin
 select * into incoming from public.list_my_creator_friend_connections('incoming');
 if incoming.connection_id <> cid or incoming.handle <> 'alice_creator' or incoming.direction <> 'incoming' then
  raise exception 'incoming request leaked or omitted public Creator fields';
 end if;
 begin
  perform * from public.transition_creator_friend_connection(cid,'accept',99,
   'a0000000-0000-0000-0000-000000000002');
  raise exception 'stale friendship version accepted';
 exception when sqlstate 'P0001' then
  if sqlerrm <> 'creator_friend_state_conflict' then raise; end if;
 end;
 select * into accepted from public.transition_creator_friend_connection(cid,'accept',1,
  'a0000000-0000-0000-0000-000000000003');
 select * into retry from public.transition_creator_friend_connection(cid,'accept',1,
  'a0000000-0000-0000-0000-000000000003');
 if accepted.state <> 'accepted' or accepted.version <> 2 or retry.version <> 2
  or (select count(*) from public.list_my_creator_friend_connections('friends')) <> 1 then
  raise exception 'accept or exact retry failed';
 end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare s record; profile record; cid uuid := current_setting('cosign.test.friend_connection')::uuid;
begin
 select * into s from public.search_creators_for_friends('bea_creator');
 if s.friendship_state <> 'friends' or s.connection_id <> cid then raise exception 'accepted friend missing'; end if;
 select * into profile from public.get_creator_friend_profile('c1000000-0000-0000-0000-000000000042');
 if profile.friendship_state <> 'friends' or profile.display_name <> 'Bea'
  or profile.connection_id <> cid or profile.connection_version <> 2
  or profile.connection_direction <> 'friends' then
  raise exception 'friend profile did not return the scoped published profile';
 end if;
end;
$$;
do $$
begin
 if not public.block_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000005')
  or not public.block_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000005') then
  raise exception 'block or exact retry failed';
 end if;
end;
$$;
do $$
begin
 if (select count(*) from public.search_creators_for_friends('bea_creator')) <> 0
  or (select count(*) from public.list_my_creator_friend_connections('all')) <> 0
  or (select count(*) from public.get_creator_friend_profile('c1000000-0000-0000-0000-000000000042')) <> 0
  or (select count(*) from public.list_my_blocked_creators()) <> 1 then
  raise exception 'block did not hide the Creator and remove the friendship';
 end if;
 if not public.unblock_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000006') then
  raise exception 'unblock failed';
 end if;
end;
$$;
do $$
begin
 if not public.block_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000005')
  or not public.block_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000011')
  or not public.unblock_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000006')
  or not public.unblock_creator('c1000000-0000-0000-0000-000000000042',
   'a0000000-0000-0000-0000-000000000012') then
  raise exception 'block/unblock retries did not return their original confirmed result';
 end if;
end;
$$;
do $$
declare report_id uuid; retry_id uuid;
begin
 if (select friendship_state from public.search_creators_for_friends('bea_creator')) <> 'none'
  or (select count(*) from public.list_my_blocked_creators()) <> 0 then
  raise exception 'unblock restored friendship or retained block';
 end if;
 report_id := public.report_creator('c1000000-0000-0000-0000-000000000042',
  'harassment','Repeated unwanted messages','a0000000-0000-0000-0000-000000000007');
 retry_id := public.report_creator('c1000000-0000-0000-0000-000000000042',
  'harassment','Repeated unwanted messages','a0000000-0000-0000-0000-000000000007');
 if report_id is null or retry_id <> report_id then raise exception 'report retry duplicated or lost report'; end if;
 begin
  perform public.report_creator('c1000000-0000-0000-0000-000000000042',
   'spam','Changed report','a0000000-0000-0000-0000-000000000007');
  raise exception 'report key accepted changed payload';
 exception when unique_violation then
  if sqlerrm <> 'creator_friend_request_conflict' then raise; end if;
 end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000043',false);
set role authenticated;
do $$
declare sent record; canceled record;
begin
 select * into sent from public.send_creator_friend_request(
  'c1000000-0000-0000-0000-000000000041','a0000000-0000-0000-0000-000000000008');
 select * into canceled from public.transition_creator_friend_connection(
  sent.connection_id,'cancel',sent.version,'a0000000-0000-0000-0000-000000000009');
 if canceled.state <> 'canceled' or canceled.version <> sent.version + 1
  or (select count(*) from public.list_my_creator_friend_connections('sent')) <> 0 then
  raise exception 'sender cancellation failed';
 end if;
end;
$$;
reset role;

insert into cosign_private.creator_friend_request_events(actor_user_id,request_id,target_user_id,occurred_at)
select 'c0000000-0000-0000-0000-000000000043',
 ('b0000000-0000-0000-0000-' || pg_catalog.lpad(n::text,12,'0'))::uuid,
 'c0000000-0000-0000-0000-000000000041',now()
from pg_catalog.generate_series(1,20) as series(n)
on conflict do nothing;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000043',false);
set role authenticated;
do $$
begin
 begin
  perform * from public.send_creator_friend_request(
   'c1000000-0000-0000-0000-000000000042','a0000000-0000-0000-0000-000000000010');
  raise exception 'friend request limit was not enforced';
 exception when sqlstate '54000' then
  if sqlerrm <> 'creator_friend_request_rate_limited' then raise; end if;
 end;
 begin
  perform * from public.list_my_creator_friend_connections('invalid');
  raise exception 'invalid friend page accepted';
 exception when invalid_parameter_value then
  if sqlerrm <> 'invalid_creator_friend_page' then raise; end if;
 end;
 begin
  perform * from public.list_my_blocked_creators(501);
  raise exception 'oversized block page accepted';
 exception when invalid_parameter_value then
  if sqlerrm <> 'invalid_creator_block_page' then raise; end if;
 end;
end;
$$;
reset role;

do $$
begin
 if (select count(*) from public.audit_events where subject_type='creator_friend_connection'
  and subject_id=current_setting('cosign.test.friend_connection')::uuid
  and action in ('creator_friend_requested','creator_friend_accept')) <> 2
  or (select count(*) from public.audit_events where action='creator_user_reported'
   and details ? 'details') <> 0
  or (select count(*) from cosign_private.creator_safety_reports
   where reporter_user_id='c0000000-0000-0000-0000-000000000041'
    and category='harassment' and details='Repeated unwanted messages') <> 1 then
  raise exception 'friend audit or private report checks failed';
 end if;
end;
$$;

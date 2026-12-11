-- Run after 20261102000200_creator_circle_join_approval.sql on the disposable
-- migration database. Uses only synthetic Creator accounts and in-app notices.
begin;

insert into auth.users (id) values
  ('f0000000-0000-4000-8000-000000000057'),
  ('f0000000-0000-4000-8000-000000000058'),
  ('f0000000-0000-4000-8000-000000000059');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f1000000-0000-4000-8000-000000000057','creator','circle_requester','Circle Requester','f0000000-0000-4000-8000-000000000057'),
  ('f1000000-0000-4000-8000-000000000058','creator','circle_top_rank','Circle Top Rank','f0000000-0000-4000-8000-000000000058'),
  ('f1000000-0000-4000-8000-000000000059','creator','circle_manager','Circle Manager','f0000000-0000-4000-8000-000000000059');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f0000000-0000-4000-8000-000000000057','f1000000-0000-4000-8000-000000000057','complete'),
  ('f0000000-0000-4000-8000-000000000058','f1000000-0000-4000-8000-000000000058','complete'),
  ('f0000000-0000-4000-8000-000000000059','f1000000-0000-4000-8000-000000000059','complete');
insert into cosign_private.creator_credit_ledger_entries
  (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code) values
  ('f2000000-0000-4000-8000-000000000057','f0000000-0000-4000-8000-000000000057','award','creator_profile_completed','f3000000-0000-4000-8000-000000000057',2500,'test_circle_rank'),
  ('f2000000-0000-4000-8000-000000000058','f0000000-0000-4000-8000-000000000058','award','creator_profile_completed','f3000000-0000-4000-8000-000000000058',3500,'test_circle_rank'),
  ('f2000000-0000-4000-8000-000000000059','f0000000-0000-4000-8000-000000000059','award','creator_profile_completed','f3000000-0000-4000-8000-000000000059',3500,'test_circle_rank');
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code) values
  ('f2000000-0000-4000-8000-000000000057','posted','test_circle_rank'),
  ('f2000000-0000-4000-8000-000000000058','posted','test_circle_rank'),
  ('f2000000-0000-4000-8000-000000000059','posted','test_circle_rank');

-- Create a deterministic owner fixture through the same RPC used by the app.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
set local role authenticated;
do $$
declare circle_id uuid;
begin
  circle_id := public.create_creator_circle(
    'Shop Creators','shop',null,'Synthetic public Circle for join-request acceptance.','public','members',
    'f4000000-0000-4000-8000-000000000063');
  perform pg_catalog.set_config('cosign.test.circle_public',circle_id::text,true);
end;
$$;
reset role;

do $$
begin
  if not has_function_privilege('authenticated','public.list_creator_circle_join_requests(uuid,integer)','execute')
      or not has_function_privilege('authenticated','public.respond_to_creator_circle_join_request(uuid,uuid,text,uuid)','execute')
      or not has_function_privilege('authenticated','public.search_creator_circles(text,integer)','execute')
      or has_function_privilege('anon','public.list_creator_circle_join_requests(uuid,integer)','execute')
      or has_function_privilege('anon','public.respond_to_creator_circle_join_request(uuid,uuid,text,uuid)','execute')
      or has_function_privilege('anon','public.search_creator_circles(text,integer)','execute') then
    raise exception 'Circle join-review RPC grants are not scoped to signed-in Creators';
  end if;
end;
$$;

-- A 50%-rank Creator cannot create a private Circle; Featured rank can.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
set local role authenticated;
do $$
declare access_row record; result_row record; listing record;
begin
  select * into access_row from public.get_my_creator_circle_access();
  if not access_row.create_unlocked or access_row.private_create_unlocked then
    raise exception 'private-Circle creation eligibility did not follow the top-rank gate';
  end if;
  begin
    perform public.create_creator_circle(
      'Unranked private Circle','ugc',null,'Synthetic private Circle attempt.','private','managers_only',
      'f4000000-0000-4000-8000-000000000057');
    raise exception 'non-top-rank Creator created a private Circle';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_private_creation_locked' then raise; end if;
  end;
  select * into result_row from public.join_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f4000000-0000-4000-8000-000000000058');
  if result_row.membership_state <> 'requested' or result_row.membership_version <> 1 then
    raise exception 'public Circle join directly granted membership';
  end if;
  select * into result_row from public.join_creator_circle(
    result_row.circle_id, 'f4000000-0000-4000-8000-000000000058');
  if result_row.membership_state <> 'requested' or result_row.membership_version <> 1 then
    raise exception 'exact join retry changed its result';
  end if;
  if not exists (select 1 from public.list_my_creator_circles() circle
      where circle.my_state = 'requested' and not circle.can_join) then
    raise exception 'pending request was not reflected in the Creator directory';
  end if;
  select * into listing from public.list_my_creator_circles()
    where circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.member_count <> 1 or listing.my_state <> 'requested' then
    raise exception 'join request changed active membership count or state';
  end if;
  if not exists (select 1 from public.search_creator_circles('sHoP', 50) circle
      where circle.name = 'Shop Creators' and circle.my_state = 'requested') then
    raise exception 'public Circle name search failed or ignored pending state';
  end if;
end;
$$;
reset role;

-- A Creator who is not an owner or moderator cannot decide another Creator's
-- pending request, even when that Creator has rank to join the Circle.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.respond_to_creator_circle_join_request(
      current_setting('cosign.test.circle_public')::uuid,
      'f1000000-0000-4000-8000-000000000057', 'approve',
      'f4000000-0000-4000-8000-000000000064');
    raise exception 'non-manager approved a Circle join request';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_join_request_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
do $$
begin
  if not exists (select 1 from public.creator_circle_memberships membership
      where membership.circle_id = current_setting('cosign.test.circle_public')::uuid
        and membership.user_id = 'f0000000-0000-4000-8000-000000000057'
        and membership.state = 'requested' and membership.version = 1)
      or (select count(*) from public.creator_circle_memberships membership
        where membership.circle_id = current_setting('cosign.test.circle_public')::uuid
          and membership.state = 'member') <> 1 then
    raise exception 'unauthorized decision changed Circle membership state or count';
  end if;
end;
$$;

do $$
begin
  if exists (select 1 from public.creator_circles circle
      where circle.name = 'Unranked private Circle') then
    raise exception 'denied private Circle was persisted';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
set local role authenticated;
do $$
declare access_row record; private_id uuid;
begin
  select * into access_row from public.get_my_creator_circle_access();
  if not access_row.private_create_unlocked then
    raise exception 'Featured Creator did not unlock private Circle creation';
  end if;
  private_id := public.create_creator_circle(
    'Top Rank Circle','ugc',null,'Synthetic top-rank invite-only Circle.','private','managers_only',
    'f4000000-0000-4000-8000-000000000060');
  perform pg_catalog.set_config('cosign.test.circle_top_private', private_id::text, true);
end;
$$;
\if :{?web_wallet_circle_checks}
savepoint web_joined_circle_fixture;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_top_private')::uuid;
  v_joined record;
begin
  if not exists (select 1 from public.list_my_joined_creator_circle_page()
    where circle_id = v_circle and visibility = 'private' and my_role = 'owner' and state = 'active') then
    raise exception 'private Circle owner could not find their joined Circle';
  end if;
  perform public.close_creator_circle(v_circle,'f4000000-0000-4000-8000-000000000072');
  select * into strict v_joined from public.list_my_joined_creator_circle_page(null,null,1);
  if v_joined.circle_id <> v_circle or v_joined.state <> 'closed'
    or exists (select 1 from public.list_my_joined_creator_circle_page(v_joined.joined_at,v_joined.circle_id,1)) then
    raise exception 'closed membership history or exact cursor was lost';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
  if exists (select 1 from public.list_my_joined_creator_circle_page()) then
    raise exception 'another account read a private or unapproved Circle membership';
  end if;
end;
$$;
rollback to savepoint web_joined_circle_fixture;
release savepoint web_joined_circle_fixture;
select 'web_creator_joined_circle_membership_access PASS' as result;
\endif
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.list_my_creator_circles() circle
      where circle.circle_id = current_setting('cosign.test.circle_top_private')::uuid) then
    raise exception 'private top-rank Circle appeared in the public directory';
  end if;
  if exists (select 1 from public.search_creator_circles('Top Rank', 50) circle
      where circle.circle_id = current_setting('cosign.test.circle_top_private')::uuid) then
    raise exception 'private top-rank Circle appeared in name search';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
set local role authenticated;
\if :{?web_wallet_circle_checks}
savepoint web_circle_queue_fixture;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_public')::uuid;
  v_profile uuid := 'f1000000-0000-4000-8000-000000000057';
  v_other_profile uuid := 'f1000000-0000-4000-8000-000000000058';
  v_request uuid := 'f4000000-0000-4000-8000-000000000071';
  v_first record;
begin
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  if exists (select 1 from public.get_creator_circle_management_state(v_circle)) then
    raise exception 'unrelated Creator read management state';
  end if;
  begin
    perform * from public.list_creator_circle_join_request_page(v_circle);
    raise exception 'unrelated Creator read applicants';
  exception when insufficient_privilege then null;
  end;
  perform * from public.join_creator_circle(v_circle,'f4000000-0000-4000-8000-000000000070');
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  if not exists (select 1 from public.get_creator_circle_management_state(v_circle)
    where role = 'owner' and visibility = 'public') then
    raise exception 'active owner could not read management state';
  end if;
  select * into v_first from public.list_creator_circle_join_request_page(v_circle,null,null,1);
  if v_first.profile_id is distinct from v_profile or v_first.membership_version is distinct from 1
    or v_first.rank_name in ('', 'Starter') or v_first.rank_name is null
    or v_first.mutual_friend_count is distinct from 0
    or not exists (select 1 from public.list_creator_circle_join_request_page(
      v_circle,v_first.requested_at,v_first.profile_id,1) where profile_id = v_other_profile) then
    raise exception 'applicant cursor did not preserve exact versions and tied ordering';
  end if;
  perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_profile,1,'approve',v_request);
  if not exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_request)
    where operation = 'respond_join_request' and version = 2)
    or exists (select 1 from public.list_creator_circle_join_request_page(v_circle) where profile_id = v_profile) then
    raise exception 'decision receipt or refreshed join queue was incorrect';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
  if exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_request)) then
    raise exception 'ordinary member read an owner decision receipt';
  end if;
  begin
    perform * from public.list_creator_circle_join_request_page(v_circle);
    raise exception 'ordinary member read private applicants';
  exception when insufficient_privilege then null;
  end;
end;
$$;
rollback to savepoint web_circle_queue_fixture;
release savepoint web_circle_queue_fixture;
select 'web_creator_circle_management_queue PASS' as result;

reset role;
savepoint circle_moderator_queue_fixture;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_public')::uuid;
  v_user uuid;
  v_profile uuid;
begin
  if has_function_privilege('anon','public.list_creator_circle_join_request_page(uuid,timestamptz,uuid,integer)','execute')
    or has_function_privilege('anon','public.respond_to_creator_circle_join_request_version_web(uuid,uuid,integer,text,uuid)','execute') then
    raise exception 'anonymous callers can access the Circle reviewer endpoints';
  end if;
  -- The original requester and every seeded applicant share the same transaction timestamp.
  for v_index in 1..23 loop
    v_user := format('f5000000-0000-4000-8000-%s',lpad(v_index::text,12,'0'))::uuid;
    v_profile := format('f6000000-0000-4000-8000-%s',lpad(v_index::text,12,'0'))::uuid;
    insert into auth.users (id) values (v_user);
    insert into public.profiles (id,kind,handle,display_name,owner_user_id)
      values (v_profile,'creator','queue_applicant_' || v_index,'Queue Applicant ' || v_index,v_user);
    insert into public.creator_accounts (user_id,profile_id,onboarding_state)
      values (v_user,v_profile,'complete');
    insert into public.creator_circle_memberships (circle_id,user_id,state)
      values (v_circle,v_user,'requested');
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_public')::uuid;
  v_expected uuid[] := array['f1000000-0000-4000-8000-000000000057'::uuid]
    || array(select format('f6000000-0000-4000-8000-%s',lpad(n::text,12,'0'))::uuid
      from generate_series(1,23) n order by n);
  v_page uuid[];
  v_pinned boolean;
begin
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  perform * from public.join_creator_circle(v_circle,gen_random_uuid());
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  perform * from public.respond_to_creator_circle_join_request_version_web(
    v_circle,'f1000000-0000-4000-8000-000000000058',1,'approve',gen_random_uuid());
  perform public.set_creator_circle_moderator(v_circle,'f1000000-0000-4000-8000-000000000058',true,gen_random_uuid());
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  if not exists (select 1 from public.get_creator_circle_management_state(v_circle) where role = 'moderator') then
    raise exception 'active moderator could not read management state';
  end if;

  select array_agg(page.profile_id order by page.ordinality),
    bool_and(page.membership_version = 1 and page.requested_at = now())
    into v_page, v_pinned
    from public.list_creator_circle_join_request_page(v_circle,null,null,21) with ordinality page;
  if v_page is distinct from v_expected[1:21] or v_pinned is distinct from true then
    raise exception 'first moderator page lost ordered applicants, the lookahead, or version pins';
  end if;
  select array_agg(page.profile_id order by page.ordinality),
    bool_and(page.membership_version = 1 and page.requested_at = now())
    into v_page, v_pinned
    from public.list_creator_circle_join_request_page(v_circle,now(),v_page[20],21) with ordinality page;
  if v_page is distinct from v_expected[21:24] or v_pinned is distinct from true
    or exists (select 1 from public.list_creator_circle_join_request_page(v_circle,now(),v_expected[24],21)) then
    raise exception 'the tied timestamp cursor skipped, repeated, or added applicants';
  end if;
  begin
    perform * from public.list_creator_circle_join_request_page(v_circle,now(),null,21);
    raise exception 'reviewer paging accepted an incomplete cursor';
  exception when invalid_parameter_value then null;
  end;
end;
$$;

reset role;
-- Model a withdrawn pending request in the fixture. Reapplication below uses the public RPC.
update public.creator_circle_memberships set state = 'left', version = version + 1
  where circle_id = current_setting('cosign.test.circle_public')::uuid
    and user_id = 'f0000000-0000-4000-8000-000000000057' and state = 'requested';

set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_public')::uuid;
  v_applicant uuid := 'f1000000-0000-4000-8000-000000000057';
  v_declined uuid := 'f6000000-0000-4000-8000-000000000021';
  v_approval_id uuid := 'f4000000-0000-4000-8000-000000000081';
  v_decline_id uuid := 'f4000000-0000-4000-8000-000000000082';
  v_action text;
  v_result record;
  v_replay record;
begin
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
  if not exists (select 1 from public.join_creator_circle(v_circle,gen_random_uuid())
      where membership_state = 'requested' and membership_version = 3) then
    raise exception 'reapplying did not produce a new request version';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  foreach v_action in array array['approve','decline'] loop
    begin
      perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_applicant,1,v_action,v_approval_id);
      raise exception 'the stale request version accepted a moderator decision';
    exception when raise_exception then
      if sqlerrm <> 'creator_circle_join_request_changed' then raise; end if;
    end;
  end loop;
  if not exists (select 1 from public.list_creator_circle_join_request_page(v_circle)
      where profile_id = v_applicant and membership_version = 3) then
    raise exception 'the refreshed queue did not expose the latest request after rejecting stale decisions';
  end if;

  select * into v_result from public.respond_to_creator_circle_join_request_version_web(v_circle,v_applicant,3,'approve',v_approval_id);
  select * into v_replay from public.respond_to_creator_circle_join_request_version_web(v_circle,v_applicant,3,'approve',v_approval_id);
  if v_result.circle_id is distinct from v_circle or v_result.profile_id is distinct from v_applicant
    or v_result.membership_state is distinct from 'member' or v_result.membership_version is distinct from 4
    or v_replay is distinct from v_result then
    raise exception 'versioned approval and its exact replay returned different decisions';
  end if;
  select * into v_result from public.respond_to_creator_circle_join_request_version_web(v_circle,v_declined,1,'decline',v_decline_id);
  select * into v_replay from public.respond_to_creator_circle_join_request_version_web(v_circle,v_declined,1,'decline',v_decline_id);
  if v_result.circle_id is distinct from v_circle or v_result.profile_id is distinct from v_declined
    or v_result.membership_state is distinct from 'left' or v_result.membership_version is distinct from 2
    or v_replay is distinct from v_result then
    raise exception 'versioned decline and its exact replay returned different decisions';
  end if;
  begin
    perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_declined,1,'approve',v_decline_id);
    raise exception 'reusing a decline request ID accepted a different action';
  exception when unique_violation then
    if sqlerrm <> 'circle_request_id_conflict' then raise; end if;
  end;
  if not exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_approval_id)
      where operation = 'respond_join_request' and version = 4)
    or not exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_decline_id)
      where operation = 'respond_join_request' and version = 2)
    or exists (select 1 from public.list_creator_circle_join_request_page(v_circle,null,null,51)
      where profile_id in (v_applicant,v_declined)) then
    raise exception 'moderator receipts or refreshed queue did not reflect the decisions';
  end if;

  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  perform public.set_creator_circle_moderator(v_circle,'f1000000-0000-4000-8000-000000000058',false,gen_random_uuid());
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  begin
    perform * from public.list_creator_circle_join_request_page(v_circle);
    raise exception 'the demoted moderator was still able to read the queue';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_applicant,3,'approve',v_approval_id);
    raise exception 'the demoted moderator was still able to replay a decision';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.creator_circle_membership_events
      where request_id = 'f4000000-0000-4000-8000-000000000081' and action = 'join_approved') <> 1
    or (select count(*) from cosign_private.creator_circle_membership_events
      where request_id = 'f4000000-0000-4000-8000-000000000082' and action = 'join_declined') <> 1 then
    raise exception 'exact decision replay created another membership event';
  end if;
end;
$$;
rollback to savepoint circle_moderator_queue_fixture;
release savepoint circle_moderator_queue_fixture;
set local role authenticated;
select 'creator_circle_moderator_queue_paging_and_decision_replay PASS' as result;
\endif
\if :{?web_notice_checks}
savepoint web_circle_notice_fixture;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_public')::uuid;
  v_profile uuid := 'f1000000-0000-4000-8000-000000000057';
  v_other_profile uuid := 'f1000000-0000-4000-8000-000000000058';
  v_request uuid := 'f4000000-0000-4000-8000-000000000059';
  v_reapplication uuid := gen_random_uuid();
  v_other_request uuid := gen_random_uuid();
  v_moderator_request uuid := gen_random_uuid();
  v_notification uuid;
  v_current_notification uuid;
  v_other_notification uuid;
  v_moderator_notification uuid;
begin
  if has_function_privilege('anon','public.get_my_creator_circle_join_request_notice(uuid,uuid)','execute') then
    raise exception 'anonymous callers can invoke the Circle notice lookup';
  end if;
  select notification_id into v_notification
  from public.list_my_in_app_notifications_for_role('creator') notice
  where notice.source_message_id = 'f4000000-0000-4000-8000-000000000058';
  if not exists (select 1 from public.get_my_creator_circle_join_request_notice(v_notification, v_circle)
    where profile_id = v_profile and membership_version = 1) then
    raise exception 'Circle manager could not resolve the notified requester';
  end if;
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_notification,
    current_setting('cosign.test.circle_top_private')::uuid)) then
    raise exception 'manager notice allowed a substituted Circle';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_notification, v_circle)) then
    raise exception 'non-manager opened the private requester profile';
  end if;
  begin
    perform * from public.respond_to_creator_circle_join_request_version_web(v_circle, v_profile, 1, 'approve', v_request);
    raise exception 'non-manager could decide a notified join request';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  begin
    perform * from public.respond_to_creator_circle_join_request_version_web(v_circle, v_profile, 2, 'approve', v_request);
    raise exception 'a stale membership version was approved';
  exception when raise_exception then if sqlerrm <> 'creator_circle_join_request_changed' then raise; end if;
  end;
  -- Reconcile a response the browser did not receive without reopening that request.
  if not exists (select 1 from public.respond_to_creator_circle_join_request_version_web(
    v_circle, v_profile, 1, 'approve', v_request)
    where membership_state = 'member' and membership_version = 2)
    or not exists (select 1 from public.respond_to_creator_circle_join_request_version_web(
      v_circle, v_profile, 1, 'approve', v_request)
      where membership_state = 'member' and membership_version = 2) then
    raise exception 'versioned decision or same-request receipt was unavailable';
  end if;
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_notification,v_circle)) then
    raise exception 'the notice still resolved after the initial approval';
  end if;

  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  perform * from public.join_creator_circle(v_circle,v_other_request);
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
  if public.leave_creator_circle(v_circle,gen_random_uuid()) is distinct from 3 then
    raise exception 'leaving the approved Circle did not advance the membership version';
  end if;
  if not exists (select 1 from public.join_creator_circle(v_circle,v_reapplication)
      where membership_state = 'requested' and membership_version = 4) then
    raise exception 'reapplication did not create a new pending request';
  end if;

  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  select notification_id into v_current_notification
  from public.list_my_in_app_notifications_for_role('creator') notice
  where notice.source_message_id = v_reapplication and notice.event_type = 'circle_join_request';
  select notification_id into v_other_notification
  from public.list_my_in_app_notifications_for_role('creator') notice
  where notice.source_message_id = v_other_request and notice.event_type = 'circle_join_request';
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_notification,v_circle)) then
    raise exception 'the old notice selected a later join request from the same Creator';
  end if;
  if (select array_agg(profile_id) from public.get_my_creator_circle_join_request_notice(v_current_notification,v_circle))
      is distinct from array[v_profile]
    or not exists (select 1 from public.get_my_creator_circle_join_request_notice(v_current_notification,v_circle)
      where membership_version = 4)
    or not exists (select 1 from public.get_my_creator_circle_join_request_notice(v_other_notification,v_circle)
      where profile_id = v_other_profile and membership_version = 1) then
    raise exception 'current notices did not resolve their exact pending applicants and versions';
  end if;

  perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_other_profile,1,'approve',gen_random_uuid());
  perform public.set_creator_circle_moderator(v_circle,v_other_profile,true,gen_random_uuid());
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_current_notification,v_circle)) then
    raise exception 'a moderator could open a pending notice sent to the Circle owner';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  perform * from public.respond_to_creator_circle_join_request_version_web(v_circle,v_profile,4,'decline',gen_random_uuid());
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_current_notification,v_circle)) then
    raise exception 'the notice still resolved after the current request was declined';
  end if;

  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
  perform * from public.join_creator_circle(v_circle,v_moderator_request);
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
  select notification_id into v_moderator_notification
  from public.list_my_in_app_notifications_for_role('creator') notice
  where notice.source_message_id = v_moderator_request and notice.event_type = 'circle_join_request';
  if not exists (select 1 from public.get_my_creator_circle_join_request_notice(v_moderator_notification,v_circle)
      where profile_id = v_profile and membership_version = 6) then
    raise exception 'the moderator could not open their own current request notice';
  end if;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
  if exists (select 1 from public.get_my_creator_circle_join_request_notice(v_moderator_notification,v_circle)) then
    raise exception 'the Circle owner could open a notice sent to another moderator';
  end if;
end;
$$;
rollback to savepoint web_circle_notice_fixture;
release savepoint web_circle_notice_fixture;
select 'web_circle_join_request_destination PASS' as result;
\endif
do $$
declare request_row record; result_row record; circle_id uuid; listing record;
begin
  circle_id := current_setting('cosign.test.circle_public')::uuid;
  select * into request_row from public.list_creator_circle_join_requests(circle_id)
    where profile_id = 'f1000000-0000-4000-8000-000000000057';
  if request_row.profile_id is null or request_row.rank_name is null
      or request_row.rank_name = 'Starter'
      or request_row.mutual_friend_count < 0 then
    raise exception 'moderator request list omitted the requested profile context';
  end if;
  if not exists (
    select 1 from public.list_my_in_app_notifications_for_role('creator') notification
    where notification.event_type = 'circle_join_request'
      and notification.source_message_id = 'f4000000-0000-4000-8000-000000000058'
      and notification.target_path = '/app/creator/community?circle=' || circle_id::text
  ) then
    raise exception 'Circle managers did not receive the in-app join request';
  end if;
  select * into result_row from public.respond_to_creator_circle_join_request(
    circle_id, request_row.profile_id, 'approve',
    'f4000000-0000-4000-8000-000000000059');
  if result_row.membership_state <> 'member' or result_row.membership_version <> 2 then
    raise exception 'moderator approval did not create membership';
  end if;
  select * into result_row from public.respond_to_creator_circle_join_request(
    circle_id, request_row.profile_id, 'approve',
    'f4000000-0000-4000-8000-000000000059');
  if result_row.membership_state <> 'member' or result_row.membership_version <> 2 then
    raise exception 'exact approval retry changed its result';
  end if;
  if exists (select 1 from public.list_creator_circle_join_requests(circle_id)
      where profile_id = request_row.profile_id) then
    raise exception 'approved request remained in the moderation queue';
  end if;
  if (select count(*) from public.list_creator_circle_members(circle_id, 500)
      where profile_id = request_row.profile_id) <> 1 then
    raise exception 'approved Creator could not read the Circle membership';
  end if;
  select * into listing from public.list_my_creator_circles() circle
    where circle.circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.member_count <> 2 or listing.my_state <> 'member'
      or (select count(*) from public.list_creator_circle_members(circle_id, 500)) <> 2 then
    raise exception 'approval did not synchronize membership count and status';
  end if;
end;
$$;
reset role;

-- The approved requester receives a readable in-app notice that points to
-- the Circle room.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
set local role authenticated;
do $$
declare listing record;
begin
  select * into listing from public.list_my_creator_circles() circle
    where circle.circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.member_count <> 2 or listing.my_state <> 'member' then
    raise exception 'approved requester did not receive member state and count';
  end if;
  if not exists (
    select 1 from public.list_my_in_app_notifications_for_role('creator') notification
    where notification.event_type = 'circle_join_approved'
      and notification.target_path = '/app/creator/community?circle=' ||
        current_setting('cosign.test.circle_public')
  ) then
    raise exception 'approved requester did not receive the Circle decision notice';
  end if;
end;
$$;
reset role;

-- A separate top-rank Creator can still request public membership, then be
-- declined without being added as a member.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
set local role authenticated;
do $$
declare circle_id uuid; result_row record; listing record;
begin
  circle_id := current_setting('cosign.test.circle_public')::uuid;
  select * into result_row from public.join_creator_circle(
    circle_id, 'f4000000-0000-4000-8000-000000000061');
  if result_row.membership_state <> 'requested' then
    raise exception 'second Creator did not enter the approval queue';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000059',true);
set local role authenticated;
do $$
declare circle_id uuid; result_row record; listing record;
begin
  circle_id := current_setting('cosign.test.circle_public')::uuid;
  select * into result_row from public.respond_to_creator_circle_join_request(
    circle_id, 'f1000000-0000-4000-8000-000000000058', 'decline',
    'f4000000-0000-4000-8000-000000000062');
  if result_row.membership_state <> 'left' then
    raise exception 'declining a Circle request did not leave membership inactive';
  end if;
  select * into listing from public.list_my_creator_circles() circle
    where circle.circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.member_count <> 2 or listing.my_state <> 'member'
      or (select count(*) from public.list_creator_circle_members(
        circle_id, 500) where profile_id = 'f1000000-0000-4000-8000-000000000058') <> 0 then
    raise exception 'decline changed active membership count or remained active';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000058',true);
set local role authenticated;
do $$
declare listing record;
begin
  select * into listing from public.list_my_creator_circles() circle
    where circle.circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.member_count <> 2 or listing.my_state is not null then
    raise exception 'declined request status or active member count was incorrect';
  end if;
  if not exists (
    select 1 from public.list_my_in_app_notifications_for_role('creator') notification
    where notification.event_type = 'circle_join_declined'
      and notification.target_path = '/app/creator/community'
  ) then
    raise exception 'declined requester did not receive the community notice';
  end if;
end;
$$;
reset role;

-- In-app Circle events are never queued for email delivery.
do $$
begin
  if exists (
    select 1 from public.in_app_notifications notification
    join cosign_private.notification_delivery_outbox job
      on job.notification_id = notification.id and job.channel = 'email'
    where notification.event_type in (
      'circle_join_request', 'circle_join_approved', 'circle_join_declined'
    ) and notification.source_message_id in (
      'f4000000-0000-4000-8000-000000000058',
      'f4000000-0000-4000-8000-000000000059',
      'f4000000-0000-4000-8000-000000000061',
      'f4000000-0000-4000-8000-000000000062'
    )
  ) then
    raise exception 'Circle join notifications unexpectedly entered email delivery';
  end if;
end;
$$;

-- A normal member cannot read the private moderator queue.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000057',true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_circle_join_requests(
      current_setting('cosign.test.circle_public')::uuid);
    raise exception 'ordinary Circle member read the moderator queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_join_requests_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;

-- Run after migrations through 20260926150000 in an empty local database.
insert into auth.users (id) values
  ('f0000000-0000-4000-8000-000000000051'),
  ('f0000000-0000-4000-8000-000000000052'),
  ('f0000000-0000-4000-8000-000000000053'),
  ('f0000000-0000-4000-8000-000000000054'),
  ('f0000000-0000-4000-8000-000000000055'),
  ('f0000000-0000-4000-8000-000000000056');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f1000000-0000-4000-8000-000000000051','creator','circle_owner','Circle Owner','f0000000-0000-4000-8000-000000000051'),
  ('f1000000-0000-4000-8000-000000000052','creator','circle_early','Early Creator','f0000000-0000-4000-8000-000000000052'),
  ('f1000000-0000-4000-8000-000000000053','creator','circle_novice','Novice Creator','f0000000-0000-4000-8000-000000000053'),
  ('f1000000-0000-4000-8000-000000000054','creator','circle_stranger','Stranger Creator','f0000000-0000-4000-8000-000000000054'),
  ('f1000000-0000-4000-8000-000000000055','creator','circle_blocked','Blocked Creator','f0000000-0000-4000-8000-000000000055'),
  ('f1000000-0000-4000-8000-000000000056','creator','circle_no_config','No Config Creator','f0000000-0000-4000-8000-000000000056');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f0000000-0000-4000-8000-000000000051','f1000000-0000-4000-8000-000000000051','complete'),
  ('f0000000-0000-4000-8000-000000000052','f1000000-0000-4000-8000-000000000052','complete'),
  ('f0000000-0000-4000-8000-000000000053','f1000000-0000-4000-8000-000000000053','complete'),
  ('f0000000-0000-4000-8000-000000000054','f1000000-0000-4000-8000-000000000054','complete'),
  ('f0000000-0000-4000-8000-000000000055','f1000000-0000-4000-8000-000000000055','complete'),
  ('f0000000-0000-4000-8000-000000000056','f1000000-0000-4000-8000-000000000056','complete');

insert into cosign_private.creator_credit_ledger_entries
  (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code) values
  ('f2000000-0000-4000-8000-000000000051','f0000000-0000-4000-8000-000000000051','award','creator_profile_completed','f3000000-0000-4000-8000-000000000051',200,'test_progress'),
  ('f2000000-0000-4000-8000-000000000052','f0000000-0000-4000-8000-000000000052','award','creator_profile_completed','f3000000-0000-4000-8000-000000000052',100,'test_progress'),
  ('f2000000-0000-4000-8000-000000000055','f0000000-0000-4000-8000-000000000055','award','creator_profile_completed','f3000000-0000-4000-8000-000000000055',200,'test_progress');
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
  values
    ('f2000000-0000-4000-8000-000000000051','posted','test_progress'),
    ('f2000000-0000-4000-8000-000000000052','posted','test_progress'),
    ('f2000000-0000-4000-8000-000000000055','posted','test_progress');
insert into public.creator_friend_connections
  (user_low_id, user_high_id, requested_by_user_id, state) values
  ('f0000000-0000-4000-8000-000000000051',
   'f0000000-0000-4000-8000-000000000052',
   'f0000000-0000-4000-8000-000000000051','accepted'),
  ('f0000000-0000-4000-8000-000000000051',
   'f0000000-0000-4000-8000-000000000055',
   'f0000000-0000-4000-8000-000000000051','accepted');
insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
  values ('f0000000-0000-4000-8000-000000000051',
    'f0000000-0000-4000-8000-000000000055');

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_circles'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_circle_memberships'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_circle_channels'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class where oid='public.creator_circle_messages'::regclass)
      or has_table_privilege('authenticated','public.creator_circles','select')
      or has_table_privilege('authenticated','public.creator_circle_memberships','select')
      or has_table_privilege('authenticated','public.creator_circle_messages','insert')
      or has_table_privilege('authenticated','cosign_private.creator_circle_invitations','select')
      or has_table_privilege('anon','public.creator_circles','select')
      or has_function_privilege('anon','public.list_my_creator_circles(integer)','execute')
      or not has_function_privilege('authenticated','public.list_my_creator_circles(integer)','execute')
      or not has_function_privilege('authenticated','public.create_creator_circle(text,text,text,text,text,text,uuid)','execute')
      or has_function_privilege('authenticated','cosign_private.creator_circle_consume_limit(uuid,text,text,integer)','execute') then
    raise exception 'Circle grants or RLS expose private data or writes';
  end if;
end;
$$;

-- Empty founder-controlled configuration does not invent access.
-- The preceding progression integration test installs rank fixtures; isolate
-- this scenario by removing those test-only rows before reading access.
delete from cosign_private.creator_rank_milestones;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000056',false);
set role authenticated;
do $$
declare access_row record;
begin
  select * into access_row from public.get_my_creator_circle_access();
  if access_row.configuration_available or access_row.milestones_total <> 0
      or access_row.join_unlocked or access_row.create_unlocked then
    raise exception 'unconfigured rank milestones granted fictional Circle access';
  end if;
end;
$$;
reset role;

insert into cosign_private.creator_rank_milestones
  (rank_key, display_name, credits_required, sort_order, active) values
  ('circle_rank_1','Circle Rank 1',100,1,true),
  ('circle_rank_2','Circle Rank 2',200,2,true),
  ('circle_rank_3','Circle Rank 3',300,3,true),
  ('circle_rank_4','Circle Rank 4',400,4,true);

-- Owner at 50% can create; exact request retry does not duplicate.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000051',false);
set role authenticated;
do $$
declare
  access_row record;
  public_id uuid;
  private_id uuid;
  retry_id uuid;
begin
  select * into access_row from public.get_my_creator_circle_access();
  if access_row.milestones_completed <> 2 or access_row.milestones_total <> 4
      or not access_row.join_unlocked or not access_row.create_unlocked then
    raise exception 'rank gates did not use positive milestones';
  end if;
  public_id := public.create_creator_circle(
    'Shop Creators','shop',null,'Share practical shop advice.','public','members',
    'f4000000-0000-4000-8000-000000000051');
  retry_id := public.create_creator_circle(
    'Shop Creators','shop',null,'Share practical shop advice.','public','members',
    'f4000000-0000-4000-8000-000000000051');
  if retry_id <> public_id then raise exception 'circle create retry changed its result'; end if;
  private_id := public.create_creator_circle(
    'Private Studio','other','Short form video','Invite-only working group.','private',
    'managers_only','f4000000-0000-4000-8000-000000000052');
  perform pg_catalog.set_config('cosign.test.circle_public',public_id::text,false);
  perform pg_catalog.set_config('cosign.test.circle_private',private_id::text,false);
  if (select count(*) from public.list_my_creator_circles()) <> 2
      or (select count(*) from public.list_creator_circle_channels(public_id)) <> 2
      or (select count(*) from public.list_creator_circle_members(public_id, 500)) <> 1 then
    raise exception 'new circle did not create its directory row and required channels';
  end if;
  begin
    perform public.create_creator_circle(
      'Invalid focus','other',null,'invalid focus','public','members',
      'f4000000-0000-4000-8000-000000000053');
    raise exception 'Other focus without a description was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_circle' then raise; end if;
  end;
end;
$$;
reset role;

-- A 25% Creator can join, but cannot create. Private circles stay undiscoverable
-- until invited. Unrelated accounts cannot view membership or room content.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000052',false);
set role authenticated;
do $$
declare access_row record; listing record; result_row record;
begin
  select * into access_row from public.get_my_creator_circle_access();
  if access_row.milestones_completed <> 1 or access_row.milestones_total <> 4
      or not access_row.join_unlocked or access_row.create_unlocked then
    raise exception '25 percent Creator received the wrong access gates';
  end if;
  if (select count(*) from public.list_my_creator_circles()) <> 1
      or (select count(*) from public.list_my_creator_circle_invitations()) <> 0 then
    raise exception 'private circle leaked before invitation';
  end if;
  select * into listing from public.list_my_creator_circles();
  if listing.circle_id <> current_setting('cosign.test.circle_public')::uuid
      or not listing.can_join then
    raise exception 'public directory or join eligibility was incorrect';
  end if;
  begin
    perform public.create_creator_circle(
      'Early Circle','ugc',null,'Too early to create.','public','members',
      'f4000000-0000-4000-8000-000000000054');
    raise exception '25 percent Creator created a Circle';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_creation_locked' then raise; end if;
  end;
  select * into result_row from public.join_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f4000000-0000-4000-8000-000000000055');
  if result_row.membership_state <> 'member' or result_row.membership_version <> 1 then
    raise exception 'eligible public join failed';
  end if;
  select * into result_row from public.join_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f4000000-0000-4000-8000-000000000055');
  if result_row.membership_state <> 'member' or result_row.membership_version <> 1 then
    raise exception 'exact join retry changed its result';
  end if;
  begin
    perform * from public.join_creator_circle(
      current_setting('cosign.test.circle_private')::uuid,
      'f4000000-0000-4000-8000-000000000070');
    raise exception 'private circle accepted a direct join';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Invite requires an accepted, unblocked friend and yields an in-app invitation.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000051',false);
set role authenticated;
do $$
declare invited_id uuid; retry_id uuid;
begin
  invited_id := public.invite_creator_to_circle(
    current_setting('cosign.test.circle_private')::uuid,
    'f1000000-0000-4000-8000-000000000052',
    'f4000000-0000-4000-8000-000000000056');
  retry_id := public.invite_creator_to_circle(
    current_setting('cosign.test.circle_private')::uuid,
    'f1000000-0000-4000-8000-000000000052',
    'f4000000-0000-4000-8000-000000000056');
  if retry_id <> invited_id then raise exception 'invite retry changed its id'; end if;
  perform pg_catalog.set_config('cosign.test.circle_private_invitation',invited_id::text,false);
  begin
    perform public.invite_creator_to_circle(
      current_setting('cosign.test.circle_private')::uuid,
      'f1000000-0000-4000-8000-000000000054',
      'f4000000-0000-4000-8000-000000000057');
    raise exception 'nonfriend was invited';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_invitation_requires_unblocked_friend' then raise; end if;
  end;
end;
$$;
reset role;

insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
  values ('f0000000-0000-4000-8000-000000000052',
    'f0000000-0000-4000-8000-000000000051');
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000052',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_creator_circles()) <> 1
      or (select count(*) from public.list_my_creator_circle_invitations()) <> 0 then
    raise exception 'blocked invitation exposed a private Circle or invitation';
  end if;
  begin
    perform * from public.respond_to_creator_circle_invitation(
      current_setting('cosign.test.circle_private_invitation')::uuid,
      'accept','f4000000-0000-4000-8000-000000000076');
    raise exception 'blocked Circle invitation was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_invitation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
delete from public.creator_friend_blocks
  where blocker_user_id = 'f0000000-0000-4000-8000-000000000052'
    and blocked_user_id = 'f0000000-0000-4000-8000-000000000051';

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000052',false);
set role authenticated;
do $$
declare invite_row record; result_row record;
begin
  if (select count(*) from public.list_my_creator_circles()) <> 2
      or (select count(*) from public.list_my_creator_circle_invitations()) <> 1 then
    raise exception 'invite did not reveal just the invited private circle';
  end if;
  select * into invite_row from public.list_my_creator_circle_invitations();
  if invite_row.inviter_handle <> 'circle_owner' then
    raise exception 'private invitation leaked the wrong inviter';
  end if;
  select * into result_row from public.respond_to_creator_circle_invitation(
    invite_row.invitation_id,'accept','f4000000-0000-4000-8000-000000000058');
  if result_row.membership_state <> 'member' or result_row.membership_version <> 2 then
    raise exception 'eligible private invitation was not accepted';
  end if;
  if (select count(*) from public.list_my_creator_circle_invitations()) <> 0 then
    raise exception 'accepted invitation remained pending';
  end if;
  perform pg_catalog.set_config('cosign.test.circle_member_profile',
    (select profile_id::text from public.list_creator_circle_members(
      current_setting('cosign.test.circle_public')::uuid)
      where handle = 'circle_early'),false);
end;
$$;
reset role;

-- A block with any current member makes joining unavailable.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000055',false);
set role authenticated;
do $$
declare listing record;
begin
  select * into listing from public.list_my_creator_circles()
    where circle_id = current_setting('cosign.test.circle_public')::uuid;
  if listing.can_join then raise exception 'blocked Creator was offered public join'; end if;
  begin
    perform * from public.join_creator_circle(
      current_setting('cosign.test.circle_public')::uuid,
      'f4000000-0000-4000-8000-000000000059');
    raise exception 'blocked Creator joined a circle';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_membership_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_creator_circle_room(
      current_setting('cosign.test.circle_public')::uuid);
    raise exception 'nonmember read a circle room';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Main chat accepts members; only owners/moderators can post announcements.
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000051',false);
set role authenticated;
do $$
declare
  main_channel uuid;
  announcement_channel uuid;
  message_row record;
  retry_row record;
  custom_channel uuid;
begin
  select channel_id into main_channel from public.list_creator_circle_channels(
    current_setting('cosign.test.circle_public')::uuid) where kind = 'main';
  select channel_id into announcement_channel from public.list_creator_circle_channels(
    current_setting('cosign.test.circle_public')::uuid) where kind = 'announcements';
  select * into message_row from public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,main_channel,'Welcome to the circle.',
    'f4000000-0000-4000-8000-000000000060');
  select * into retry_row from public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,main_channel,'Welcome to the circle.',
    'f4000000-0000-4000-8000-000000000060');
  if message_row.message_id <> retry_row.message_id or message_row.sent_at <> retry_row.sent_at then
    raise exception 'message retry created a duplicate';
  end if;
  perform public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,announcement_channel,'Official update.',
    'f4000000-0000-4000-8000-000000000061');
  custom_channel := public.create_creator_circle_channel(
    current_setting('cosign.test.circle_public')::uuid,'Creator tips',
    'f4000000-0000-4000-8000-000000000062');
  if not public.archive_creator_circle_channel(
    current_setting('cosign.test.circle_public')::uuid,custom_channel,
    'f4000000-0000-4000-8000-000000000063') then
    raise exception 'custom channel could not be archived';
  end if;
  perform pg_catalog.set_config('cosign.test.circle_main_channel',main_channel::text,false);
  perform pg_catalog.set_config('cosign.test.circle_announcement_channel',announcement_channel::text,false);
  perform pg_catalog.set_config('cosign.test.circle_owner_message',message_row.message_id::text,false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000052',false);
set role authenticated;
do $$
declare message_row record; retry_row record; member_count integer;
begin
  begin
    perform * from public.send_creator_circle_message(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_announcement_channel')::uuid,
      'Unauthorized announcement.',
      'f4000000-0000-4000-8000-000000000064');
    raise exception 'regular member posted an announcement';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_message_unavailable' then raise; end if;
  end;
  select * into message_row from public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,
    current_setting('cosign.test.circle_main_channel')::uuid,
    'A reply from a member.',
    'f4000000-0000-4000-8000-000000000065');
  select * into retry_row from public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,
    current_setting('cosign.test.circle_main_channel')::uuid,
    'A reply from a member.',
    'f4000000-0000-4000-8000-000000000065');
  if retry_row.message_id <> message_row.message_id
      or retry_row.sent_at <> message_row.sent_at then
    raise exception 'exact Circle message retry created a second message';
  end if;
  begin
    perform * from public.send_creator_circle_message(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid,
      'A changed reply from a member.',
      'f4000000-0000-4000-8000-000000000065');
    raise exception 'changed Circle message reused an idempotency key';
  exception when unique_violation then
    if sqlerrm <> 'circle_request_id_conflict' then raise; end if;
  end;
  if (select count(*) from public.list_creator_circle_messages(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid)) <> 2 then
    raise exception 'member main chat did not show authorized messages';
  end if;
  if (select count(*) from public.list_creator_circle_members(
      current_setting('cosign.test.circle_public')::uuid)) <> 2 then
    raise exception 'circle member list did not include owner and member';
  end if;
  perform public.report_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f1000000-0000-4000-8000-000000000051',null,'spam',
    'Please review this Circle behavior.',
    'f4000000-0000-4000-8000-000000000066');
  begin
    perform public.report_creator_circle(
      current_setting('cosign.test.circle_public')::uuid,
      'f1000000-0000-4000-8000-000000000054',null,'spam',
      'This creator is not part of the Circle.',
      'f4000000-0000-4000-8000-000000000075');
    raise exception 'Circle report accepted an unrelated Creator target';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_report_unavailable' then raise; end if;
  end;
  for i in 1..29 loop
    perform * from public.send_creator_circle_message(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid,
      'Rate limit check ' || i,gen_random_uuid());
  end loop;
  begin
    perform * from public.send_creator_circle_message(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid,
      'This message exceeds the hourly limit.',gen_random_uuid());
    raise exception 'circle message hourly rate limit was not enforced';
  exception when sqlstate '54000' then
    if sqlerrm <> 'creator_circle_rate_limited' then raise; end if;
  end;
  perform pg_catalog.set_config('cosign.test.circle_member_message',message_row.message_id::text,false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000051',false);
set role authenticated;
do $$
declare room record; version integer; member_profile uuid;
begin
  member_profile := current_setting('cosign.test.circle_member_profile')::uuid;
  version := public.redact_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,
    current_setting('cosign.test.circle_member_message')::uuid,
    'staff review requested',
    'f4000000-0000-4000-8000-000000000067');
  if version <> 2 then raise exception 'moderator message redaction version did not advance'; end if;
  version := public.transfer_creator_circle_ownership(
    current_setting('cosign.test.circle_public')::uuid,member_profile,
    'f4000000-0000-4000-8000-000000000068');
  if version <> 2 then raise exception 'circle ownership did not transfer'; end if;
  perform pg_catalog.set_config('request.jwt.claim.sub',
    'f0000000-0000-4000-8000-000000000052',false);
  version := public.set_creator_circle_moderator(
    current_setting('cosign.test.circle_public')::uuid,
    'f1000000-0000-4000-8000-000000000051',true,
    'f4000000-0000-4000-8000-000000000073');
  if version <> 3 then raise exception 'new owner could not promote a moderator'; end if;
  perform pg_catalog.set_config('request.jwt.claim.sub',
    'f0000000-0000-4000-8000-000000000051',false);
  perform public.send_creator_circle_message(
    current_setting('cosign.test.circle_public')::uuid,
    current_setting('cosign.test.circle_announcement_channel')::uuid,
    'Moderator update.','f4000000-0000-4000-8000-000000000074');
  select * into room from public.get_creator_circle_room(
    current_setting('cosign.test.circle_public')::uuid);
  if room.owner_handle <> 'circle_early' or room.state <> 'active' then
    raise exception 'room did not reflect the new owner';
  end if;
  if (select count(*) from public.list_creator_circle_messages(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid
    ) where body = '[Message removed]' and is_redacted) <> 1 then
    raise exception 'message redaction did not hide its body';
  end if;
  version := public.leave_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f4000000-0000-4000-8000-000000000069');
  if version <> 4 then raise exception 'former owner could not leave after transfer'; end if;
  begin
    perform public.leave_creator_circle(
      current_setting('cosign.test.circle_private')::uuid,
      'f4000000-0000-4000-8000-000000000070');
    raise exception 'circle owner left without transferring ownership';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_leave_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Redaction removes the visible text; immutable idempotency evidence retains
-- only a deterministic digest, never the original text itself.
do $$
declare v_receipt cosign_private.creator_circle_command_receipts%rowtype;
begin
  select * into v_receipt from cosign_private.creator_circle_command_receipts receipt
    where receipt.actor_user_id = 'f0000000-0000-4000-8000-000000000052'
      and receipt.request_id = 'f4000000-0000-4000-8000-000000000065';
  if v_receipt.request_id is null
      or v_receipt.payload ? 'body'
      or pg_catalog.row_to_json(v_receipt)::text like '%A reply from a member.%'
      or (v_receipt.payload ->> 'body_sha256') is distinct from
        pg_catalog.encode(pg_catalog.sha256(
          pg_catalog.convert_to('A reply from a member.', 'UTF8')), 'hex') then
    raise exception 'redacted Circle message text remains in retry receipt';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000052',false);
set role authenticated;
do $$
declare version integer;
begin
  version := public.close_creator_circle(
    current_setting('cosign.test.circle_public')::uuid,
    'f4000000-0000-4000-8000-000000000071');
  if version <> 3 then raise exception 'new owner could not close circle'; end if;
  if (select count(*) from public.list_my_creator_circles()
       where circle_id = current_setting('cosign.test.circle_public')::uuid) <> 0 then
    raise exception 'closed circle remained in active directory';
  end if;
  begin
    perform public.send_creator_circle_message(
      current_setting('cosign.test.circle_public')::uuid,
      current_setting('cosign.test.circle_main_channel')::uuid,
      'A message after close.','f4000000-0000-4000-8000-000000000072');
    raise exception 'closed circle accepted a new message';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_message_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from cosign_private.creator_safety_reports report
      where report.reporter_user_id = 'f0000000-0000-4000-8000-000000000052'
        and report.target_user_id = 'f0000000-0000-4000-8000-000000000051'
        and report.category = 'spam'
        and report.details like 'Circle %; Please review this Circle behavior.') <> 1 then
    raise exception 'Circle report was not saved for staff review';
  end if;
  if (select count(*) from public.audit_events
      where action in ('creator_circle_created','creator_circle_invited',
        'creator_circle_ownership_transferred','creator_circle_reported')) < 5 then
    raise exception 'Circle consequential actions were not audited';
  end if;
end;
$$;

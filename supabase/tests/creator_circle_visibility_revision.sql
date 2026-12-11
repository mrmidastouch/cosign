-- Rollback-only contract for private-room cache revisions on friend block
-- changes. It uses the existing Private Studio fixture and synthetic actors.
begin;
select pg_catalog.set_config('cosign.test.visibility_circle', (
  select circle.id::text from public.creator_circles circle
  where circle.owner_user_id = 'f0000000-0000-4000-8000-000000000051'
    and circle.name = 'Private Studio' and circle.visibility = 'private'
), false);
delete from cosign_private.creator_circle_rate_windows
where actor_user_id in (
  'f0000000-0000-4000-8000-000000000051',
  'f0000000-0000-4000-8000-000000000052'
) and action = 'message';

do $$
begin
  if current_setting('cosign.test.visibility_circle', true) is null
      or not exists (select 1 from public.creator_circle_memberships membership
        where membership.circle_id = current_setting('cosign.test.visibility_circle')::uuid
          and membership.user_id = 'f0000000-0000-4000-8000-000000000051'
          and membership.role = 'owner' and membership.state = 'member')
      or not exists (select 1 from public.creator_circle_memberships membership
        where membership.circle_id = current_setting('cosign.test.visibility_circle')::uuid
          and membership.user_id = 'f0000000-0000-4000-8000-000000000052'
          and membership.role = 'member' and membership.state = 'member') then
    raise exception 'private Circle fixture does not have the expected owner/member';
  end if;
  if has_table_privilege('authenticated',
       'cosign_private.creator_circle_visibility_revisions', 'select')
      or has_table_privilege('anon',
       'cosign_private.creator_circle_visibility_revisions', 'select') then
    raise exception 'Circle visibility revisions are directly readable';
  end if;
end;
$$;

select pg_catalog.set_config('cosign.test.visibility_main_channel', (
  select channel.id::text from public.creator_circle_channels channel
  where channel.circle_id = current_setting('cosign.test.visibility_circle')::uuid
    and channel.kind = 'main'
), false);

-- Each participant's own private-room message survives the block transition.
select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000051', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000051","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_message record; v_room record;
begin
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  if v_room.viewer_role <> 'owner'
      or (v_room.room->>'visibility_revision')::uuid
        <> '00000000-0000-0000-0000-000000000000'::uuid then
    raise exception 'initial owner room state/revision was unexpected';
  end if;
  perform pg_catalog.set_config('cosign.test.visibility_owner_initial_revision',
    v_room.room->>'visibility_revision', false);
  select * into v_message from public.send_creator_circle_message(
    current_setting('cosign.test.visibility_circle')::uuid,
    current_setting('cosign.test.visibility_main_channel')::uuid,
    'Owner visibility revision QA message.',
    'f9000000-0000-4000-8000-000000000001');
  perform pg_catalog.set_config('cosign.test.visibility_owner_message',
    v_message.message_id::text, false);
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000052', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000052","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_message record; v_room record;
begin
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  if v_room.viewer_role <> 'member'
      or (v_room.room->>'visibility_revision')::uuid
        <> '00000000-0000-0000-0000-000000000000'::uuid then
    raise exception 'initial member room state/revision was unexpected';
  end if;
  perform pg_catalog.set_config('cosign.test.visibility_member_initial_revision',
    v_room.room->>'visibility_revision', false);
  select * into v_message from public.send_creator_circle_message(
    current_setting('cosign.test.visibility_circle')::uuid,
    current_setting('cosign.test.visibility_main_channel')::uuid,
    'Member visibility revision QA message.',
    'f9000000-0000-4000-8000-000000000002');
  perform pg_catalog.set_config('cosign.test.visibility_member_message',
    v_message.message_id::text, false);
end;
$$;
reset role;

select pg_catalog.set_config('cosign.test.visibility_owner_membership_version', (
  select membership.version::text from public.creator_circle_memberships membership
  where membership.circle_id = current_setting('cosign.test.visibility_circle')::uuid
    and membership.user_id = 'f0000000-0000-4000-8000-000000000051'), false);
select pg_catalog.set_config('cosign.test.visibility_member_membership_version', (
  select membership.version::text from public.creator_circle_memberships membership
  where membership.circle_id = current_setting('cosign.test.visibility_circle')::uuid
    and membership.user_id = 'f0000000-0000-4000-8000-000000000052'), false);

-- Block inserts one opaque revision per participant. Exact retry produces no
-- additional revision or audit entry; each participant still sees only its
-- own authored row while the friendship block filters the other person's.
select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000051', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000051","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_first boolean; v_retry boolean; v_room record; v_count integer;
begin
  v_first := public.block_creator(
    'f1000000-0000-4000-8000-000000000052',
    'f9000000-0000-4000-8000-000000000003');
  if not v_first then raise exception 'block operation returned false'; end if;
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  perform pg_catalog.set_config('cosign.test.visibility_owner_block_revision',
    v_room.room->>'visibility_revision', false);
  v_retry := public.block_creator(
    'f1000000-0000-4000-8000-000000000052',
    'f9000000-0000-4000-8000-000000000003');
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  select count(*) into v_count from public.list_creator_circle_messages(
    current_setting('cosign.test.visibility_circle')::uuid,
    current_setting('cosign.test.visibility_main_channel')::uuid)
    where body = 'Owner visibility revision QA message.';
  if not v_retry
      or v_room.room->>'visibility_revision'
        <> current_setting('cosign.test.visibility_owner_block_revision')
      or v_count <> 1 then
    raise exception 'block retry changed owner revision/audit or hid own message';
  end if;
  if (select count(*) from public.list_creator_circle_messages(
      current_setting('cosign.test.visibility_circle')::uuid,
      current_setting('cosign.test.visibility_main_channel')::uuid)
      where body = 'Member visibility revision QA message.') <> 0 then
    raise exception 'blocked member content remained visible to owner';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where actor_user_id = 'f0000000-0000-4000-8000-000000000051'
        and action = 'creator_block_created'
        and request_id = 'f9000000-0000-4000-8000-000000000003') <> 1 then
    raise exception 'block retry duplicated or omitted its audit';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000052', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000052","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_room record;
begin
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  perform pg_catalog.set_config('cosign.test.visibility_member_block_revision',
    v_room.room->>'visibility_revision', false);
  if v_room.viewer_role <> 'member'
      or v_room.room->>'visibility_revision'
        = current_setting('cosign.test.visibility_member_initial_revision') then
    raise exception 'block did not update member opaque revision/room access';
  end if;
  if (select count(*) from public.list_creator_circle_messages(
      current_setting('cosign.test.visibility_circle')::uuid,
      current_setting('cosign.test.visibility_main_channel')::uuid)
      where body = 'Member visibility revision QA message.') <> 1
      or (select count(*) from public.list_creator_circle_messages(
        current_setting('cosign.test.visibility_circle')::uuid,
        current_setting('cosign.test.visibility_main_channel')::uuid)
        where body = 'Owner visibility revision QA message.') <> 0 then
    raise exception 'member-owned message was lost or blocked owner content leaked';
  end if;
end;
$$;
reset role;

do $$
begin
  if current_setting('cosign.test.visibility_owner_block_revision')
      = current_setting('cosign.test.visibility_member_block_revision') then
    raise exception 'participants received the same block revision';
  end if;
end;
$$;

-- An unrelated completed Creator can neither open the private room nor read
-- the private revision rows directly.
select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000053', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000053","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform * from public.get_my_creator_circle_room_access(
      current_setting('cosign.test.visibility_circle')::uuid);
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_unavailable' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'unrelated actor read private room access'; end if;
  v_denied := false;
  begin
    perform * from cosign_private.creator_circle_visibility_revisions;
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'unrelated actor read private revision rows'; end if;
end;
$$;
reset role;

-- Unblock gets a new pair of opaque revisions. Exact retry is inert, restores
-- shared message visibility, and leaves both membership rows untouched.
select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000051', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000051","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_first boolean; v_retry boolean; v_room record;
begin
  v_first := public.unblock_creator(
    'f1000000-0000-4000-8000-000000000052',
    'f9000000-0000-4000-8000-000000000004');
  if not v_first then raise exception 'unblock operation returned false'; end if;
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  if v_room.room->>'visibility_revision'
      = current_setting('cosign.test.visibility_owner_block_revision') then
    raise exception 'unblock did not advance owner revision';
  end if;
  perform pg_catalog.set_config('cosign.test.visibility_owner_unblock_revision',
    v_room.room->>'visibility_revision', false);
  v_retry := public.unblock_creator(
    'f1000000-0000-4000-8000-000000000052',
    'f9000000-0000-4000-8000-000000000004');
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  if not v_retry
      or v_room.room->>'visibility_revision'
        <> current_setting('cosign.test.visibility_owner_unblock_revision')
      or (select count(*) from public.list_creator_circle_messages(
        current_setting('cosign.test.visibility_circle')::uuid,
        current_setting('cosign.test.visibility_main_channel')::uuid)
        where body in ('Owner visibility revision QA message.',
          'Member visibility revision QA message.')) <> 2 then
    raise exception 'unblock retry changed revision/audit or failed to restore room content';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where actor_user_id = 'f0000000-0000-4000-8000-000000000051'
        and action = 'creator_block_removed'
        and request_id = 'f9000000-0000-4000-8000-000000000004') <> 1 then
    raise exception 'unblock retry duplicated or omitted its audit';
  end if;
end;
$$;
select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000052', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000052","role":"authenticated"}', false);
set local role authenticated;
do $$
declare v_room record;
begin
  select * into v_room from public.get_my_creator_circle_room_access(
    current_setting('cosign.test.visibility_circle')::uuid);
  if v_room.room->>'visibility_revision'
      = current_setting('cosign.test.visibility_member_block_revision')
      or (select count(*) from public.list_creator_circle_messages(
        current_setting('cosign.test.visibility_circle')::uuid,
        current_setting('cosign.test.visibility_main_channel')::uuid)
        where body in ('Owner visibility revision QA message.',
          'Member visibility revision QA message.')) <> 2 then
    raise exception 'unblock did not revise member or restore both own messages';
  end if;
  perform pg_catalog.set_config('cosign.test.visibility_member_unblock_revision',
    v_room.room->>'visibility_revision', false);
end;
$$;
reset role;
do $$
begin
  if current_setting('cosign.test.visibility_owner_unblock_revision')
      = current_setting('cosign.test.visibility_member_unblock_revision') then
    raise exception 'participants received the same unblock revision';
  end if;
  if (select state from public.creator_circle_memberships
      where circle_id = current_setting('cosign.test.visibility_circle')::uuid
        and user_id = 'f0000000-0000-4000-8000-000000000051') <> 'member'
      or (select state from public.creator_circle_memberships
      where circle_id = current_setting('cosign.test.visibility_circle')::uuid
        and user_id = 'f0000000-0000-4000-8000-000000000052') <> 'member'
      or (select version from public.creator_circle_memberships
      where circle_id = current_setting('cosign.test.visibility_circle')::uuid
        and user_id = 'f0000000-0000-4000-8000-000000000051')::text
        <> current_setting('cosign.test.visibility_owner_membership_version')
      or (select version from public.creator_circle_memberships
      where circle_id = current_setting('cosign.test.visibility_circle')::uuid
        and user_id = 'f0000000-0000-4000-8000-000000000052')::text
        <> current_setting('cosign.test.visibility_member_membership_version') then
    raise exception 'block/unblock changed Circle membership state/version';
  end if;
end;
$$;

-- Verify the private revision FK cascades without touching Circle participants.
insert into auth.users (id) values ('fa000000-0000-4000-8000-000000000001');
insert into cosign_private.creator_circle_visibility_revisions (user_id,revision)
values ('fa000000-0000-4000-8000-000000000001',
  'fa000000-0000-4000-8000-000000000002');
delete from auth.users where id='fa000000-0000-4000-8000-000000000001';
do $$
begin
  if exists (select 1 from cosign_private.creator_circle_visibility_revisions
      where user_id='fa000000-0000-4000-8000-000000000001') then
    raise exception 'revision row did not cascade with its auth owner';
  end if;
end;
$$;

rollback;
select 'creator_circle_visibility_revision PASS' as result;

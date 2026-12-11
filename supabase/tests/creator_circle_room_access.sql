-- Run after the migration that adds get_my_creator_circle_room_access(uuid)
-- in the ordered disposable database. All fixture mutations roll back.
begin;

do $$
begin
  if has_function_privilege('anon',
        'public.get_my_creator_circle_room_access(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_creator_circle_room_access(uuid)', 'execute') then
    raise exception 'Circle room access RPC grants are wrong';
  end if;
end;
$$;

insert into auth.users (id) values
  ('e9100000-0000-4000-8000-000000000001'), -- owner
  ('e9100000-0000-4000-8000-000000000002'), -- moderator, then member
  ('e9100000-0000-4000-8000-000000000003'), -- member
  ('e9100000-0000-4000-8000-000000000004'), -- removed member
  ('e9100000-0000-4000-8000-000000000005'), -- nonmember
  ('e9100000-0000-4000-8000-000000000006'); -- incomplete Creator

insert into public.profiles (
  id, kind, handle, display_name, owner_user_id
) values
  ('e9200000-0000-4000-8000-000000000001', 'creator', 'room_access_owner',
    'Room Access Owner', 'e9100000-0000-4000-8000-000000000001'),
  ('e9200000-0000-4000-8000-000000000002', 'creator', 'room_access_manager',
    'Room Access Moderator', 'e9100000-0000-4000-8000-000000000002'),
  ('e9200000-0000-4000-8000-000000000003', 'creator', 'room_access_member',
    'Room Access Member', 'e9100000-0000-4000-8000-000000000003'),
  ('e9200000-0000-4000-8000-000000000004', 'creator', 'room_access_removed',
    'Room Access Removed', 'e9100000-0000-4000-8000-000000000004'),
  ('e9200000-0000-4000-8000-000000000005', 'creator', 'room_access_outsider',
    'Room Access Outsider', 'e9100000-0000-4000-8000-000000000005'),
  ('e9200000-0000-4000-8000-000000000006', 'creator', 'room_access_incomplete',
    'Room Access Incomplete', 'e9100000-0000-4000-8000-000000000006');

insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('e9100000-0000-4000-8000-000000000001', 'e9200000-0000-4000-8000-000000000001', 'complete'),
  ('e9100000-0000-4000-8000-000000000002', 'e9200000-0000-4000-8000-000000000002', 'complete'),
  ('e9100000-0000-4000-8000-000000000003', 'e9200000-0000-4000-8000-000000000003', 'complete'),
  ('e9100000-0000-4000-8000-000000000004', 'e9200000-0000-4000-8000-000000000004', 'complete'),
  ('e9100000-0000-4000-8000-000000000005', 'e9200000-0000-4000-8000-000000000005', 'complete'),
  ('e9100000-0000-4000-8000-000000000006', 'e9200000-0000-4000-8000-000000000006', 'in_progress');

insert into public.creator_circles (
  id, owner_user_id, name, focus, purpose, visibility, invite_policy, state
) values (
  'e9300000-0000-4000-8000-000000000001',
  'e9100000-0000-4000-8000-000000000001',
  'Room access regression', 'ugc',
  'Disposable room access and channel visibility fixture.',
  'private', 'managers_only', 'active'
);
insert into public.creator_circle_memberships (
  circle_id, user_id, role, state, version, joined_at
) values
  ('e9300000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-000000000001', 'owner', 'member', 1, now()),
  ('e9300000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-000000000002', 'moderator', 'member', 1, now()),
  ('e9300000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-000000000003', 'member', 'member', 1, now()),
  ('e9300000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-000000000004', 'member', 'member', 1, now()),
  ('e9300000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-000000000006', 'member', 'member', 1, now());
insert into public.creator_circle_channels (
  id, circle_id, name, kind, state, created_by_user_id, created_at
) values
  ('e9400000-0000-4000-8000-000000000001', 'e9300000-0000-4000-8000-000000000001', 'Main chat', 'main', 'active', 'e9100000-0000-4000-8000-000000000001', '2026-11-01 00:00:00+00'),
  ('e9400000-0000-4000-8000-000000000002', 'e9300000-0000-4000-8000-000000000001', 'Announcements', 'announcements', 'active', 'e9100000-0000-4000-8000-000000000001', '2026-11-01 00:00:01+00'),
  ('e9400000-0000-4000-8000-000000000003', 'e9300000-0000-4000-8000-000000000001', 'Weekly prompts', 'custom', 'active', 'e9100000-0000-4000-8000-000000000001', '2026-11-01 00:00:02+00'),
  ('e9400000-0000-4000-8000-000000000004', 'e9300000-0000-4000-8000-000000000001', 'Archived notes', 'custom', 'archived', 'e9100000-0000-4000-8000-000000000001', '2026-11-01 00:00:03+00');

select set_config('cosign.test.room_access_circle',
  'e9300000-0000-4000-8000-000000000001', true);

-- The current manager sees the closed-over room payload and archived channel;
-- normalize channel ordering while comparing exact row payloads.
select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.room_access_circle')::uuid;
  v_room jsonb;
  v_expected_room jsonb;
  v_channels jsonb;
  v_normalized_channels jsonb;
  v_expected_channels jsonb;
  v_viewer_role text;
begin
  select access.room, access.viewer_role, access.channels
    into v_room, v_viewer_role, v_channels
  from public.get_my_creator_circle_room_access(v_circle) access;
  select pg_catalog.to_jsonb(room_row) into v_expected_room
  from public.get_creator_circle_room(v_circle) room_row;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(channel_row)
      order by channel_row.channel_id), '[]'::jsonb)
    into v_expected_channels
  from public.list_creator_circle_channels(v_circle) channel_row;
  select coalesce(pg_catalog.jsonb_agg(entry.value order by entry.value ->> 'channel_id'), '[]'::jsonb)
    into v_normalized_channels
  from pg_catalog.jsonb_array_elements(v_channels) entry(value);

  if v_room is distinct from v_expected_room
      or v_room ->> 'circle_id' <> v_circle::text
      or v_room ->> 'state' <> 'active'
      or v_viewer_role <> 'moderator'
      or v_normalized_channels is distinct from v_expected_channels
      or pg_catalog.jsonb_array_length(v_channels) <> 4
      or not exists (select 1 from pg_catalog.jsonb_array_elements(v_channels) entry(value)
        where entry.value ->> 'channel_id' = 'e9400000-0000-4000-8000-000000000004'
          and entry.value ->> 'state' = 'archived') then
    raise exception 'moderator room/channel payload or archived visibility was wrong';
  end if;
end;
$$;
reset role;

-- A Circle owner demotes through the normal RPC; the next room read must use
-- the current member role and hide archived channels immediately.
select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.set_creator_circle_moderator(
  current_setting('cosign.test.room_access_circle')::uuid,
  'e9200000-0000-4000-8000-000000000002', false,
  'e9500000-0000-4000-8000-000000000001'
);
reset role;

select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.room_access_circle')::uuid;
  v_room jsonb;
  v_expected_room jsonb;
  v_channels jsonb;
  v_normalized_channels jsonb;
  v_expected_channels jsonb;
  v_viewer_role text;
begin
  select access.room, access.viewer_role, access.channels
    into v_room, v_viewer_role, v_channels
  from public.get_my_creator_circle_room_access(v_circle) access;
  select pg_catalog.to_jsonb(room_row) into v_expected_room
  from public.get_creator_circle_room(v_circle) room_row;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(channel_row)
      order by channel_row.channel_id), '[]'::jsonb)
    into v_expected_channels
  from public.list_creator_circle_channels(v_circle) channel_row;
  select coalesce(pg_catalog.jsonb_agg(entry.value order by entry.value ->> 'channel_id'), '[]'::jsonb)
    into v_normalized_channels
  from pg_catalog.jsonb_array_elements(v_channels) entry(value);

  if v_room is distinct from v_expected_room
      or v_viewer_role <> 'member'
      or v_normalized_channels is distinct from v_expected_channels
      or pg_catalog.jsonb_array_length(v_channels) <> 3
      or exists (select 1 from pg_catalog.jsonb_array_elements(v_channels) entry(value)
        where entry.value ->> 'channel_id' = 'e9400000-0000-4000-8000-000000000004') then
    raise exception 'demoted member retained moderator archived-channel visibility or stale role';
  end if;
end;
$$;
reset role;

-- The same account can read before the owner removes it, then must get 42501.
select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000004', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.get_my_creator_circle_room_access(
      current_setting('cosign.test.room_access_circle')::uuid)
    where viewer_role = 'member') then
    raise exception 'active member could not open the room before removal';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.remove_creator_circle_member(
  current_setting('cosign.test.room_access_circle')::uuid,
  'e9200000-0000-4000-8000-000000000004',
  'e9500000-0000-4000-8000-000000000003'
);
reset role;

-- Closed Circles remain readable by current members under the existing room
-- policy; closing does not turn channel access into public access.
select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.close_creator_circle(
  current_setting('cosign.test.room_access_circle')::uuid,
  'e9500000-0000-4000-8000-000000000002'
);
reset role;

select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000003', true);
set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.room_access_circle')::uuid;
  v_room jsonb;
  v_viewer_role text;
  v_channels jsonb;
begin
  select access.room, access.viewer_role, access.channels
    into v_room, v_viewer_role, v_channels
  from public.get_my_creator_circle_room_access(v_circle) access;
  if v_room is null or v_channels is null
      or v_room ->> 'state' <> 'closed'
      or v_viewer_role is distinct from 'member'
      or pg_catalog.jsonb_array_length(v_channels) <> 3 then
    raise exception 'current member could not read the closed Circle under normal channel scope';
  end if;
end;
$$;
reset role;

-- Removed, unrelated, and incomplete accounts cannot use this combined RPC.
select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000004', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.get_my_creator_circle_room_access(
      current_setting('cosign.test.room_access_circle')::uuid
    );
    raise exception 'removed membership was not explicitly denied';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000005', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.get_my_creator_circle_room_access(
      current_setting('cosign.test.room_access_circle')::uuid
    );
    raise exception 'outside membership was not explicitly denied';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'e9100000-0000-4000-8000-000000000006', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.get_my_creator_circle_room_access(
      current_setting('cosign.test.room_access_circle')::uuid
    );
    raise exception 'incomplete Creator was not explicitly denied';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if exists (
    select 1 from cosign_private.creator_credit_ledger_entries entry
    where entry.creator_user_id in (
      'e9100000-0000-4000-8000-000000000001',
      'e9100000-0000-4000-8000-000000000002',
      'e9100000-0000-4000-8000-000000000003',
      'e9100000-0000-4000-8000-000000000004',
      'e9100000-0000-4000-8000-000000000005',
      'e9100000-0000-4000-8000-000000000006'
    )
  ) then
    raise exception 'Circle room access fixture changed paid/reward ledger scope';
  end if;
end;
$$;

rollback;
select 'creator_circle_room_access PASS' as result;

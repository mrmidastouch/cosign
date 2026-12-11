-- Run after 20261125001600 on a disposable database. All fixture data rolls back.
begin;

insert into auth.users (id) values
  ('f8000000-0000-4000-8000-000000000001'),
  ('f8000000-0000-4000-8000-000000000002'),
  ('f8000000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f8100000-0000-4000-8000-000000000001', 'creator', 'joined_circle_owner', 'Joined Circle Owner', 'f8000000-0000-4000-8000-000000000001'),
  ('f8100000-0000-4000-8000-000000000002', 'creator', 'joined_circle_member', 'Joined Circle Member', 'f8000000-0000-4000-8000-000000000002'),
  ('f8100000-0000-4000-8000-000000000003', 'creator', 'joined_circle_outsider', 'Joined Circle Outsider', 'f8000000-0000-4000-8000-000000000003');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete'
from public.profiles
where id in (
  'f8100000-0000-4000-8000-000000000001',
  'f8100000-0000-4000-8000-000000000002',
  'f8100000-0000-4000-8000-000000000003'
);

-- Three older private Circles sort behind 100 newer public Circles. All
-- memberships use the same joined_at, forcing the cursor to use both keys.
with fixtures as (
  select n, ('f8200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid as circle_id
  from generate_series(1, 103) as n
), circles as (
  insert into public.creator_circles (id, owner_user_id, name, focus, purpose, visibility, created_at)
  select circle_id, 'f8000000-0000-4000-8000-000000000001', 'Joined Circle ' || n,
    'ugc', 'Disposable joined Circle fixture.', case when n <= 3 then 'private' else 'public' end,
    case when n <= 3 then timestamptz '2026-10-01 09:00:00+00' else timestamptz '2026-10-02 09:00:00+00' end
  from fixtures
  returning id, owner_user_id
)
insert into public.creator_circle_memberships (circle_id, user_id, role, state, joined_at)
select id, owner_user_id, 'owner', 'member', '2026-10-03 09:00:00+00' from circles
union all
select id, 'f8000000-0000-4000-8000-000000000002'::uuid,
  case when id = 'f8200000-0000-4000-8000-000000000001' then 'moderator' else 'member' end,
  'member', timestamptz '2026-10-03 09:00:00+00' from circles;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.close_creator_circle('f8200000-0000-4000-8000-000000000002',
  'f8300000-0000-4000-8000-000000000001');
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_old_private constant uuid := 'f8200000-0000-4000-8000-000000000001';
  v_old_closed constant uuid := 'f8200000-0000-4000-8000-000000000002';
  v_old_other constant uuid := 'f8200000-0000-4000-8000-000000000003';
  v_before_at timestamptz;
  v_before_id uuid;
  v_page_size integer;
  v_page_ids uuid[];
  v_page_dates timestamptz[];
  v_expected uuid[];
  v_seen uuid[] := '{}';
  v_last_page integer;
begin
  if (select count(*) from public.list_my_creator_circles(100)) <> 100
    or exists (select 1 from public.list_my_creator_circles(100)
      where circle_id in (v_old_private, v_old_closed, v_old_other)) then
    raise exception 'fixture did not exercise the original directory cap';
  end if;

  select array_agg(('f8200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid order by n desc)
  into v_expected from generate_series(1, 103) as n;

  for v_page in 1..6 loop
    select array_agg(circle_id order by ordinality), array_agg(joined_at order by ordinality)
    into v_page_ids, v_page_dates
    from public.list_my_joined_creator_circle_page(v_before_at, v_before_id, 21) with ordinality;
    v_page_size := cardinality(v_page_ids);
    if v_page_size is distinct from (case when v_page < 6 then 21 else 3 end) then
      raise exception 'joined page % did not return the expected rows and lookahead', v_page;
    end if;
    v_last_page := least(v_page_size, 20);
    v_seen := v_seen || v_page_ids[1:v_last_page];
    v_before_at := v_page_dates[v_last_page];
    v_before_id := v_page_ids[v_last_page];
  end loop;

  if v_seen is distinct from v_expected
    or exists (select 1 from public.list_my_joined_creator_circle_page(v_before_at, v_before_id, 21)) then
    raise exception 'joined pagination skipped, repeated, or misordered a Circle';
  end if;
  if not exists (select 1 from public.list_my_joined_creator_circle_page(
      '2026-10-03 09:00:00+00', 'f8200000-0000-4000-8000-000000000004', 3)
    where circle_id = v_old_private and state = 'active' and visibility = 'private'
      and my_state = 'member' and my_role = 'moderator' and not can_join)
    or not exists (select 1 from public.list_my_joined_creator_circle_page(
      '2026-10-03 09:00:00+00', 'f8200000-0000-4000-8000-000000000004', 3)
    where circle_id = v_old_closed and state = 'closed' and visibility = 'private'
      and my_state = 'member' and my_role = 'member' and not can_join) then
    raise exception 'the tail page lost private or closed membership metadata';
  end if;
  if not exists (select 1 from public.get_creator_circle_room(v_old_private)
      where circle_id = v_old_private and state = 'active' and visibility = 'private' and member_count = 2)
    or not exists (select 1 from public.get_creator_circle_room(v_old_closed)
      where circle_id = v_old_closed and state = 'closed' and visibility = 'private' and member_count = 2)
    or not exists (select 1 from public.list_creator_circle_members(v_old_private, 500)
      where profile_id = 'f8100000-0000-4000-8000-000000000002' and role = 'moderator')
    or not exists (select 1 from public.list_creator_circle_members(v_old_closed, 500)
      where profile_id = 'f8100000-0000-4000-8000-000000000002' and role = 'member') then
    raise exception 'an exact room or member lookup lost the account’s authorized private membership';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000003', true);
set local role authenticated;
do $$
declare
  v_circle_id uuid;
begin
  if exists (select 1 from public.list_my_joined_creator_circle_page()) then
    raise exception 'an unrelated Creator received another account’s memberships';
  end if;
  foreach v_circle_id in array array[
    'f8200000-0000-4000-8000-000000000001'::uuid,
    'f8200000-0000-4000-8000-000000000002'::uuid
  ] loop
    begin
      perform * from public.get_creator_circle_room(v_circle_id);
      raise exception 'an unrelated Creator read a private Circle room';
    exception when insufficient_privilege then
      if sqlerrm <> 'creator_circle_unavailable' then raise; end if;
    end;
    begin
      perform * from public.list_creator_circle_members(v_circle_id, 500);
      raise exception 'an unrelated Creator read a private Circle member list';
    exception when insufficient_privilege then
      if sqlerrm <> 'creator_circle_members_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.remove_creator_circle_member('f8200000-0000-4000-8000-000000000003',
  'f8100000-0000-4000-8000-000000000002', 'f8300000-0000-4000-8000-000000000002');
reset role;

select set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_removed constant uuid := 'f8200000-0000-4000-8000-000000000003';
begin
  if exists (select 1 from public.list_my_joined_creator_circle_page(
      '2026-10-03 09:00:00+00', 'f8200000-0000-4000-8000-000000000004', 3) where circle_id = v_removed) then
    raise exception 'a removed membership remained in the joined list';
  end if;
  begin
    perform * from public.get_creator_circle_room(v_removed);
    raise exception 'a removed member still read the private room';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_unavailable' then raise; end if;
  end;
  begin
    perform * from public.list_creator_circle_members(v_removed, 500);
    raise exception 'a removed member still read the private member list';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_members_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'creator_joined_circle_access PASS' as result;

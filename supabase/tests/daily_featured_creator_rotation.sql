-- Disposable PostgreSQL contract for Creator-opt-in, fair daily discovery.
begin;

do $$
begin
  if has_function_privilege('anon',
      'public.get_my_daily_featured_preference()', 'execute')
      or has_function_privilege('anon',
        'public.set_my_daily_featured_preference(boolean)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_daily_featured_preference()', 'execute')
      or not has_function_privilege('authenticated',
        'public.set_my_daily_featured_preference(boolean)', 'execute')
      or not has_function_privilege('anon',
        'public.list_daily_featured_creators()', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.list_daily_featured_creators_for_day(date)', 'execute')
      or has_table_privilege('authenticated',
        'cosign_private.creator_daily_featured_preferences', 'select,insert,update,delete') then
    raise exception 'daily feature grants expose private preferences or deny public cards';
  end if;
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_daily_featured_preferences'::regclass) then
    raise exception 'Creator daily feature preferences do not have RLS enabled';
  end if;
end;
$$;

insert into auth.users (id) values
  ('a8100000-0000-4000-8000-000000000001'),
  ('a8100000-0000-4000-8000-000000000002'),
  ('a8100000-0000-4000-8000-000000000003'),
  ('a8100000-0000-4000-8000-000000000004'),
  ('a8100000-0000-4000-8000-000000000005'),
  ('a8100000-0000-4000-8000-000000000006'),
  ('a8100000-0000-4000-8000-000000000007'),
  ('a8100000-0000-4000-8000-000000000008');

insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at, bio
) values
  ('a8200000-0000-4000-8000-000000000001','creator','rotation_creator_1','Rotation Creator 1','a8100000-0000-4000-8000-000000000001',pg_catalog.now(),'A public Creator profile.'),
  ('a8200000-0000-4000-8000-000000000002','creator','rotation_creator_2','Rotation Creator 2','a8100000-0000-4000-8000-000000000002',pg_catalog.now(),'A public Creator profile.'),
  ('a8200000-0000-4000-8000-000000000003','creator','rotation_creator_3','Rotation Creator 3','a8100000-0000-4000-8000-000000000003',pg_catalog.now(),'A public Creator profile.'),
  ('a8200000-0000-4000-8000-000000000004','creator','rotation_creator_4','Rotation Creator 4','a8100000-0000-4000-8000-000000000004',pg_catalog.now(),'A public Creator profile.'),
  ('a8200000-0000-4000-8000-000000000005','creator','rotation_creator_5','Rotation Creator 5','a8100000-0000-4000-8000-000000000005',pg_catalog.now(),'A public Creator profile.'),
  ('a8200000-0000-4000-8000-000000000006','creator','rotation_unpublished','Unpublished Creator','a8100000-0000-4000-8000-000000000006',null,'Not public yet.'),
  ('a8200000-0000-4000-8000-000000000007','brand','rotation_brand','Brand Profile','a8100000-0000-4000-8000-000000000007',pg_catalog.now(),'A Brand profile.'),
  ('a8200000-0000-4000-8000-000000000008','creator','rotation_creator_6','Rotation Creator 6','a8100000-0000-4000-8000-000000000008',pg_catalog.now(),'A public Creator profile.');

insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('a8100000-0000-4000-8000-000000000001','a8200000-0000-4000-8000-000000000001','complete'),
  ('a8100000-0000-4000-8000-000000000002','a8200000-0000-4000-8000-000000000002','complete'),
  ('a8100000-0000-4000-8000-000000000003','a8200000-0000-4000-8000-000000000003','complete'),
  ('a8100000-0000-4000-8000-000000000004','a8200000-0000-4000-8000-000000000004','complete'),
  ('a8100000-0000-4000-8000-000000000005','a8200000-0000-4000-8000-000000000005','complete'),
  ('a8100000-0000-4000-8000-000000000006','a8200000-0000-4000-8000-000000000006','complete'),
  ('a8100000-0000-4000-8000-000000000008','a8200000-0000-4000-8000-000000000008','complete');

insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches, creative_signature,
  work_example_urls
)
select profile.id, 'Experienced Creator', array['ugc'], array['beauty'],
  array['storytelling','editing','voiceover'], array['https://example.com/work']
from public.profiles profile
where profile.id between 'a8200000-0000-4000-8000-000000000001'::uuid
  and 'a8200000-0000-4000-8000-000000000006'::uuid
   or profile.id = 'a8200000-0000-4000-8000-000000000008';

-- A new Creator starts opted out; the owner may opt in through the RPC only.
select set_config('request.jwt.claim.sub',
  'a8100000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
begin
  if public.get_my_daily_featured_preference() then
    raise exception 'new Creator was opted into public discovery by default';
  end if;
end;
$$;
select public.set_my_daily_featured_preference(true);
do $$
begin
  if not public.get_my_daily_featured_preference() then
    raise exception 'Creator opt-in did not persist';
  end if;
end;
$$;
reset role;

-- Complete published Creators opt in explicitly. The unpublished account is
-- intentionally opted in too, but must not appear in the public projection.
insert into cosign_private.creator_daily_featured_preferences (
  owner_user_id, profile_id, opted_in
) values
  ('a8100000-0000-4000-8000-000000000002','a8200000-0000-4000-8000-000000000002',true),
  ('a8100000-0000-4000-8000-000000000003','a8200000-0000-4000-8000-000000000003',true),
  ('a8100000-0000-4000-8000-000000000004','a8200000-0000-4000-8000-000000000004',true),
  ('a8100000-0000-4000-8000-000000000005','a8200000-0000-4000-8000-000000000005',true),
  ('a8100000-0000-4000-8000-000000000006','a8200000-0000-4000-8000-000000000006',true),
  ('a8100000-0000-4000-8000-000000000008','a8200000-0000-4000-8000-000000000008',true);

set role anon;
do $$
declare v_count integer;
begin
  select count(*) into v_count from public.list_daily_featured_creators();
  if v_count <> 3 or exists (
      select 1 from public.list_daily_featured_creators()
      where creator_handle = 'rotation_unpublished'
  ) then
    raise exception 'public feature list was not limited to three published opted-in Creators';
  end if;
end;
$$;
reset role;

-- Across six consecutive days, a one-slot advance gives each of six opted-in
-- Creators exactly three appearances. Adjacent days share two of three cards,
-- so the same two fixed trios cannot alternate indefinitely.
do $$
declare
  v_day integer;
  v_overlap integer;
begin
  for v_day in 0..5 loop
    select pg_catalog.count(*) into v_overlap
    from cosign_private.list_daily_featured_creators_for_day(
        date '2026-10-28' + v_day
      ) today
    join cosign_private.list_daily_featured_creators_for_day(
        date '2026-10-29' + v_day
      ) tomorrow using (creator_handle);
    if v_overlap <> 2 then
      raise exception 'daily rotation must advance one Creator at a time; adjacent overlap was %', v_overlap;
    end if;
  end loop;

  if exists (
    select cohort.creator_handle
    from (values
      ('rotation_creator_1'), ('rotation_creator_2'),
      ('rotation_creator_3'), ('rotation_creator_4'),
      ('rotation_creator_5'), ('rotation_creator_6')
    ) cohort(creator_handle)
    cross join lateral (
      select pg_catalog.count(*) as appearances
      from pg_catalog.generate_series(0, 5) as offsets(day)
      cross join lateral cosign_private.list_daily_featured_creators_for_day(
        date '2026-10-28' + offsets.day
      ) featured
      where featured.creator_handle = cohort.creator_handle
    ) totals
    where totals.appearances <> 3
  ) then
    raise exception 'daily rotation did not give each six-Creator cohort member equal exposure';
  end if;
end;
$$;

-- An owner can opt out immediately. Unpublished profiles never enter the
-- public Creator feature list.
select set_config('request.jwt.claim.sub',
  'a8100000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
begin
  perform public.set_my_daily_featured_preference(false);
end;
$$;
do $$
begin
  if public.get_my_daily_featured_preference() then
    raise exception 'Creator could not opt out';
  end if;
end;
$$;
reset role;
set role anon;
do $$
begin
  if exists (select 1 from public.list_daily_featured_creators()
      where creator_handle = 'rotation_creator_1')
      or (select count(*) from public.list_daily_featured_creators()) <> 3 then
    raise exception 'opted-out Creator remained in the public list';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'a8100000-0000-4000-8000-000000000007', false);
set role authenticated;
do $$
begin
  begin
    perform public.set_my_daily_featured_preference(true);
    raise exception 'Brand was allowed to opt into the Creator rotation';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_profile_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;


-- Run after identity_access_performance.sql in a disposable test database.
do $$
begin
  if (select count(*) from pg_catalog.pg_policies
      where schemaname = 'public' and tablename = 'profiles' and cmd = 'SELECT') <> 2 then
    raise exception 'profiles should have one policy per client role';
  end if;
  if not exists (
    select 1 from pg_catalog.pg_indexes
    where schemaname = 'public'
      and tablename = 'brand_workspaces'
      and indexname = 'brand_workspaces_owner_resume_idx'
      and indexdef like '%(created_by_user_id, id)%'
  ) then
    raise exception 'owner resume index is missing';
  end if;
  if has_column_privilege('anon', 'public.profiles', 'owner_user_id', 'select')
     or has_column_privilege('authenticated', 'public.profiles', 'owner_user_id', 'select') then
    raise exception 'profile owner UUID became directly readable';
  end if;
end;
$$;

-- Keep an owner subject in the local claim while switching to anon. Anon must
-- still not gain that owner's unpublished profile through the policy.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role anon;
do $$
begin
  if exists (select 1 from public.profiles where published_at is null) then
    raise exception 'anon profile visibility changed with a stray user claim';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.profiles where published_at is null) <> 1
     or not exists (
       select 1 from public.profiles
       where id = '10000000-0000-0000-0000-000000000002'
     ) then
    raise exception 'brand owner private profile visibility changed';
  end if;
  if (select count(*) from public.brand_workspaces
      where created_by_user_id = '00000000-0000-0000-0000-000000000002') <> 1 then
    raise exception 'brand owner resume lookup failed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.profiles where published_at is null) then
    raise exception 'unrelated user saw an unpublished profile';
  end if;
  if (select count(*) from public.brand_workspaces
      where created_by_user_id = '00000000-0000-0000-0000-000000000002') <> 0 then
    raise exception 'unrelated user saw a brand workspace';
  end if;
end;
$$;
reset role;

select 'identity_access_performance PASS' as result;

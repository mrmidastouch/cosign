-- Run after the identity, signup, and anonymous-execute repair migrations.
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000005'),
  ('00000000-0000-0000-0000-000000000006'),
  ('f0000000-0000-0000-0000-000000000007');

do $$
begin
  if has_function_privilege('anon', 'public.begin_creator_signup(text,text)', 'execute') then
    raise exception 'anon can call creator signup';
  end if;
  if has_function_privilege('anon', 'public.begin_brand_signup(text,text)', 'execute') then
    raise exception 'anon can call brand signup';
  end if;
  if not has_function_privilege('authenticated', 'public.begin_creator_signup(text,text)', 'execute') then
    raise exception 'authenticated cannot call creator signup';
  end if;
  if not has_function_privilege('authenticated', 'public.begin_brand_signup(text,text)', 'execute') then
    raise exception 'authenticated cannot call brand signup';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
declare
  v_first uuid;
  v_retry uuid;
begin
  v_first := public.begin_creator_signup('new_creator', 'New Creator');
  v_retry := public.begin_creator_signup('ignored_on_retry', 'Ignored on Retry');
  if v_first <> v_retry then
    raise exception 'creator signup retry was not idempotent';
  end if;
  if (select count(*) from public.creator_accounts) <> 1 then
    raise exception 'new creator cannot read its own account';
  end if;
  if (select handle from public.profiles where id = v_first) <> 'new_creator' then
    raise exception 'creator signup did not reserve requested handle';
  end if;
  declare
    v_role_conflict boolean := false;
  begin
    begin
      perform public.begin_brand_signup('creator_second_role', 'Unexpected Brand');
    exception when sqlstate 'P0001' then
      if sqlerrm <> 'account_role_conflict' then raise; end if;
      v_role_conflict := true;
    end;
    if not v_role_conflict then
      raise exception 'Creator account was also assigned Brand access';
    end if;
  end;
  begin
    insert into public.creator_accounts (user_id, profile_id)
      values ('00000000-0000-0000-0000-000000000006', v_first);
    raise exception 'client directly inserted creator account';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.profiles
      where owner_user_id = '00000000-0000-0000-0000-000000000005') <> 1
      or (select count(*) from public.creator_accounts
          where user_id = '00000000-0000-0000-0000-000000000005') <> 1
      or exists (select 1 from public.brand_workspaces
                 where created_by_user_id = '00000000-0000-0000-0000-000000000005') then
    raise exception 'rejected cross-role signup left partial Brand records';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_first uuid;
  v_retry uuid;
  v_profile_id uuid;
begin
  begin
    perform public.begin_brand_signup('NEW_CREATOR', 'Collision');
    raise exception 'cross-role handle collision was accepted';
  exception when unique_violation then null;
  end;
  if (select count(*) from public.brand_workspaces
      where created_by_user_id = auth.uid()) <> 0 then
    raise exception 'failed brand signup left a partial workspace';
  end if;

  v_first := public.begin_brand_signup('new_brand', 'New Brand');
  v_retry := public.begin_brand_signup('NEW_BRAND', 'Retry Brand');
  if v_first <> v_retry then
    raise exception 'brand signup retry was not idempotent';
  end if;
  if (select count(*) from public.brand_workspaces
      where created_by_user_id = auth.uid()) <> 1 then
    raise exception 'brand owner cannot read its own workspace';
  end if;
  select profile_id into v_profile_id
    from public.brand_workspaces
    where id = v_first and created_by_user_id = auth.uid();
  if v_profile_id is null then
    raise exception 'brand signup workspace has no readable profile ID';
  end if;
  if (select kind from public.profiles where id = v_profile_id) <> 'brand' then
    raise exception 'brand signup workspace points to the wrong profile kind';
  end if;
  if (select role from public.brand_memberships where workspace_id = v_first) <> 'owner' then
    raise exception 'brand owner membership not created';
  end if;

  perform public.begin_brand_signup('second_brand', 'Second Brand');
  if (select count(*) from public.brand_workspaces
      where created_by_user_id = auth.uid()) <> 2 then
    raise exception 'Brand account could not create a second workspace';
  end if;

  declare
    v_role_conflict boolean := false;
  begin
    begin
      perform public.begin_creator_signup('brand_second_role', 'Unexpected Creator');
    exception when sqlstate 'P0001' then
      if sqlerrm <> 'account_role_conflict' then raise; end if;
      v_role_conflict := true;
    end;
    if not v_role_conflict then
      raise exception 'Brand account was also assigned Creator access';
    end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.profiles
      where owner_user_id = '00000000-0000-0000-0000-000000000006') <> 2
      or (select count(*) from public.brand_workspaces
          where created_by_user_id = '00000000-0000-0000-0000-000000000006') <> 2
      or exists (select 1 from public.creator_accounts
                 where user_id = '00000000-0000-0000-0000-000000000006')
      or exists (select 1 from public.profiles
                 where owner_user_id = '00000000-0000-0000-0000-000000000006'
                   and handle = 'brand_second_role') then
    raise exception 'rejected cross-role signup left partial Creator records';
  end if;
  if exists (select 1 from public.profiles
             where owner_user_id = '00000000-0000-0000-0000-000000000006'
               and handle = 'NEW_CREATOR') then
    raise exception 'failed handle collision left a partial profile';
  end if;
end;
$$;

-- Revoking workspace access does not change a user's Brand account assignment.
insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
select workspace.id, 'f0000000-0000-0000-0000-000000000007', 'member', now()
from public.brand_workspaces workspace
where workspace.created_by_user_id = '00000000-0000-0000-0000-000000000006'
order by workspace.created_at
limit 1;

select set_config('request.jwt.claim.sub', 'f0000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
declare
  v_role_conflict boolean := false;
begin
  begin
    perform public.begin_creator_signup('revoked_brand_member', 'Unexpected Creator');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_role_conflict := true;
  end;
  if not v_role_conflict then
    raise exception 'revoked Brand membership was allowed to create a Creator account';
  end if;
  if exists (select 1 from public.profiles
             where handle = 'revoked_brand_member')
      or exists (select 1 from public.creator_accounts
                 where user_id = 'f0000000-0000-0000-0000-000000000007') then
    raise exception 'rejected revoked-member signup left partial Creator records';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action in ('creator_signup_started', 'brand_signup_started')) <> 3 then
    raise exception 'signup events missing or duplicated';
  end if;
end;
$$;

select 'begin_signup PASS' as result;

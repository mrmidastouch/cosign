-- Run after the identity, signup, and anonymous-execute repair migrations.
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000005'),
  ('00000000-0000-0000-0000-000000000006');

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
  begin
    insert into public.creator_accounts (user_id, profile_id)
      values ('00000000-0000-0000-0000-000000000006', v_first);
    raise exception 'client directly inserted creator account';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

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
  if (select count(*) from public.brand_workspaces) <> 0 then
    raise exception 'failed brand signup left a partial workspace';
  end if;

  v_first := public.begin_brand_signup('new_brand', 'New Brand');
  v_retry := public.begin_brand_signup('NEW_BRAND', 'Retry Brand');
  if v_first <> v_retry then
    raise exception 'brand signup retry was not idempotent';
  end if;
  if (select count(*) from public.brand_workspaces) <> 1 then
    raise exception 'brand owner cannot read its own workspace';
  end if;
  select profile_id into v_profile_id
    from public.brand_workspaces where id = v_first;
  if v_profile_id is null then
    raise exception 'brand signup workspace has no readable profile ID';
  end if;
  if (select kind from public.profiles where id = v_profile_id) <> 'brand' then
    raise exception 'brand signup workspace points to the wrong profile kind';
  end if;
  if (select role from public.brand_memberships where workspace_id = v_first) <> 'owner' then
    raise exception 'brand owner membership not created';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action in ('creator_signup_started', 'brand_signup_started')) <> 2 then
    raise exception 'signup events missing or duplicated';
  end if;
end;
$$;

select 'begin_signup PASS' as result;

-- Run only after migration 20260929061710_prevent_cross_role_signup.sql.

select set_config(
  'cosign.test.signup_event_count',
  (select count(*)::text from public.audit_events
   where action in ('creator_signup_started', 'brand_signup_started')),
  false
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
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
$$;
reset role;

do $$
begin
  if (select count(*) from public.profiles
      where owner_user_id = '00000000-0000-0000-0000-000000000005') <> 1
      or (select count(*) from public.creator_accounts
          where user_id = '00000000-0000-0000-0000-000000000005') <> 1
      or exists (select 1 from public.brand_workspaces
                 where created_by_user_id = '00000000-0000-0000-0000-000000000005')
      or exists (select 1 from public.profiles
                 where handle = 'creator_second_role') then
    raise exception 'rejected Creator-to-Brand signup left partial records';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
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
                   and handle in ('brand_second_role', 'NEW_CREATOR')) then
    raise exception 'rejected Brand-to-Creator signup left partial records';
  end if;
  if exists (select 1 from public.profiles
             where owner_user_id = '00000000-0000-0000-0000-000000000006'
               and handle = 'NEW_CREATOR') then
    raise exception 'failed handle collision left a partial profile';
  end if;
end;
$$;

-- Revoking the workspace grant still preserves the user's historical Brand role.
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
  if exists (select 1 from public.profiles where handle = 'revoked_brand_member')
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
      where action in ('creator_signup_started', 'brand_signup_started'))
      <> current_setting('cosign.test.signup_event_count')::integer then
    raise exception 'a rejected role signup created a signup audit event';
  end if;
end;
$$;

select 'begin_signup_role_guard PASS' as result;

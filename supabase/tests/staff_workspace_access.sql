-- Run after migration 20260929061716_staff_workspace_access.sql.
insert into auth.users (id) values
  ('fa000000-0000-0000-0000-000000000001'),
  ('fa000000-0000-0000-0000-000000000002');

do $$
begin
  if has_function_privilege('anon', 'public.has_current_staff_account()', 'execute')
      or has_function_privilege('service_role', 'public.has_current_staff_account()', 'execute')
      or not has_function_privilege('authenticated', 'public.has_current_staff_account()', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.staff_accounts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.staff_accounts', 'insert')
      or has_table_privilege('authenticated', 'cosign_private.staff_accounts', 'update')
      or has_table_privilege('authenticated', 'cosign_private.staff_accounts', 'delete')
      or has_table_privilege('service_role', 'cosign_private.staff_accounts', 'select')
      or has_table_privilege('service_role', 'cosign_private.staff_accounts', 'insert')
      or has_table_privilege('service_role', 'cosign_private.staff_accounts', 'update')
      or has_table_privilege('service_role', 'cosign_private.staff_accounts', 'delete') then
    raise exception 'Staff identity API or table grants are too broad';
  end if;
end;
$$;

-- Existing Creator and Brand identities cannot be promoted to Staff.
do $$
declare
  v_conflict boolean := false;
begin
  begin
    insert into cosign_private.staff_accounts (user_id)
      values ('00000000-0000-0000-0000-000000000005');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'Creator identity was assigned Staff access'; end if;
  v_conflict := false;
  begin
    insert into cosign_private.staff_accounts (user_id)
      values ('00000000-0000-0000-0000-000000000006');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'Brand identity was assigned Staff access'; end if;
end;
$$;

-- Trusted provisioning creates an isolated Staff identity.
insert into cosign_private.staff_accounts (user_id)
  values ('fa000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_conflict boolean := false;
  v_table_denied boolean := false;
begin
  if not public.has_current_staff_account() then
    raise exception 'Staff account did not resolve for its authenticated user';
  end if;
  begin
    perform * from cosign_private.staff_accounts;
    raise exception 'authenticated client read private Staff identity rows';
  exception when insufficient_privilege then
    v_table_denied := true;
  end;
  if not v_table_denied then raise exception 'Staff table read was not denied'; end if;
  begin
    perform public.begin_creator_signup('staff_creator_signup', 'Staff Creator');
    raise exception 'Staff account created a Creator identity';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'Staff-to-Creator signup was not rejected'; end if;
  v_conflict := false;
  begin
    perform public.begin_brand_signup('staff_brand_signup', 'Staff Brand');
    raise exception 'Staff account created a Brand identity';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'Staff-to-Brand signup was not rejected'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  if public.has_current_staff_account() then
    raise exception 'non-Staff account resolved Staff access';
  end if;
end;
$$;
reset role;

do $$
begin
  if exists (select 1 from public.profiles where handle in ('staff_creator_signup', 'staff_brand_signup'))
      or exists (select 1 from public.creator_accounts where user_id = 'fa000000-0000-0000-0000-000000000001')
      or exists (select 1 from public.brand_memberships where user_id = 'fa000000-0000-0000-0000-000000000001') then
    raise exception 'rejected Staff signup left partial role records';
  end if;
end;
$$;

-- Revocation and reactivation take effect immediately without JWT role claims.
update cosign_private.staff_accounts
  set revoked_at = now()
  where user_id = 'fa000000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if public.has_current_staff_account() then
    raise exception 'revoked Staff account retained section access';
  end if;
end;
$$;
reset role;
update cosign_private.staff_accounts
  set revoked_at = null
  where user_id = 'fa000000-0000-0000-0000-000000000001';

do $$
begin
  if (select count(*) from public.audit_events where subject_type = 'staff_account'
      and subject_id = 'fa000000-0000-0000-0000-000000000001'
      and action = 'staff_account_granted') <> 2
      or (select count(*) from public.audit_events where subject_type = 'staff_account'
          and subject_id = 'fa000000-0000-0000-0000-000000000001'
          and action = 'staff_account_revoked') <> 1 then
    raise exception 'Staff grant and revocation changes were not audited';
  end if;
end;
$$;
select 'staff_workspace_access PASS' as result;

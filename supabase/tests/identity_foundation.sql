-- Run after local_auth_stub.sql and the identity migration in a disposable DB.
-- Assertions cover the isolation and invariants that onboarding relies on.
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003'),
  ('00000000-0000-0000-0000-000000000004');

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('10000000-0000-0000-0000-000000000001', 'creator', 'creator_one', 'Creator One', '00000000-0000-0000-0000-000000000001', now()),
  ('10000000-0000-0000-0000-000000000002', 'brand', 'brand_one', 'Brand One', '00000000-0000-0000-0000-000000000002', null);
insert into public.creator_accounts (user_id, profile_id) values
  ('00000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001');
insert into public.brand_workspaces (id, profile_id, created_by_user_id, contact_email) values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'brand@example.test');
insert into public.brand_memberships (workspace_id, user_id, role) values
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'owner'),
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'member');

do $$
begin
  begin
    insert into public.profiles (kind, handle, display_name, owner_user_id)
      values ('creator', 'CREATOR_ONE', 'Duplicate', '00000000-0000-0000-0000-000000000004');
    raise exception 'case-insensitive handle uniqueness failed';
  exception when unique_violation then null;
  end;
  begin
    insert into public.profiles (kind, handle, display_name, owner_user_id)
      values ('creator', 'BRAND_ONE', 'Cross-role duplicate', '00000000-0000-0000-0000-000000000004');
    raise exception 'Creator and Brand handles must share one case-insensitive namespace';
  exception when unique_violation then null;
  end;
  begin
    insert into public.creator_accounts (user_id, profile_id)
      values ('00000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000002');
    raise exception 'creator account accepted brand profile or wrong owner';
  exception when foreign_key_violation then null;
  end;
end;
$$;

set role anon;
do $$
begin
  if (select count(*) from public.profiles) <> 1 then
    raise exception 'anon must see only published profiles';
  end if;
  if has_column_privilege(current_user, 'public.profiles', 'owner_user_id', 'select') then
    raise exception 'owner auth UUID exposed to anon';
  end if;
  if has_table_privilege(current_user, 'public.audit_events', 'select') then
    raise exception 'audit events exposed to anon';
  end if;
  begin
    insert into public.profiles (kind, handle, display_name, owner_user_id)
      values ('creator', 'unauthorized', 'Unauthorized', '00000000-0000-0000-0000-000000000004');
    raise exception 'anon created profile';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.profiles) <> 1 then
    raise exception 'creator must not see unpublished brand profile';
  end if;
  if (select count(*) from public.creator_accounts) <> 1 then
    raise exception 'creator account owner read failed';
  end if;
  if (select count(*) from public.brand_workspaces) <> 0 then
    raise exception 'creator saw brand workspace';
  end if;
  if has_column_privilege(current_user, 'public.profiles', 'owner_user_id', 'select') then
    raise exception 'owner auth UUID exposed to authenticated';
  end if;
  begin
    insert into public.user_preferences (user_id, appearance)
      values ('00000000-0000-0000-0000-000000000002', 'dark');
    raise exception 'creator wrote another user preference';
  exception when insufficient_privilege then null;
  end;
end;
$$;
insert into public.user_preferences (user_id, appearance)
  values ('00000000-0000-0000-0000-000000000001', 'dark');
insert into public.user_preferences (user_id, appearance)
  values ('00000000-0000-0000-0000-000000000001', 'light')
  on conflict (user_id) do update set appearance = excluded.appearance;
do $$
begin
  if (select appearance from public.user_preferences
      where user_id = auth.uid()) <> 'light' then
    raise exception 'owner appearance upsert did not persist';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.profiles) <> 2 then
    raise exception 'brand owner must see own unpublished profile';
  end if;
  if (select count(*) from public.brand_workspaces) <> 1 then
    raise exception 'brand owner workspace read failed';
  end if;
  if (select count(*) from public.brand_memberships) <> 1 then
    raise exception 'brand owner must see only own membership';
  end if;
  if (select count(*) from public.user_preferences) <> 0 then
    raise exception 'brand owner saw creator preference';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.brand_workspaces) <> 1 then
    raise exception 'active member workspace read failed';
  end if;
end;
$$;
reset role;
update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000003';
set role authenticated;
do $$
begin
  if (select count(*) from public.brand_workspaces) <> 0 then
    raise exception 'revoked member still sees workspace';
  end if;
  if (select count(*) from public.brand_memberships) <> 1 then
    raise exception 'member should see own revoked membership status';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.brand_workspaces) <> 0 then
    raise exception 'outsider saw brand workspace';
  end if;
  if (select count(*) from public.creator_accounts) <> 0 then
    raise exception 'outsider saw creator account';
  end if;
  if (select count(*) from public.user_preferences) <> 0 then
    raise exception 'outsider saw user preference';
  end if;
  update public.user_preferences set appearance = 'dark';
  if found then
    raise exception 'outsider changed user preference';
  end if;
  if has_table_privilege(current_user, 'public.audit_events', 'insert') then
    raise exception 'authenticated client can insert audit events';
  end if;
end;
$$;
reset role;

select 'identity_foundation PASS' as result;

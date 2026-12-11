-- Run after 20261024000100_brand_workspace_team_members.sql on a disposable DB.
-- Covers owner-only reads/actions, invitation delivery/acceptance, role and
-- membership versioning, verified-email binding, and the last-owner invariant.

insert into auth.users (id, email, email_confirmed_at) values
  ('ab000000-0000-4000-8000-000000000001', 'team-owner@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000002', 'new-member@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000003', 'other-member@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000004', 'creator-role@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000005', 'wrong-email@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000006', 'unverified-member@cosign-test.invalid', null),
  ('ab000000-0000-4000-8000-000000000007', 'race-owner-one@cosign-test.invalid', now()),
  ('ab000000-0000-4000-8000-000000000008', 'race-owner-two@cosign-test.invalid', now());

insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('ab100000-0000-4000-8000-000000000001', 'brand', 'team_test_brand',
    'Team Test Brand', 'ab000000-0000-4000-8000-000000000001', now()),
  ('ab100000-0000-4000-8000-000000000004', 'creator', 'team_test_creator',
    'Team Test Creator', 'ab000000-0000-4000-8000-000000000004', now()),
  ('ab100000-0000-4000-8000-000000000007', 'brand', 'team_race_brand',
    'Team Race Brand', 'ab000000-0000-4000-8000-000000000007', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('ab000000-0000-4000-8000-000000000004',
  'ab100000-0000-4000-8000-000000000004', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values
  ('ab200000-0000-4000-8000-000000000001',
    'ab100000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001'),
  ('ab200000-0000-4000-8000-000000000002',
    'ab100000-0000-4000-8000-000000000007',
    'ab000000-0000-4000-8000-000000000007');
insert into public.brand_memberships (workspace_id, user_id, role)
values
  ('ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001', 'owner'),
  ('ab200000-0000-4000-8000-000000000002',
    'ab000000-0000-4000-8000-000000000007', 'owner'),
  ('ab200000-0000-4000-8000-000000000002',
    'ab000000-0000-4000-8000-000000000008', 'owner');

do $$
begin
  if has_function_privilege('anon', 'public.list_brand_workspace_team(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_workspace_team(uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.issue_brand_workspace_invitation(uuid,uuid,text,text,uuid,text)', 'execute')
      or has_function_privilege('anon',
        'public.accept_brand_workspace_invitation(text,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.issue_brand_workspace_invitation(uuid,uuid,text,text,uuid,text)', 'execute')
      or not has_function_privilege('service_role',
        'public.accept_brand_workspace_invitation(text,uuid)', 'execute')
      or has_table_privilege('authenticated',
        'cosign_private.brand_workspace_invitations', 'select')
      or has_table_privilege('service_role',
        'cosign_private.brand_workspace_invitations', 'select')
      or has_table_privilege('authenticated', 'public.brand_memberships', 'update') then
    raise exception 'Brand team RPC/table grants are too broad or missing';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_denied boolean := false;
begin
  select count(*) into v_count from public.list_brand_workspace_team(
    'ab200000-0000-4000-8000-000000000001'
  );
  if v_count <> 1 then raise exception 'owner team roster is incomplete'; end if;
  if (select count(*) from public.brand_memberships
      where workspace_id = 'ab200000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'direct membership RLS exposed another workspace member';
  end if;
  begin
    perform 1 from cosign_private.brand_workspace_invitations;
    raise exception 'authenticated user read private invitation rows';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_brand_workspace_member_role(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000001', 'admin', 1,
      'ab300000-0000-4000-8000-000000000001'
    );
    raise exception 'unsupported team role was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_workspace_team_request' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'unsupported team role was not rejected'; end if;
end;
$$;
reset role;

-- The app's Brand workspace gate performs this exact filtered table read.
-- Give one synthetic member access to two workspaces so revocation from one
-- proves the RLS gate hides only that workspace, not the member's other access.
insert into public.brand_memberships (workspace_id, user_id, role)
values
  ('ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000003', 'member'),
  ('ab200000-0000-4000-8000-000000000002',
    'ab000000-0000-4000-8000-000000000003', 'member');

select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000003', false);
set role authenticated;
do $$
declare v_count integer;
begin
  select count(*) into v_count from public.brand_workspaces
  where id = 'ab200000-0000-4000-8000-000000000001'
    and profile_id = 'ab100000-0000-4000-8000-000000000001';
  if v_count <> 1 then
    raise exception 'active teammate exact workspace/profile query did not return its workspace';
  end if;
  select count(*) into v_count from public.brand_workspaces
  where id = 'ab200000-0000-4000-8000-000000000002'
    and profile_id = 'ab100000-0000-4000-8000-000000000007';
  if v_count <> 1 then
    raise exception 'active teammate could not read its other permitted workspace';
  end if;
  select count(*) into v_count from public.brand_workspaces
  where id = 'ab200000-0000-4000-8000-000000000001'
    and profile_id = 'ab100000-0000-4000-8000-000000000007';
  if v_count <> 0 then
    raise exception 'exact workspace/profile query accepted a mismatched profile';
  end if;
end;
$$;
reset role;

-- An authorized owner removal must immediately stop the exact app query from
-- returning the removed workspace while leaving the member's other workspace.
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_result record;
begin
  select * into v_result from public.remove_brand_workspace_member(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000003', 1,
    'ab300000-0000-4000-8000-000000000024'
  );
  if v_result.member_user_id <> 'ab000000-0000-4000-8000-000000000003'
      or v_result.role <> 'member' or v_result.status <> 'revoked'
      or v_result.version <> 2 then
    raise exception 'authorized teammate removal returned unexpected state';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000003', false);
set role authenticated;
do $$
declare v_count integer;
begin
  select count(*) into v_count from public.brand_workspaces
  where id = 'ab200000-0000-4000-8000-000000000001'
    and profile_id = 'ab100000-0000-4000-8000-000000000001';
  if v_count <> 0 then
    raise exception 'removed teammate retained RLS access to the removed workspace';
  end if;
  select count(*) into v_count from public.brand_workspaces
  where id = 'ab200000-0000-4000-8000-000000000002'
    and profile_id = 'ab100000-0000-4000-8000-000000000007';
  if v_count <> 1 then
    raise exception 'removing one membership removed access to another permitted workspace';
  end if;
end;
$$;
reset role;

-- Remove only the extra disposable membership used to prove independent
-- workspace access, leaving the later owner-race fixture's original roster.
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000007', false);
set role authenticated;
do $$
declare v_result record;
begin
  select * into v_result from public.remove_brand_workspace_member(
    'ab200000-0000-4000-8000-000000000002',
    'ab000000-0000-4000-8000-000000000003', 1,
    'ab300000-0000-4000-8000-000000000025'
  );
  if v_result.status <> 'revoked' or v_result.version <> 2 then
    raise exception 'temporary second-workspace fixture membership did not clean up';
  end if;
end;
$$;
reset role;

-- The server worker receives only a one-way token hash. Exact request retries
-- are safe and do not replace a successfully issued token or resend email.
set role service_role;
do $$
declare
  v_row record;
  v_ok boolean;
begin
  select * into v_row from public.issue_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001',
    '  NEW-MEMBER@COSIGN-TEST.INVALID ', 'member',
    'ab300000-0000-4000-8000-000000000011', pg_catalog.repeat('a', 64)
  );
  if not v_row.should_send or v_row.status <> 'sending'
      or v_row.invited_email <> 'new-member@cosign-test.invalid' then
    raise exception 'owner invitation issue returned unexpected state';
  end if;
  perform set_config('cosign.test.team_invitation_id', v_row.invitation_id::text, false);

  if public.finish_brand_workspace_invitation_delivery(
      v_row.invitation_id, pg_catalog.repeat('b', 64), true) then
    raise exception 'wrong delivery token hash finalized an invitation';
  end if;
  if not public.finish_brand_workspace_invitation_delivery(
      v_row.invitation_id, pg_catalog.repeat('a', 64), true) then
    raise exception 'current invitation token hash could not be finalized';
  end if;

  select * into v_row from public.issue_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001',
    'new-member@cosign-test.invalid', 'member',
    'ab300000-0000-4000-8000-000000000011', pg_catalog.repeat('c', 64)
  );
  if v_row.should_send or v_row.status <> 'pending'
      or v_row.invitation_id::text <> current_setting('cosign.test.team_invitation_id') then
    raise exception 'exact invitation request retry was not idempotent';
  end if;
  v_ok := false;
  begin
    perform * from public.issue_brand_workspace_invitation(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000002',
      'another@cosign-test.invalid', 'member',
      'ab300000-0000-4000-8000-000000000012', pg_catalog.repeat('d', 64)
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_owner_required' then raise; end if;
    v_ok := true;
  end;
  if not v_ok then raise exception 'non-owner issued a workspace invitation'; end if;

  v_ok := false;
  begin
    perform * from public.issue_brand_workspace_invitation(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000001',
      'creator-role@cosign-test.invalid', 'member',
      'ab300000-0000-4000-8000-000000000013', pg_catalog.repeat('e', 64)
    );
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_ok := true;
  end;
  if not v_ok then raise exception 'Creator account received Brand invite'; end if;
end;
$$;
reset role;
do $$
begin
  if (select token_hash from cosign_private.brand_workspace_invitations
      where id = current_setting('cosign.test.team_invitation_id')::uuid)
      <> pg_catalog.repeat('a', 64) then
    raise exception 'idempotent retry rotated the emailed token';
  end if;
end;
$$;

-- The link is bound to the verified Auth email, and acceptance creates only a
-- member membership. Duplicate acceptance by the same account is harmless.
set role service_role;
do $$
declare
  v_row record;
  v_denied boolean := false;
begin
  begin
    perform * from public.accept_brand_workspace_invitation(
      pg_catalog.repeat('a', 64), 'ab000000-0000-4000-8000-000000000005'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_invitation_email_mismatch' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'unmatched verified email accepted invite'; end if;

  select * into v_row from public.accept_brand_workspace_invitation(
    pg_catalog.repeat('a', 64), 'ab000000-0000-4000-8000-000000000002'
  );
  if v_row.workspace_id <> 'ab200000-0000-4000-8000-000000000001'
      or v_row.role <> 'member' then
    raise exception 'invite acceptance returned unexpected membership';
  end if;
  perform * from public.accept_brand_workspace_invitation(
    pg_catalog.repeat('a', 64), 'ab000000-0000-4000-8000-000000000002'
  );

  select * into v_row from public.issue_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001',
    'unverified-member@cosign-test.invalid', 'member',
    'ab300000-0000-4000-8000-000000000014', pg_catalog.repeat('f', 64)
  );
  if not public.finish_brand_workspace_invitation_delivery(
      v_row.invitation_id, pg_catalog.repeat('f', 64), true) then
    raise exception 'unverified-email test invitation failed to finalize';
  end if;
  v_denied := false;
  begin
    perform * from public.accept_brand_workspace_invitation(
      pg_catalog.repeat('f', 64), 'ab000000-0000-4000-8000-000000000006'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_invitation_email_mismatch' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'unverified email accepted a Brand invite'; end if;
end;
$$;
reset role;

-- Unverified invitations can be canceled by an active owner. A stale second
-- cancellation resolves to the canceled version without changing access.
set role service_role;
do $$
declare v_row record;
begin
  select * into v_row from public.issue_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001',
    'cancel-me@cosign-test.invalid', 'member',
    'ab300000-0000-4000-8000-000000000015', pg_catalog.repeat('1', 64)
  );
  if not public.finish_brand_workspace_invitation_delivery(
      v_row.invitation_id, pg_catalog.repeat('1', 64), true) then
    raise exception 'cancel invitation failed to finalize';
  end if;
  perform set_config('cosign.test.cancel_invitation_id', v_row.invitation_id::text, false);
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000002', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.cancel_brand_workspace_invitation(
      'ab200000-0000-4000-8000-000000000001',
      current_setting('cosign.test.cancel_invitation_id')::uuid, 3,
      'ab300000-0000-4000-8000-000000000017'
    );
    raise exception 'non-owner canceled an invitation';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'non-owner cancellation was not rejected'; end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare
  v_row record;
begin
  select * into v_row from public.cancel_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    current_setting('cosign.test.cancel_invitation_id')::uuid, 2,
    'ab300000-0000-4000-8000-000000000016'
  );
  if v_row.status <> 'cancelled' or v_row.version <> 3 then
    raise exception 'invitation cancellation did not advance its version';
  end if;
  select * into v_row from public.cancel_brand_workspace_invitation(
    'ab200000-0000-4000-8000-000000000001',
    current_setting('cosign.test.cancel_invitation_id')::uuid, 2,
    'ab300000-0000-4000-8000-000000000016'
  );
  if v_row.status <> 'cancelled' or v_row.version <> 3 then
    raise exception 'cancellation retry changed the invitation twice';
  end if;
end;
$$;
reset role;

-- Two active owners are required before demotion/removal; a workspace lock
-- serializes mutations so two owners cannot concurrently remove both owners.
set role authenticated;
do $$
declare
  v_owner_version bigint;
  v_member_version bigint;
  v_result record;
  v_denied boolean := false;
begin
  begin
    perform public.set_brand_workspace_member_role(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000001', 'member', 1,
      'ab300000-0000-4000-8000-000000000018'
    );
    raise exception 'sole owner demotion was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'brand_workspace_last_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'sole owner demotion was not rejected'; end if;
  begin
    perform public.remove_brand_workspace_member(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000001', 1,
      'ab300000-0000-4000-8000-000000000019'
    );
    raise exception 'sole owner removal was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'brand_workspace_last_owner_required' then raise; end if;
  end;

  select version into v_member_version from public.list_brand_workspace_team(
    'ab200000-0000-4000-8000-000000000001'
  ) where entry_type = 'member'
      and user_id = 'ab000000-0000-4000-8000-000000000002';
  select * into v_result from public.set_brand_workspace_member_role(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000002', 'owner', v_member_version,
    'ab300000-0000-4000-8000-000000000020'
  );
  if v_result.role <> 'owner' or v_result.version <> v_member_version + 1 then
    raise exception 'member promotion did not advance version';
  end if;
  select * into v_result from public.set_brand_workspace_member_role(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000002', 'owner', v_member_version,
    'ab300000-0000-4000-8000-000000000020'
  );
  if v_result.version <> v_member_version + 1 then
    raise exception 'promotion retry changed membership twice';
  end if;

  select version into v_owner_version from public.list_brand_workspace_team(
    'ab200000-0000-4000-8000-000000000001'
  ) where entry_type = 'member'
      and user_id = 'ab000000-0000-4000-8000-000000000001';
  select * into v_result from public.set_brand_workspace_member_role(
    'ab200000-0000-4000-8000-000000000001',
    'ab000000-0000-4000-8000-000000000001', 'member', v_owner_version,
    'ab300000-0000-4000-8000-000000000021'
  );
  if v_result.role <> 'member' or v_result.version <> v_owner_version + 1 then
    raise exception 'owner demotion with another owner failed';
  end if;

  perform set_config('request.jwt.claim.sub',
    'ab000000-0000-4000-8000-000000000002', true);
  select version into v_owner_version from public.list_brand_workspace_team(
    'ab200000-0000-4000-8000-000000000001'
  ) where entry_type = 'member'
      and user_id = 'ab000000-0000-4000-8000-000000000002';

  v_denied := false;
  begin
    perform public.set_brand_workspace_member_role(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000002', 'member', v_owner_version,
      'ab300000-0000-4000-8000-000000000022'
    );
    raise exception 'last owner demotion was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'brand_workspace_last_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'last owner demotion was not rejected'; end if;

  v_denied := false;
  begin
    perform public.remove_brand_workspace_member(
      'ab200000-0000-4000-8000-000000000001',
      'ab000000-0000-4000-8000-000000000002', v_owner_version,
      'ab300000-0000-4000-8000-000000000023'
    );
    raise exception 'last owner removal was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'brand_workspace_last_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'last owner removal was not rejected'; end if;
end;
$$;
reset role;

-- An ordinary member and an unrelated Creator cannot inspect the roster.
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform * from public.list_brand_workspace_team(
      'ab200000-0000-4000-8000-000000000002'
    );
    raise exception 'Brand owner listed unrelated workspace';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'unrelated workspace listing was not rejected'; end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000004', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform * from public.list_brand_workspace_team(
      'ab200000-0000-4000-8000-000000000001'
    );
    raise exception 'Creator listed a private Brand roster';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_owner_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'Creator roster access was not rejected'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events event
      where event.subject_type = 'brand_workspace_invitation'
        and event.subject_id = current_setting('cosign.test.team_invitation_id')::uuid
        and event.action in ('brand_workspace_invitation_issued',
          'brand_workspace_invitation_sent', 'brand_workspace_invitation_accepted')) <> 3 then
    raise exception 'invitation lifecycle audit trail is incomplete';
  end if;
  if (select count(*) from public.brand_memberships membership
      where membership.workspace_id = 'ab200000-0000-4000-8000-000000000001'
        and membership.user_id = 'ab000000-0000-4000-8000-000000000002'
        and membership.role = 'owner' and membership.revoked_at is null) <> 1 then
    raise exception 'current workspace owner state is inconsistent';
  end if;
  if (select count(*) from public.brand_memberships membership
      where membership.workspace_id = 'ab200000-0000-4000-8000-000000000001'
        and membership.role = 'owner' and membership.revoked_at is null) < 1 then
    raise exception 'test workspace was left without an owner';
  end if;
end;
$$;

select 'brand_workspace_team_members PASS' as result;

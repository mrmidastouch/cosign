-- Run after 20261103000500_partner_scoped_summaries.sql in the disposable
-- migration harness. Fixtures are synthetic; no email or provider calls occur.
-- The harness applies many regressions on one connection; clear the prior
-- test's JWT claims so setup writes run as the local database owner.
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.aal', '', false);
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claims', '', false);

insert into auth.users (id, email, email_confirmed_at) values
  ('8f500000-0000-0000-0000-000000000001', 'partner-manager@example.test', now()),
  ('8f500000-0000-0000-0000-000000000002', 'existing-creator@example.test', now()),
  ('8f500000-0000-0000-0000-000000000003', 'new-partner@example.test', now()),
  ('8f500000-0000-0000-0000-000000000004', 'unconfirmed-partner@example.test', null),
  ('8f500000-0000-0000-0000-000000000005', 'other-brand@example.test', now()),
  ('8f500000-0000-0000-0000-000000000006', 'assigned-brand@example.test', now()),
  ('8f500000-0000-0000-0000-000000000007', 'former-brand-member@example.test', now());

insert into cosign_private.staff_accounts (user_id)
values ('8f500000-0000-0000-0000-000000000001');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('8f500000-0000-0000-0000-000000000001', 'staff_access:manage');

insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('8f500000-0000-0000-0000-000000000102', 'creator', 'existing_creator_fixture', 'Existing Creator',
    '8f500000-0000-0000-0000-000000000002'),
  ('8f500000-0000-0000-0000-000000000105', 'brand', 'other_brand_fixture', 'Other Brand',
    '8f500000-0000-0000-0000-000000000005'),
  ('8f500000-0000-0000-0000-000000000106', 'brand', 'assigned_brand_fixture', 'Assigned Brand',
    '8f500000-0000-0000-0000-000000000006');
insert into public.creator_accounts (user_id, profile_id)
values ('8f500000-0000-0000-0000-000000000002', '8f500000-0000-0000-0000-000000000102');
insert into public.brand_workspaces (id, profile_id, created_by_user_id) values
  ('8f500000-0000-0000-0000-000000000205', '8f500000-0000-0000-0000-000000000105',
    '8f500000-0000-0000-0000-000000000005'),
  ('8f500000-0000-0000-0000-000000000206', '8f500000-0000-0000-0000-000000000106',
    '8f500000-0000-0000-0000-000000000006');
insert into public.brand_memberships (workspace_id, user_id, role) values
  ('8f500000-0000-0000-0000-000000000205', '8f500000-0000-0000-0000-000000000005', 'owner'),
  ('8f500000-0000-0000-0000-000000000206', '8f500000-0000-0000-0000-000000000006', 'owner'),
  ('8f500000-0000-0000-0000-000000000205', '8f500000-0000-0000-0000-000000000007', 'member');
update public.brand_memberships set revoked_at = now()
where user_id = '8f500000-0000-0000-0000-000000000007';

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, created_by_user_id, create_request_id
) values (
  '8f500000-0000-0000-0000-000000000301',
  '8f500000-0000-0000-0000-000000000206',
  'ugc', 'invite_only', 'draft', '8f500000-0000-0000-0000-000000000006',
  '8f500000-0000-0000-0000-000000000401'
);
insert into public.campaign_versions (
  campaign_id, version, kind, title, brief, flat_pay_minor, currency_code
) values (
  '8f500000-0000-0000-0000-000000000301', 1, 'ugc', 'Assigned campaign summary',
  'This private brief text must never appear in Partner summaries.', 12500, 'USD'
);

do $$
begin
  if has_function_privilege('anon', 'public.has_current_partner_account()', 'execute')
      or has_function_privilege('service_role', 'public.has_current_partner_account()', 'execute')
      or not has_function_privilege('authenticated', 'public.has_current_partner_account()', 'execute') then
    raise exception 'Partner identity probe grants are too broad or missing';
  end if;
  if has_table_privilege('authenticated', 'cosign_private.partner_accounts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.partner_brand_assignments', 'select')
      or has_table_privilege('service_role', 'cosign_private.partner_accounts', 'select')
      or has_table_privilege('service_role', 'cosign_private.partner_brand_assignments', 'select') then
    raise exception 'Partner backing tables are directly readable';
  end if;
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename in ('partner_accounts', 'partner_brand_assignments')
        and rowsecurity) <> 2 then
    raise exception 'Partner private tables do not have RLS enabled';
  end if;
end;
$$;

-- An AAL1 session cannot enumerate or mutate Partner access.
select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform * from public.list_cosign_partner_access();
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'AAL1 manager listed Partner accounts'; end if;
end;
$$;
reset role;

-- Confirmed account discovery excludes existing roles and unconfirmed users.
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_user uuid;
  v_count integer;
  v_denied boolean := false;
begin
  select user_id into v_user
  from public.find_confirmed_account_for_partner_access('NEW-PARTNER@example.test');
  if v_user <> '8f500000-0000-0000-0000-000000000003' then
    raise exception 'Confirmed unassigned account lookup failed';
  end if;
  select count(*) into v_count
  from public.find_confirmed_account_for_partner_access('unconfirmed-partner@example.test');
  if v_count <> 0 then raise exception 'Unconfirmed account was discoverable'; end if;
  select count(*) into v_count
  from public.find_confirmed_account_for_partner_access('existing-creator@example.test');
  if v_count <> 0 then raise exception 'Existing Creator account was discoverable'; end if;
  select count(*) into v_count
  from public.find_confirmed_account_for_partner_access('other-brand@example.test');
  if v_count <> 0 then raise exception 'Existing Brand account was discoverable'; end if;
  select count(*) into v_count
  from public.find_confirmed_account_for_partner_access('former-brand-member@example.test');
  if v_count <> 0 then raise exception 'Former Brand member was discoverable'; end if;

  begin
    perform * from public.set_cosign_partner_access(
      '8f500000-0000-0000-0000-000000000004', true,
      '8f500000-0000-0000-0000-000000000501'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Unconfirmed account received Partner access'; end if;

  v_denied := false;
  begin
    perform * from public.set_cosign_partner_access(
      '8f500000-0000-0000-0000-000000000002', true,
      '8f500000-0000-0000-0000-000000000502'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Creator account received Partner access'; end if;

  v_denied := false;
  begin
    perform * from public.set_cosign_partner_access(
      '8f500000-0000-0000-0000-000000000007', true,
      '8f500000-0000-0000-0000-000000000508'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Former Brand member received Partner access'; end if;

  v_denied := false;
  begin
    perform * from public.set_cosign_partner_access(
      '8f500000-0000-0000-0000-000000000001', true,
      '8f500000-0000-0000-0000-000000000509'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Staff account received Partner access'; end if;

  perform * from public.set_cosign_partner_access(
    '8f500000-0000-0000-0000-000000000003', true,
    '8f500000-0000-0000-0000-000000000503'
  );
  perform * from public.set_cosign_partner_access(
    '8f500000-0000-0000-0000-000000000003', true,
    '8f500000-0000-0000-0000-000000000503'
  );
  perform set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000003', false);
  if not public.has_current_partner_account() then
    raise exception 'Newly granted Partner identity did not resolve';
  end if;
end;
$$;
reset role;

-- A Partner account cannot later create a Creator identity or read private
-- campaign relations directly.
select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.begin_creator_signup('partner_creator_fixture', 'Partner Creator');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'Partner account created a Creator identity'; end if;
  if exists (select 1 from public.campaigns
      where id = '8f500000-0000-0000-0000-000000000301') then
    raise exception 'Partner directly read campaign records';
  end if;
  if has_table_privilege('authenticated', 'cosign_private.partner_accounts', 'select') then
    raise exception 'Partner directly read its private identity row';
  end if;
end;
$$;
reset role;
do $$
begin
  if exists (select 1 from public.profiles
      where owner_user_id = '8f500000-0000-0000-0000-000000000003') then
    raise exception 'Rejected Partner role transition left a profile behind';
  end if;
end;
$$;

-- Manager can assign one Brand and inspect only its safe campaign summary.
select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_count integer;
  v_assignment uuid;
begin
  perform * from public.set_cosign_partner_brand_assignment(
    '8f500000-0000-0000-0000-000000000003',
    '8f500000-0000-0000-0000-000000000206', 'referred', true,
    '8f500000-0000-0000-0000-000000000601'
  );
  perform * from public.set_cosign_partner_brand_assignment(
    '8f500000-0000-0000-0000-000000000003',
    '8f500000-0000-0000-0000-000000000206', 'referred', true,
    '8f500000-0000-0000-0000-000000000601'
  );
  select count(*) into v_count from public.list_cosign_partner_brand_assignments(
    '8f500000-0000-0000-0000-000000000003'
  ) where active;
  if v_count <> 1 then raise exception 'Partner assignment retry duplicated the active assignment'; end if;
  select assignment_id into v_assignment from public.list_cosign_partner_brand_assignments(
    '8f500000-0000-0000-0000-000000000003'
  ) where active;
  perform set_config('cosign.test.partner_assignment_id', v_assignment::text, false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
declare
  v_summary jsonb;
  v_campaign jsonb;
begin
  v_summary := public.get_my_partner_summary();
  if pg_catalog.jsonb_array_length(v_summary -> 'brands') <> 1
      or v_summary -> 'brands' -> 0 ->> 'brand_name' <> 'Assigned Brand'
      or v_summary -> 'brands' -> 0 ->> 'relationship_kind' <> 'referred'
      or pg_catalog.jsonb_array_length(v_summary -> 'campaigns') <> 1 then
    raise exception 'Partner summary escaped its assigned Brand scope';
  end if;
  v_campaign := v_summary -> 'campaigns' -> 0;
  if v_campaign ->> 'campaign_title' <> 'Assigned campaign summary'
      or v_campaign ->> 'brand_name' <> 'Assigned Brand'
      or v_campaign ? 'brief' or v_campaign ? 'flat_pay_minor'
      or v_campaign ? 'compensation' or v_campaign ? 'applicants'
      or v_campaign ? 'payment' then
    raise exception 'Partner campaign summary included private details';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where action = 'cosign_partner_summary_read'
        and subject_id = '8f500000-0000-0000-0000-000000000003') <> 1 then
    raise exception 'Partner summary read was not audited';
  end if;
end;
$$;

-- Revoking a Brand assignment and then the Partner identity takes effect on
-- the next summary request; retries do not restore a revoked assignment.
select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  perform * from public.set_cosign_partner_brand_assignment(
    '8f500000-0000-0000-0000-000000000003',
    '8f500000-0000-0000-0000-000000000206', 'referred', false,
    '8f500000-0000-0000-0000-000000000602'
  );
  perform * from public.set_cosign_partner_access(
    '8f500000-0000-0000-0000-000000000003', false,
    '8f500000-0000-0000-0000-000000000504'
  );
end;
$$;
reset role;
select set_config('request.jwt.claim.sub', '8f500000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  if public.has_current_partner_account() then
    raise exception 'Revoked Partner retained route access';
  end if;
  begin
    perform public.get_my_partner_summary();
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Revoked Partner read assigned summaries'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where action in (
      'cosign_partner_access_granted', 'cosign_partner_access_revoked',
      'cosign_partner_brand_assigned', 'cosign_partner_brand_assignment_revoked'
    )) <> 4 then
    raise exception 'Partner identity or assignment changes were not audited';
  end if;
end;
$$;
select 'partner_scoped_summaries PASS' as result;

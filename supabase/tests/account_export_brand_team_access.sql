-- Disposable-only regression for requester-scoped Brand team export fields.
-- Team permission rows and raw invitation tokens are intentionally private.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('b7200000-0000-4000-8000-000000000001', 'team-export-owner@example.test', now(), now(), now()),
  ('b7200000-0000-4000-8000-000000000002', 'team-export-member@example.test', now(), now(), now()),
  ('b7200000-0000-4000-8000-000000000003', 'team-export-other@example.test', now(), now(), now()),
  ('b7200000-0000-4000-8000-000000000004', 'team-export-unrelated@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('b7210000-0000-4000-8000-000000000001', 'brand', 'team_export_owner', 'Team Export Owner',
    'b7200000-0000-4000-8000-000000000001'),
  ('b7210000-0000-4000-8000-000000000004', 'brand', 'team_export_unrelated', 'Team Export Unrelated',
    'b7200000-0000-4000-8000-000000000004');

insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values
  ('b7220000-0000-4000-8000-000000000001',
    'b7210000-0000-4000-8000-000000000001',
    'b7200000-0000-4000-8000-000000000001'),
  ('b7220000-0000-4000-8000-000000000004',
    'b7210000-0000-4000-8000-000000000004',
    'b7200000-0000-4000-8000-000000000004');

insert into public.brand_memberships (workspace_id, user_id, role)
values
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000001', 'owner'),
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000002', 'member'),
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000003', 'member'),
  ('b7220000-0000-4000-8000-000000000004', 'b7200000-0000-4000-8000-000000000004', 'owner');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  created_by_user_id, create_request_id
) values
  ('b7230000-0000-4000-8000-000000000001', 'b7220000-0000-4000-8000-000000000001',
    'ugc', 'invite_only', 'draft', 'closed', 'b7200000-0000-4000-8000-000000000001',
    'b7240000-0000-4000-8000-000000000001'),
  ('b7230000-0000-4000-8000-000000000002', 'b7220000-0000-4000-8000-000000000001',
    'meta_ads', 'invite_only', 'draft', 'closed', 'b7200000-0000-4000-8000-000000000001',
    'b7240000-0000-4000-8000-000000000002');

insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_review_applications,
  can_view_budget, updated_by_user_id
) values
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000002',
    true, false, true, 'b7200000-0000-4000-8000-000000000001'),
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000003',
    false, true, false, 'b7200000-0000-4000-8000-000000000001');

insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000002',
    'b7230000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000001'),
  ('b7220000-0000-4000-8000-000000000001', 'b7200000-0000-4000-8000-000000000003',
    'b7230000-0000-4000-8000-000000000002', 'b7200000-0000-4000-8000-000000000001');

insert into cosign_private.brand_workspace_invitations (
  id, workspace_id, invited_email, invited_by_user_id, role, request_id,
  token_hash, status, accepted_by_user_id, accepted_at, expires_at
) values
  ('b7250000-0000-4000-8000-000000000001', 'b7220000-0000-4000-8000-000000000001',
    'team-export-member@example.test', 'b7200000-0000-4000-8000-000000000001', 'member',
    'b7260000-0000-4000-8000-000000000001', null, 'accepted',
    'b7200000-0000-4000-8000-000000000002', now(), now() + interval '7 days'),
  ('b7250000-0000-4000-8000-000000000002', 'b7220000-0000-4000-8000-000000000001',
    'team-export-other@example.test', 'b7200000-0000-4000-8000-000000000001', 'member',
    'b7260000-0000-4000-8000-000000000002', null, 'pending',
    null, null, now() + interval '7 days'),
  ('b7250000-0000-4000-8000-000000000003', 'b7220000-0000-4000-8000-000000000001',
    'external-contact@example.test', 'b7200000-0000-4000-8000-000000000002', 'member',
    'b7260000-0000-4000-8000-000000000003', pg_catalog.repeat('8', 64), 'pending',
    null, null, now() + interval '7 days');

select pg_catalog.set_config('request.jwt.claim.sub',
  'b7200000-0000-4000-8000-000000000002', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_export jsonb;
  v_access jsonb;
  v_assignment jsonb;
  v_invitation jsonb;
begin
  v_export := public.export_my_account_data(
    'b7270000-0000-4000-8000-000000000001');

  select item.value into v_access
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,my_brand_workspace_access}'
  ) item(value)
  where item.value ->> 'workspace_id' = 'b7220000-0000-4000-8000-000000000001';

  select item.value into v_assignment
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,my_brand_workspace_campaign_assignments}'
  ) item(value)
  where item.value ->> 'campaign_id' = 'b7230000-0000-4000-8000-000000000001';

  select item.value into v_invitation
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,my_brand_workspace_invitations}'
  ) item(value)
  where item.value ->> 'id' = 'b7250000-0000-4000-8000-000000000001';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-12.v3'
      or v_access ->> 'can_view_campaigns' <> 'true'
      or v_access ->> 'can_view_budget' <> 'true'
      or v_access ->> 'can_review_applications' <> 'false'
      or v_assignment ->> 'campaign_id' <> 'b7230000-0000-4000-8000-000000000001'
      or v_invitation ->> 'my_role' <> 'invitee'
      or v_invitation ->> 'invited_email' <> 'team-export-member@example.test'
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_access}') <> 1
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_campaign_assignments}') <> 1
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_invitations}') <> 2 then
    raise exception 'Brand account export omitted the owner-scoped team data or crossed member scope';
  end if;

  if v_export::text like '%team-export-other@example.test%'
      or v_export::text like '%88888888888888888888888888888888%'
      or (v_access ? 'updated_by_user_id')
      or (v_assignment ? 'assigned_by_user_id')
      or (v_invitation ? 'token_hash')
      or (v_invitation ? 'request_id')
      or (v_invitation ? 'invited_by_user_id') then
    raise exception 'Brand account export exposed another member or internal invitation material';
  end if;
  if v_export #>> '{data,my_brand_workspace_invitations,1,my_role}' <> 'inviter'
      or v_export #>> '{data,my_brand_workspace_invitations,1,invited_email}'
        <> 'external-contact@example.test' then
    raise exception 'Brand account export omitted the requester’s own sent invitation';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'b7200000-0000-4000-8000-000000000004', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
begin
  v_export := public.export_my_account_data(
    'b7270000-0000-4000-8000-000000000002');
  if pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_access}') <> 0
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_campaign_assignments}') <> 0
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_invitations}') <> 0
      or v_export::text like '%team-export-member@example.test%'
      or v_export::text like '%external-contact@example.test%' then
    raise exception 'unrelated account received Brand team export data';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_brand_team_access PASS' as result;

-- Disposable-only regression for requester-scoped Circle and Brand ownership
-- transfer history. Counterpart identities and internal safety/event details
-- must stay out of account exports.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('d7400000-0000-4000-8000-000000000001', 'circle-export-creator@example.test', now(), now(), now()),
  ('d7400000-0000-4000-8000-000000000002', 'circle-export-peer@example.test', now(), now(), now()),
  ('d7400000-0000-4000-8000-000000000003', 'transfer-export-old-owner@example.test', now(), now(), now()),
  ('d7400000-0000-4000-8000-000000000004', 'transfer-export-new-owner@example.test', now(), now(), now()),
  ('d7400000-0000-4000-8000-000000000005', 'transfer-export-unrelated@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('d7410000-0000-4000-8000-000000000001', 'creator', 'circle_export_creator', 'Circle Export Creator',
    'd7400000-0000-4000-8000-000000000001'),
  ('d7410000-0000-4000-8000-000000000003', 'brand', 'transfer_export_old', 'Transfer Export Old',
    'd7400000-0000-4000-8000-000000000003'),
  ('d7410000-0000-4000-8000-000000000004', 'brand', 'transfer_export_new', 'Transfer Export New',
    'd7400000-0000-4000-8000-000000000004'),
  ('d7410000-0000-4000-8000-000000000005', 'brand', 'transfer_export_other', 'Transfer Export Other',
    'd7400000-0000-4000-8000-000000000005');

insert into public.creator_circles (id, owner_user_id, name, focus, purpose, visibility)
values ('d7420000-0000-4000-8000-000000000001',
  'd7400000-0000-4000-8000-000000000001', 'Export Circle', 'ugc', 'Test data export history', 'private');

insert into cosign_private.creator_circle_invitations (
  id, circle_id, invited_user_id, invited_by_user_id, status, request_id
) values
  ('d7430000-0000-4000-8000-000000000001', 'd7420000-0000-4000-8000-000000000001',
    'd7400000-0000-4000-8000-000000000002', 'd7400000-0000-4000-8000-000000000001',
    'accepted', 'd7440000-0000-4000-8000-000000000001'),
  ('d7430000-0000-4000-8000-000000000002', 'd7420000-0000-4000-8000-000000000001',
    'd7400000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000002',
    'declined', 'd7440000-0000-4000-8000-000000000002');

insert into cosign_private.creator_circle_membership_events (
  circle_id, actor_user_id, target_user_id, request_id, action, details, occurred_at
) values
  ('d7420000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000001',
    'd7400000-0000-4000-8000-000000000002', 'd7450000-0000-4000-8000-000000000001',
    'invited', '{"private_marker":"circle-event-private-marker"}', '2026-11-01T12:00:00Z'),
  ('d7420000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000002',
    'd7400000-0000-4000-8000-000000000001', 'd7450000-0000-4000-8000-000000000002',
    'joined', '{"private_marker":"circle-event-private-marker"}', '2026-11-02T12:00:00Z'),
  ('d7420000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000002',
    'd7400000-0000-4000-8000-000000000001', 'd7450000-0000-4000-8000-000000000003',
    'reported', '{"private_marker":"circle-event-private-marker"}', '2026-11-03T12:00:00Z');

insert into cosign_private.creator_safety_reports (
  id, request_id, reporter_user_id, target_user_id, category, details, state
) values
  ('d7460000-0000-4000-8000-000000000001', 'd7470000-0000-4000-8000-000000000001',
    'd7400000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000002',
    'spam', 'Repeated unsolicited messages.', 'reviewing'),
  ('d7460000-0000-4000-8000-000000000002', 'd7470000-0000-4000-8000-000000000002',
    'd7400000-0000-4000-8000-000000000002', 'd7400000-0000-4000-8000-000000000001',
    'other', 'A report submitted by another account.', 'open');

insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values
  ('d7480000-0000-4000-8000-000000000001', 'd7410000-0000-4000-8000-000000000003',
    'd7400000-0000-4000-8000-000000000003'),
  ('d7480000-0000-4000-8000-000000000002', 'd7410000-0000-4000-8000-000000000005',
    'd7400000-0000-4000-8000-000000000005');

insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
values
  ('d7480000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000003', 'owner', now()),
  ('d7480000-0000-4000-8000-000000000001', 'd7400000-0000-4000-8000-000000000004', 'owner', null),
  ('d7480000-0000-4000-8000-000000000002', 'd7400000-0000-4000-8000-000000000005', 'owner', now()),
  ('d7480000-0000-4000-8000-000000000002', 'd7400000-0000-4000-8000-000000000003', 'owner', null);

insert into cosign_private.brand_workspace_ownership_transfer_requests (
  workspace_id, request_id, previous_owner_user_id, new_owner_user_id,
  previous_owner_version, new_owner_version, created_at
) values
  ('d7480000-0000-4000-8000-000000000001', 'd7490000-0000-4000-8000-000000000001',
    'd7400000-0000-4000-8000-000000000003', 'd7400000-0000-4000-8000-000000000004',
    3, 4, '2026-11-04T12:00:00Z'),
  ('d7480000-0000-4000-8000-000000000002', 'd7490000-0000-4000-8000-000000000002',
    'd7400000-0000-4000-8000-000000000005', 'd7400000-0000-4000-8000-000000000003',
    8, 9, '2026-11-05T12:00:00Z');

select pg_catalog.set_config('request.jwt.claim.sub',
  'd7400000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
  v_expected_export_version text := coalesce(
    nullif(current_setting('cosign.test.account_export_expected_version', true), ''),
    '2026-11-12.v7'
  );
  v_inviter jsonb;
  v_invitee jsonb;
  v_history jsonb;
  v_report jsonb;
begin
  v_export := public.export_my_account_data('d74a0000-0000-4000-8000-000000000001');

  select item.value into v_inviter
  from pg_catalog.jsonb_array_elements(v_export #> '{data,creator_circle_invitations}') item(value)
  where item.value ->> 'invitation_id' = 'd7430000-0000-4000-8000-000000000001';
  select item.value into v_invitee
  from pg_catalog.jsonb_array_elements(v_export #> '{data,creator_circle_invitations}') item(value)
  where item.value ->> 'invitation_id' = 'd7430000-0000-4000-8000-000000000002';
  select item.value into v_history
  from pg_catalog.jsonb_array_elements(v_export #> '{data,creator_circle_membership_history}') item(value)
  where item.value ->> 'action' = 'invited';
  select item.value into v_report
  from pg_catalog.jsonb_array_elements(v_export #> '{data,creator_safety_reports_submitted}') item(value);

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> v_expected_export_version
      or pg_catalog.jsonb_array_length(v_export #> '{data,creator_circle_invitations}') <> 2
      or v_inviter ->> 'my_role' <> 'inviter'
      or v_invitee ->> 'my_role' <> 'invitee'
      or v_inviter ->> 'circle_name' <> 'Export Circle'
      or pg_catalog.jsonb_array_length(v_export #> '{data,creator_circle_membership_history}') <> 2
      or v_history ->> 'my_role' <> 'actor'
      or pg_catalog.jsonb_array_length(v_export #> '{data,creator_safety_reports_submitted}') <> 1
      or v_report ->> 'category' <> 'spam'
      or v_report ->> 'status' <> 'reviewing'
      or v_report ? 'target_user_id'
      or v_report ? 'reporter_user_id'
      or v_export::text like '%circle-export-peer@example.test%'
      or v_export::text like '%circle-event-private-marker%'
      or v_export::text like '%d7400000-0000-4000-8000-000000000002%' then
    raise exception 'Creator Circle export missed requester history or disclosed counterpart/private report data';
  end if;

  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(v_export #> '{data,creator_circle_membership_history}') item(value)
    where item.value ->> 'action' = 'reported'
       or item.value ? 'actor_user_id'
       or item.value ? 'target_user_id'
       or item.value ? 'details'
  ) then
    raise exception 'Circle history export exposed internal event fields or another account’s report event';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'd7400000-0000-4000-8000-000000000003', true);
set local role authenticated;
do $$
declare
  v_export jsonb;
  v_expected_export_version text := coalesce(
    nullif(current_setting('cosign.test.account_export_expected_version', true), ''),
    '2026-11-12.v7'
  );
  v_old_owner_transfer jsonb;
  v_new_owner_transfer jsonb;
begin
  v_export := public.export_my_account_data('d74a0000-0000-4000-8000-000000000002');
  select item.value into v_old_owner_transfer
  from pg_catalog.jsonb_array_elements(v_export #> '{data,my_brand_workspace_ownership_transfers}') item(value)
  where item.value ->> 'workspace_id' = 'd7480000-0000-4000-8000-000000000001';
  select item.value into v_new_owner_transfer
  from pg_catalog.jsonb_array_elements(v_export #> '{data,my_brand_workspace_ownership_transfers}') item(value)
  where item.value ->> 'workspace_id' = 'd7480000-0000-4000-8000-000000000002';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> v_expected_export_version
      or pg_catalog.jsonb_array_length(v_export #> '{data,my_brand_workspace_ownership_transfers}') <> 2
      or v_old_owner_transfer ->> 'my_role' <> 'previous_owner'
      or v_old_owner_transfer ->> 'previous_owner_version' <> '3'
      or v_old_owner_transfer ->> 'new_owner_version' <> '4'
      or v_new_owner_transfer ->> 'my_role' <> 'new_owner'
      or v_new_owner_transfer ->> 'previous_owner_version' <> '8'
      or v_new_owner_transfer ->> 'new_owner_version' <> '9'
      or v_old_owner_transfer ? 'previous_owner_user_id'
      or v_old_owner_transfer ? 'new_owner_user_id'
      or v_export::text like '%transfer-export-new-owner@example.test%'
      or v_export::text like '%transfer-export-unrelated@example.test%'
      or v_export::text like '%d7400000-0000-4000-8000-000000000004%' then
    raise exception 'Brand transfer export omitted requester roles or disclosed another owner';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_circle_and_ownership_transfer_history PASS' as result;

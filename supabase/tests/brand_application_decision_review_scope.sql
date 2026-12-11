-- Run against the ordered disposable migration fixtures.
begin;

insert into auth.users (id) values
  ('bd510000-0000-4000-8000-000000000001'),
  ('bd510000-0000-4000-8000-000000000002'),
  ('bd510000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('bd520000-0000-4000-8000-000000000002', 'creator', 'decision-scope-one',
    'Decision Scope Creator', 'bd510000-0000-4000-8000-000000000002', now()),
  ('bd520000-0000-4000-8000-000000000003', 'creator', 'decision-scope-two',
    'Decision Scope Creator Two', 'bd510000-0000-4000-8000-000000000003', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete'
from public.profiles where id in (
  'bd520000-0000-4000-8000-000000000002', 'bd520000-0000-4000-8000-000000000003'
);

select set_config('cosign.test.decision_scope_campaign', id::text, true),
       set_config('cosign.test.decision_scope_workspace', brand_workspace_id::text, true)
from public.campaigns where create_request_id = 'a0000000-0000-0000-0000-000000000001';

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  latest_version, created_by_user_id, create_request_id
) values (
  'bd550000-0000-4000-8000-000000000001',
  current_setting('cosign.test.decision_scope_workspace')::uuid,
  'ugc', 'invite_only', 'draft', 'closed', 1,
  '00000000-0000-0000-0000-000000000006', 'bd550000-0000-4000-8000-000000000002'
);

insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
) values (
  'bd530000-0000-4000-8000-000000000001',
  current_setting('cosign.test.decision_scope_campaign')::uuid, 1,
  'bd510000-0000-4000-8000-000000000002', 'bd520000-0000-4000-8000-000000000002', 'submitted'
), (
  'bd530000-0000-4000-8000-000000000002',
  current_setting('cosign.test.decision_scope_campaign')::uuid, 1,
  'bd510000-0000-4000-8000-000000000003', 'bd520000-0000-4000-8000-000000000003', 'submitted'
);
insert into public.brand_memberships (workspace_id, user_id, role) values (
  current_setting('cosign.test.decision_scope_workspace')::uuid,
  'bd510000-0000-4000-8000-000000000001', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_review_applications, can_view_budget, updated_by_user_id
) values (
  current_setting('cosign.test.decision_scope_workspace')::uuid,
  'bd510000-0000-4000-8000-000000000001', true, true, true,
  '00000000-0000-0000-0000-000000000006'
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.decision_scope_workspace')::uuid,
  'bd510000-0000-4000-8000-000000000001', 'bd550000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000006'
);

create function pg_temp.expect_application_decision_denied(p_pass_state public.cosign_application_state)
returns void language plpgsql as $$
declare
  v_application uuid := 'bd530000-0000-4000-8000-000000000001';
  v_workspace uuid := current_setting('cosign.test.decision_scope_workspace')::uuid;
begin
  begin
    perform public.mark_campaign_application_under_review(
      v_application, v_workspace, 1, 'submitted', 'bd540000-0000-4000-8000-000000000001'
    );
    raise exception 'Mark under review must deny an unauthorized reviewer';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
  begin
    perform public.pass_campaign_application(
      v_application, p_pass_state, 'bd540000-0000-4000-8000-000000000002'
    );
    raise exception 'Pass must deny an unauthorized reviewer';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', 'bd510000-0000-4000-8000-000000000001', true);
set local role authenticated;
select pg_temp.expect_application_decision_denied('submitted');
reset role;

insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.decision_scope_workspace')::uuid,
  'bd510000-0000-4000-8000-000000000001',
  current_setting('cosign.test.decision_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000006'
);
update public.brand_workspace_member_access set can_review_applications = false
  where user_id = 'bd510000-0000-4000-8000-000000000001';
set local role authenticated;
select pg_temp.expect_application_decision_denied('submitted');
reset role;

update public.brand_workspace_member_access
  set can_review_applications = true, can_view_budget = false
  where user_id = 'bd510000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare
  v_application uuid := 'bd530000-0000-4000-8000-000000000001';
  v_workspace uuid := current_setting('cosign.test.decision_scope_workspace')::uuid;
  v_review_request uuid := 'bd540000-0000-4000-8000-000000000001';
  v_pass_request uuid := 'bd540000-0000-4000-8000-000000000002';
begin
  if public.mark_campaign_application_under_review(
      v_application, v_workspace, 1, 'submitted', v_review_request
  ) is distinct from 'under_review' then
    raise exception 'Assigned reviewer without budget could not mark under review';
  end if;
  if public.pass_campaign_application(
      v_application, 'under_review', v_pass_request
  ) is distinct from 'passed' then
    raise exception 'Assigned reviewer could not pass the application';
  end if;
  if public.pass_campaign_application(
      v_application, 'under_review', v_pass_request
  ) is distinct from 'passed' then
    raise exception 'Assigned reviewer could not recover the exact Pass result';
  end if;
  if public.mark_campaign_application_under_review(
      v_application, v_workspace, 1, 'submitted', v_review_request
  ) is distinct from 'under_review' then
    raise exception 'Authorized review replay lost its original receipt after Pass';
  end if;
end;
$$;
reset role;

delete from public.brand_workspace_campaign_assignments
  where user_id = 'bd510000-0000-4000-8000-000000000001'
    and campaign_id = current_setting('cosign.test.decision_scope_campaign')::uuid;
set local role authenticated;
select pg_temp.expect_application_decision_denied('under_review');
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_application uuid := 'bd530000-0000-4000-8000-000000000002';
  v_workspace uuid := current_setting('cosign.test.decision_scope_workspace')::uuid;
begin
  if public.mark_campaign_application_under_review(
      v_application, v_workspace, 1, 'submitted', 'bd540000-0000-4000-8000-000000000003'
  ) is distinct from 'under_review' then
    raise exception 'A workspace owner lost review access';
  end if;
  if public.pass_campaign_application(
      v_application, 'under_review', 'bd540000-0000-4000-8000-000000000004'
  ) is distinct from 'passed' then
    raise exception 'A workspace owner lost Pass access';
  end if;
end;
$$;
reset role;

do $$
begin
  if has_function_privilege('authenticated',
      'cosign_private.require_campaign_application_review_access(uuid,uuid)', 'execute')
  or has_table_privilege('authenticated', 'public.campaign_applications', 'update')
  or (select state from public.campaign_applications
      where id = 'bd530000-0000-4000-8000-000000000001') is distinct from 'passed'
  or (select count(*) from cosign_private.application_decision_requests
      where application_id = 'bd530000-0000-4000-8000-000000000001') <> 2
  or (select count(*) from public.audit_events
      where subject_id = 'bd530000-0000-4000-8000-000000000001'
        and action in ('campaign_application_marked_under_review', 'campaign_application_passed')) <> 2
  then
    raise exception 'Scoped decisions changed write grants, receipts, state, or audit counts';
  end if;
end;
$$;

rollback;
select 'brand_application_decision_review_scope PASS' as result;

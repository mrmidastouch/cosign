-- Disposable verification of the exact permission check used on refresh.
-- The fixture changes assignments through the owner RPC and rolls back.
begin;

create function pg_temp.applicant_review_state(p_workspaces uuid[])
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'workspaces', (select jsonb_agg(w order by w.id) from public.brand_workspaces w
      where w.id = any(p_workspaces)),
    'memberships', (select jsonb_agg(m order by m.workspace_id, m.user_id) from public.brand_memberships m
      where m.workspace_id = any(p_workspaces)),
    'permissions', (select jsonb_agg(p order by p.workspace_id, p.user_id) from public.brand_workspace_member_access p
      where p.workspace_id = any(p_workspaces)),
    'assignments', (select jsonb_agg(a order by a.workspace_id, a.user_id, a.campaign_id)
      from public.brand_workspace_campaign_assignments a where a.workspace_id = any(p_workspaces)),
    'campaigns', (select jsonb_agg(c order by c.id) from public.campaigns c
      where c.brand_workspace_id = any(p_workspaces)),
    'applications', (select jsonb_agg(a order by a.id) from public.campaign_applications a
      join public.campaigns c on c.id = a.campaign_id where c.brand_workspace_id = any(p_workspaces)),
    'decision_requests', (select count(*) from cosign_private.application_decision_requests),
    'access_requests', (select count(*) from cosign_private.brand_workspace_access_requests),
    'notifications', (select count(*) from public.in_app_notifications),
    'audits', (select count(*) from public.audit_events)
  );
$$;

do $$
declare
  v_owner constant uuid := 'bda10000-0000-4000-8000-000000000001';
  v_reviewer constant uuid := 'bda10000-0000-4000-8000-000000000002';
  v_viewer constant uuid := 'bda10000-0000-4000-8000-000000000003';
  v_applicant constant uuid := 'bda10000-0000-4000-8000-000000000004';
  v_brand_profile uuid := gen_random_uuid();
  v_other_profile uuid := gen_random_uuid();
  v_creator_profile uuid := gen_random_uuid();
  v_workspace uuid := gen_random_uuid();
  v_other_workspace uuid := gen_random_uuid();
  v_campaign uuid := gen_random_uuid();
  v_unassigned_campaign uuid := gen_random_uuid();
  v_another_campaign uuid := gen_random_uuid();
  v_other_campaign uuid := gen_random_uuid();
  v_workspaces uuid[] := array[v_workspace, v_other_workspace];
  v_rpc constant regprocedure := 'public.can_my_brand_review_campaign_applications(uuid,uuid)'::regprocedure;
  v_review_permissions constant jsonb := '{
    "can_view_campaigns":true,"can_edit_campaigns":false,"can_review_applications":true,
    "can_approve_deliverables":false,"can_message_creators":false,"can_view_budget":false,
    "can_manage_spend":false,"can_invite_members":false
  }'::jsonb;
  v_scope record;
  v_access record;
  v_before jsonb;
  v_team_version bigint;
  v_access_version bigint := 0;
begin
  if not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('service_role', v_rpc, 'execute')
      or not exists (select from pg_catalog.pg_proc where oid = v_rpc
        and provolatile = 's' and prosecdef and prorettype = 'boolean'::regtype
        and pronargs = 2 and not proretset) then
    raise exception 'Applicant preflight must expose a scalar Boolean only to authenticated callers';
  end if;

  insert into auth.users (id) values (v_owner), (v_reviewer), (v_viewer), (v_applicant);
  insert into public.profiles (id, kind, owner_user_id, handle, display_name) values
    (v_brand_profile, 'brand', v_owner, 'applicant_review_brand_qa', 'Applicant Review QA'),
    (v_other_profile, 'brand', v_owner, 'applicant_review_other_brand_qa', 'Other Applicant Review QA'),
    (v_creator_profile, 'creator', v_applicant, 'applicant_review_creator_qa', 'Applicant QA');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
  values (v_workspace, v_brand_profile, v_owner), (v_other_workspace, v_other_profile, v_owner);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_owner, 'owner'), (v_other_workspace, v_owner, 'owner'),
    (v_workspace, v_reviewer, 'editor'), (v_workspace, v_viewer, 'editor');
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
  values (v_applicant, v_creator_profile, 'complete');
  insert into public.campaigns (id, brand_workspace_id, kind, visibility, state, application_intake,
    latest_version, created_by_user_id, create_request_id)
  select id, workspace, 'ugc', 'invite_only', 'draft', 'closed', 1, v_owner, gen_random_uuid()
  from (values (v_campaign, v_workspace), (v_unassigned_campaign, v_workspace),
    (v_another_campaign, v_workspace), (v_other_campaign, v_other_workspace)) fixture(id, workspace);
  insert into public.campaign_versions (campaign_id, version, kind, title)
  values (v_campaign, 1, 'ugc', 'Review access QA');
  insert into public.campaign_applications (
    id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
  ) values (gen_random_uuid(), v_campaign, 1, v_applicant, v_creator_profile, 'submitted');

  insert into public.brand_workspace_member_access
    (workspace_id, user_id, can_view_campaigns, can_review_applications, updated_by_user_id)
  values (v_workspace, v_viewer, true, false, v_owner);
  insert into public.brand_workspace_campaign_assignments
    (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_workspace, v_viewer, v_campaign, v_owner);
  select team_version into strict v_team_version from public.brand_memberships
  where workspace_id = v_workspace and user_id = v_reviewer;
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  for v_access in select * from (values
    (1, array[v_campaign, v_another_campaign], true),
    (2, array[v_another_campaign], false),
    (3, array[v_campaign, v_another_campaign], true)
  ) as stages(step, assignments, can_review) order by step loop
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    select access_version into strict v_access_version
    from public.set_brand_workspace_member_access(v_workspace, v_reviewer, v_team_version,
      v_access_version, v_review_permissions, v_access.assignments, gen_random_uuid());
    reset role;
    if not exists (select from public.brand_memberships m
        where m.workspace_id = v_workspace and m.user_id = v_reviewer and m.revoked_at is null
          and m.team_version = v_team_version)
      or not exists (select from public.brand_workspace_member_access a
        where a.workspace_id = v_workspace and a.user_id = v_reviewer and a.can_review_applications) then
      raise exception 'Fixture must keep active membership and the review permission through assignment changes';
    end if;

    v_before := pg_temp.applicant_review_state(v_workspaces);
    set local role authenticated;
    for v_scope in select * from (values
      (v_reviewer, v_workspace, v_campaign, v_access.can_review, 'exact reviewer assignment'),
      (v_reviewer, v_workspace, v_another_campaign, true, 'another retained assignment'),
      (v_reviewer, v_workspace, v_unassigned_campaign, false, 'unassigned campaign in the same workspace'),
      (v_reviewer, v_other_workspace, v_campaign, false, 'mismatched workspace'),
      (v_viewer, v_workspace, v_campaign, false, 'assigned view-only member'),
      (v_owner, v_workspace, v_campaign, true, 'owner without explicit assignment'),
      (v_owner, v_other_workspace, v_other_campaign, true, 'owner of another workspace'),
      (v_owner, v_other_workspace, v_campaign, false, 'owner crossing the campaign workspace'),
      (v_owner, v_workspace, v_other_campaign, false, 'owner crossing the selected workspace'),
      (v_owner, v_workspace, gen_random_uuid(), false, 'missing campaign'),
      (v_owner, gen_random_uuid(), v_campaign, false, 'missing workspace'),
      (v_owner, null::uuid, v_campaign, false, 'null workspace'),
      (v_owner, v_workspace, null::uuid, false, 'null campaign'),
      (v_applicant, v_workspace, v_campaign, false, 'applicant without workspace membership'),
      (null::uuid, v_workspace, v_campaign, false, 'authenticated role without a session')
    ) as cases(actor_id, workspace_id, campaign_id, allowed, label) loop
      perform set_config('request.jwt.claim.sub', coalesce(v_scope.actor_id::text, ''), true);
      if public.can_my_brand_review_campaign_applications(v_scope.workspace_id, v_scope.campaign_id)
          is distinct from v_scope.allowed then
        raise exception 'Unexpected applicant review access for % at assignment step %', v_scope.label, v_access.step;
      end if;
    end loop;
    reset role;
    if pg_temp.applicant_review_state(v_workspaces) is distinct from v_before then
      raise exception 'Checking access wrote application, workspace, permission, receipt, notice or audit state';
    end if;
  end loop;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role anon;
  begin
    perform public.can_my_brand_review_campaign_applications(v_workspace, v_campaign);
    raise exception 'Anonymous role could execute the applicant preflight';
  exception when insufficient_privilege then null;
  end;
  reset role;
  set local role service_role;
  begin
    perform public.can_my_brand_review_campaign_applications(v_workspace, v_campaign);
    raise exception 'Service role could execute the applicant preflight';
  exception when insufficient_privilege then null;
  end;
  reset role;
  if pg_temp.applicant_review_state(v_workspaces) is distinct from v_before then
    raise exception 'Denied role calls wrote business or audit state';
  end if;
end;
$$;

rollback;
select 'brand_applicant_review_access PASS' as result;

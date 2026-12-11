begin;

-- Mark under review and Pass require review access to the exact campaign,
-- including when retrieving the result of a previously committed request.
create function cosign_private.require_campaign_application_review_access(
  p_application_id uuid,
  p_expected_workspace_id uuid default null
)
returns uuid
language plpgsql set search_path = ''
as $$
declare
  v_workspace_id uuid;
  v_campaign_id uuid;
begin
  -- Team permission changes take an exclusive lock on this workspace.
  -- Check scope after taking the lock, before locking the application, so a
  -- concurrent revocation and the decision have a defined order.
  select workspace.id, campaign.id into v_workspace_id, v_campaign_id
  from public.campaign_applications application
  join public.campaigns campaign on campaign.id = application.campaign_id
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  where application.id = p_application_id
    and (p_expected_workspace_id is null or workspace.id = p_expected_workspace_id)
  for share of workspace;

  if not found or not cosign_private.brand_workspace_member_has_permission(
    v_workspace_id, auth.uid(), 'review_applications', v_campaign_id
  ) then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  return v_campaign_id;
end;
$$;
revoke all on function cosign_private.require_campaign_application_review_access(uuid, uuid)
  from public, anon, authenticated, service_role;

create or replace function public.mark_campaign_application_under_review(
  p_application_id uuid,
  p_brand_workspace_id uuid,
  p_campaign_version integer,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns public.cosign_application_state
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_application public.campaign_applications%rowtype;
  v_campaign_id uuid;
  v_prior cosign_private.application_decision_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_application_id is null or p_brand_workspace_id is null
      or p_campaign_version is null or p_campaign_version < 1
      or p_request_id is null or p_expected_state is distinct from 'submitted' then
    raise exception 'invalid_application_review_request' using errcode = '22023';
  end if;

  v_campaign_id := cosign_private.require_campaign_application_review_access(
    p_application_id, p_brand_workspace_id
  );
  select * into v_application from public.campaign_applications application
    where application.id = p_application_id
      and application.campaign_id = v_campaign_id for update;
  if not found then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  if v_application.campaign_version <> p_campaign_version then
    raise exception 'application_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_prior from cosign_private.application_decision_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.application_id <> p_application_id
        or v_prior.operation <> 'mark_under_review'
        or v_prior.expected_state <> p_expected_state then
      raise exception 'application_decision_request_conflict' using errcode = '23505';
    end if;
    return v_prior.resulting_state;
  end if;

  if v_application.state <> p_expected_state then
    raise exception 'application_decision_state_conflict' using errcode = 'P0001';
  end if;

  update public.campaign_applications
    set state = 'under_review'
    where id = p_application_id
      and campaign_version = p_campaign_version
      and state = p_expected_state;
  if not found then
    raise exception 'application_decision_state_conflict' using errcode = 'P0001';
  end if;

  insert into cosign_private.application_decision_requests (
    actor_user_id, request_id, application_id, operation,
    expected_state, resulting_state, deal_id
  ) values (
    v_actor, p_request_id, p_application_id, 'mark_under_review',
    p_expected_state, 'under_review', null
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_marked_under_review', 'application',
    p_application_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', v_application.campaign_id,
      'campaign_version', v_application.campaign_version,
      'prior_state', p_expected_state,
      'resulting_state', 'under_review'
    )
  );
  return 'under_review';
end;
$$;

create or replace function public.pass_campaign_application(
  p_application_id uuid,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns public.cosign_application_state
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign_id uuid;
  v_application public.campaign_applications%rowtype;
  v_prior cosign_private.application_decision_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_application_id is null or p_request_id is null
      or p_expected_state is null
      or p_expected_state not in ('submitted', 'under_review') then
    raise exception 'invalid_application_decision' using errcode = '22023';
  end if;

  v_campaign_id := cosign_private.require_campaign_application_review_access(p_application_id);
  select * into v_application from public.campaign_applications application
    where application.id = p_application_id
      and application.campaign_id = v_campaign_id for update;
  if not found then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.application_decision_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.application_id <> p_application_id
        or v_prior.operation <> 'pass'
        or v_prior.expected_state <> p_expected_state then
      raise exception 'application_decision_request_conflict'
        using errcode = '23505';
    end if;
    if v_application.state <> v_prior.resulting_state then
      raise exception 'application_decision_state_conflict'
        using errcode = 'P0001';
    end if;
    return v_prior.resulting_state;
  end if;

  if v_application.state <> p_expected_state then
    raise exception 'application_decision_state_conflict'
      using errcode = 'P0001';
  end if;
  update public.campaign_applications
    set state = 'passed'
    where id = p_application_id and state = p_expected_state;
  if not found then
    raise exception 'application_decision_state_conflict'
      using errcode = 'P0001';
  end if;
  insert into cosign_private.application_decision_requests (
    actor_user_id, request_id, application_id, operation,
    expected_state, resulting_state
  ) values (v_actor, p_request_id, p_application_id, 'pass',
    p_expected_state, 'passed');
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_passed', 'application',
    p_application_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', v_application.campaign_id,
      'campaign_version', v_application.campaign_version,
      'prior_state', p_expected_state
    )
  );
  return 'passed';
end;
$$;

commit;

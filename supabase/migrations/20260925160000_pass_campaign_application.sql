-- A Brand's private Pass decision is a server transition, not a Creator Deals row.
-- Forward intent: active Brand member, expected state, one exact-key retry,
-- one audit event, and no Creator-facing passed status or notification.
-- Backfill: none. Existing submitted applications remain reviewable.
-- RLS: the private request ledger has no client grants or policies; the RPC
-- checks current active membership before examining or changing the row.
-- Repair: forward-only correction path if product policy later permits it.
-- Test: pass_campaign_application.sql covers role, stale-state, and retries.

create table cosign_private.application_decision_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  application_id uuid not null
    references public.campaign_applications (id) on delete restrict,
  operation text not null check (operation = 'pass'),
  expected_state public.cosign_application_state not null,
  resulting_state public.cosign_application_state not null
    check (resulting_state = 'passed'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.application_decision_requests enable row level security;
revoke all on cosign_private.application_decision_requests
  from public, anon, authenticated;

create function public.pass_campaign_application(
  p_application_id uuid,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns public.cosign_application_state
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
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

  select * into v_application from public.campaign_applications application
    where application.id = p_application_id for update;
  if v_application.id is null or not exists (
    select 1 from public.campaigns campaign
      join public.brand_memberships membership
        on membership.workspace_id = campaign.brand_workspace_id
      where campaign.id = v_application.campaign_id
        and membership.user_id = v_actor
        and membership.revoked_at is null
  ) then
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
revoke all on function public.pass_campaign_application(
  uuid, public.cosign_application_state, uuid
) from public, anon, authenticated;
grant execute on function public.pass_campaign_application(
  uuid, public.cosign_application_state, uuid
) to authenticated;

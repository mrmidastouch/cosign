-- Read back a prior Brand application acceptance after an interrupted client
-- response. The receipt is tied to its original actor, request, state and deal.

begin;

create function public.get_my_brand_application_acceptance_receipt(
  p_application_id uuid,
  p_campaign_id uuid,
  p_brand_workspace_id uuid,
  p_campaign_version integer,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_application public.campaign_applications%rowtype;
  v_campaign public.campaigns%rowtype;
  v_request cosign_private.application_decision_requests%rowtype;
begin
  if v_actor is null or p_application_id is null or p_campaign_id is null
      or p_brand_workspace_id is null or p_campaign_version is null
      or p_campaign_version < 1 or p_expected_state is null
      or p_expected_state not in ('submitted', 'under_review')
      or p_request_id is null then
    return null;
  end if;

  select application.* into v_application
  from public.campaign_applications application
  where application.id = p_application_id
    and application.campaign_id = p_campaign_id
    and application.campaign_version = p_campaign_version
    and application.state = 'accepted';
  if v_application.id is null then
    return null;
  end if;

  select campaign.* into v_campaign
  from public.campaigns campaign
  where campaign.id = p_campaign_id
    and campaign.brand_workspace_id = p_brand_workspace_id;
  if v_campaign.id is null
      or not cosign_private.brand_workspace_member_has_permission(
        p_brand_workspace_id, v_actor, 'review_applications', p_campaign_id
      ) then
    return null;
  end if;

  select request.* into v_request
  from cosign_private.application_decision_requests request
  where request.actor_user_id = v_actor
    and request.request_id = p_request_id
    and request.application_id = p_application_id
    and request.operation = 'accept'
    and request.expected_state = p_expected_state
    and request.resulting_state = 'accepted';
  if v_request.request_id is null or v_request.deal_id is null
      or not exists (
        select 1 from public.deals deal
        where deal.id = v_request.deal_id
          and deal.application_id = p_application_id
          and deal.campaign_id = p_campaign_id
          and deal.brand_workspace_id = p_brand_workspace_id
          and deal.campaign_version = p_campaign_version
      )
      or not exists (
        select 1 from public.audit_events audit
        where audit.actor_user_id = v_actor
          and audit.action = 'campaign_application_accepted'
          and audit.subject_type = 'application'
          and audit.subject_id = p_application_id
          and audit.request_id = p_request_id
          and audit.details->>'deal_id' = v_request.deal_id::text
          and audit.details->>'campaign_id' = p_campaign_id::text
          and audit.details->>'campaign_version' = p_campaign_version::text
          and audit.details->>'prior_state' = p_expected_state::text
      ) then
    return null;
  end if;

  -- Deliberately do not require the campaign to remain open or the deal to
  -- remain at its initial stage. A prior exact acceptance is still recoverable
  -- while the current reviewer retains access to this campaign.
  return v_request.deal_id;
end;
$$;

revoke all on function public.get_my_brand_application_acceptance_receipt(
  uuid, uuid, uuid, integer, public.cosign_application_state, uuid
) from public, anon, service_role;
grant execute on function public.get_my_brand_application_acceptance_receipt(
  uuid, uuid, uuid, integer, public.cosign_application_state, uuid
) to authenticated;

comment on function public.get_my_brand_application_acceptance_receipt(
  uuid, uuid, uuid, integer, public.cosign_application_state, uuid
) is 'Read-only exact receipt for a prior Brand application acceptance by the same actor and request. Requires current assigned campaign review permission and returns only the accepted deal UUID.';

commit;

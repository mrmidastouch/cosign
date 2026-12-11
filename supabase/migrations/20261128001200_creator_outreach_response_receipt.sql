begin;

create function public.get_my_creator_outreach_response_receipt(
  p_expected_actor_id uuid,
  p_deal_id uuid,
  p_expected_state public.cosign_outreach_offer_state,
  p_action text,
  p_request_id uuid
)
returns table (
  request_id uuid, deal_id uuid, expected_state public.cosign_outreach_offer_state,
  action text, creator_response text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_expected_actor_id is distinct from v_actor then
    return;
  end if;
  if p_deal_id is null or p_expected_state is null or p_request_id is null
      or p_action is null or p_action not in ('accept', 'decline')
      or p_expected_state not in ('sent', 'opened', 'negotiating', 'contract_ready') then
    raise exception 'invalid_campaign_outreach_response' using errcode = '22023';
  end if;

  return query
    select request.request_id, request.deal_id, request.expected_state, request.action, request.resulting_response
    from cosign_private.campaign_outreach_response_requests request
    join public.deals deal on deal.id = request.deal_id and deal.creator_user_id = v_actor
    join public.campaign_outreach_offers offer
      on offer.id = request.offer_id and offer.id = deal.outreach_offer_id
      and offer.creator_user_id = deal.creator_user_id
      and offer.creator_profile_id = deal.creator_profile_id
      and offer.campaign_id = deal.campaign_id and offer.campaign_version = deal.campaign_version
      and offer.brand_workspace_id = deal.brand_workspace_id
    where request.actor_user_id = v_actor and request.request_id = p_request_id
      and request.deal_id = p_deal_id and request.expected_state = p_expected_state
      and request.action = p_action;
end;
$$;

revoke all on function public.get_my_creator_outreach_response_receipt(
  uuid, uuid, public.cosign_outreach_offer_state, text, uuid
) from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_outreach_response_receipt(
  uuid, uuid, public.cosign_outreach_offer_state, text, uuid
) to authenticated;

comment on function public.get_my_creator_outreach_response_receipt(
  uuid, uuid, public.cosign_outreach_offer_state, text, uuid
) is 'Reads an exact historical invitation response for its current Creator owner. Does not answer or expire the invitation.';

commit;

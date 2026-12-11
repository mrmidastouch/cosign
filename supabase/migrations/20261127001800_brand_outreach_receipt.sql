-- Recover the exact Deal UUID when a Brand outreach response is lost after
-- commit. The receipt reveals no message or other participant data and is
-- available only while the caller retains current campaign messaging access.

begin;

create function public.get_my_brand_campaign_outreach_receipt(
  p_expected_actor_id uuid,
  p_workspace_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_creator_profile_id uuid,
  p_request_id uuid,
  p_message_id uuid,
  p_message text
)
returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_body text := pg_catalog.regexp_replace(
    p_message, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_deal_id uuid;
begin
  if v_actor is null
      or p_expected_actor_id is distinct from v_actor
      or p_workspace_id is null
      or p_campaign_id is null
      or p_expected_version is null or p_expected_version < 1
      or p_creator_profile_id is null
      or p_request_id is null
      or p_message_id is null
      or p_message is null
      or pg_catalog.char_length(p_message) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    return null;
  end if;

  if not exists (
    select 1
    from public.campaigns campaign
    where campaign.id = p_campaign_id
      and campaign.brand_workspace_id = p_workspace_id
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'message_creators', p_campaign_id
      )
  ) then
    return null;
  end if;

  select request.deal_id into v_deal_id
  from cosign_private.campaign_outreach_requests request
  join public.campaign_outreach_offers offer
    on offer.id = request.offer_id
   and offer.initial_message_id = request.message_id
   and offer.created_by_user_id = request.actor_user_id
   and offer.brand_workspace_id = p_workspace_id
   and offer.campaign_id = request.campaign_id
   and offer.campaign_version = request.campaign_version
   and offer.creator_profile_id = request.creator_profile_id
  join public.deals deal
    on deal.id = request.deal_id
   and deal.outreach_offer_id = offer.id
   and deal.campaign_id = request.campaign_id
   and deal.campaign_version = request.campaign_version
   and deal.brand_workspace_id = p_workspace_id
   and deal.creator_profile_id = request.creator_profile_id
   and deal.creator_user_id = offer.creator_user_id
  join public.deal_private_messages message
    on message.id = request.message_id
   and message.deal_id = deal.id
   and message.sender_user_id = request.actor_user_id
   and message.body = v_body
  where request.actor_user_id = v_actor
    and request.request_id = p_request_id
    and request.campaign_id = p_campaign_id
    and request.campaign_version = p_expected_version
    and request.creator_profile_id = p_creator_profile_id
    and request.message_id = p_message_id;

  return v_deal_id;
end;
$$;

revoke all on function public.get_my_brand_campaign_outreach_receipt(
  uuid, uuid, uuid, integer, uuid, uuid, uuid, text
) from public, anon, service_role;
grant execute on function public.get_my_brand_campaign_outreach_receipt(
  uuid, uuid, uuid, integer, uuid, uuid, uuid, text
) to authenticated;

comment on function public.get_my_brand_campaign_outreach_receipt(
  uuid, uuid, uuid, integer, uuid, uuid, uuid, text
) is 'Read-only exact receipt for a committed Brand outreach invitation by the same actor, request, campaign, Creator, and normalized message. Requires current assigned campaign message_creators permission and returns only the Deal UUID.';

commit;

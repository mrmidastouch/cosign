-- Recover a committed send by its client message ID after a lost response.
create function public.get_my_campaign_room_send_receipt(
  p_campaign_id uuid, p_channel text, p_message_id uuid
)
returns table (message_id uuid, body text)
language sql stable security definer set search_path = ''
as $$
  select message.id, message.body
  from public.campaign_room_messages message
  join public.campaigns campaign on campaign.id = message.campaign_id
  where message.id = p_message_id
    and message.campaign_id = p_campaign_id
    and message.channel = p_channel
    and message.sender_user_id = auth.uid()
    and (
      cosign_private.brand_workspace_member_has_permission(
        campaign.brand_workspace_id, auth.uid(), 'message_creators', campaign.id
      ) or exists (
        select 1 from public.deals deal
        where deal.campaign_id = campaign.id and deal.creator_user_id = auth.uid()
      )
    );
$$;

revoke all on function public.get_my_campaign_room_send_receipt(uuid,text,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_campaign_room_send_receipt(uuid,text,uuid)
  to authenticated;

comment on function public.get_my_campaign_room_send_receipt(uuid,text,uuid) is
  'Returns the original sender''s persisted Campaign Room message body while the sender retains room read access.';

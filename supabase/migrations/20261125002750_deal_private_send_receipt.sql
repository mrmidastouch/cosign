-- Recover a sender's exact committed deal message independently of pagination.
create function public.get_my_deal_private_send_receipt(p_deal_id uuid, p_message_id uuid)
returns table (message_id uuid, body text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_message_id is null then
    raise exception 'invalid_deal_message_query' using errcode = '22023';
  end if;
  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null or not (
    v_deal.creator_user_id = v_actor or
    cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'message_creators', v_deal.campaign_id
    )
  ) then
    raise exception 'deal_thread_unavailable' using errcode = '42501';
  end if;

  return query
    select message.id, message.body
    from public.deal_private_messages message
    where message.id = p_message_id
      and message.deal_id = p_deal_id
      and message.sender_user_id = v_actor;
end;
$$;

revoke all on function public.get_my_deal_private_send_receipt(uuid,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_deal_private_send_receipt(uuid,uuid)
  to authenticated;

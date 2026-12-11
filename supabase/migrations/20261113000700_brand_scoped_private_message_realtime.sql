-- BR-016: Realtime invalidations must use the same campaign-scoped messaging
-- permission as the authorized message-list RPCs. Broadcast payloads are empty,
-- but delivery timing still reveals private conversation activity.
create or replace function cosign_private.can_read_private_message_topic(
  p_topic text
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_parts text[];
  v_actor uuid := auth.uid();
begin
  if v_actor is null or p_topic is null then
    return false;
  end if;

  v_parts := pg_catalog.regexp_match(
    p_topic,
    '^deal:([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}):messages$'
  );
  if v_parts is not null then
    return exists (
      select 1
      from public.deals deal
      where deal.id = v_parts[1]::uuid
        and (
          deal.creator_user_id = v_actor
          or cosign_private.brand_workspace_member_has_permission(
            deal.brand_workspace_id,
            v_actor,
            'message_creators',
            deal.campaign_id
          )
        )
    );
  end if;

  v_parts := pg_catalog.regexp_match(
    p_topic,
    '^campaign:([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}):channel:(main|announcement):messages$'
  );
  if v_parts is not null then
    return exists (
      select 1
      from public.campaigns campaign
      where campaign.id = v_parts[1]::uuid
        and (
          cosign_private.brand_workspace_member_has_permission(
            campaign.brand_workspace_id,
            v_actor,
            'message_creators',
            campaign.id
          )
          or exists (
            select 1
            from public.deals deal
            where deal.campaign_id = campaign.id
              and deal.creator_user_id = v_actor
          )
        )
    );
  end if;

  return false;
end;
$$;
revoke all on function cosign_private.can_read_private_message_topic(text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_private_message_topic(text)
  to authenticated;
comment on function cosign_private.can_read_private_message_topic(text) is
  'Authorizes private deal and campaign message invalidations only for the Creator or a Brand member with campaign-scoped message_creators permission; never returns message data.';

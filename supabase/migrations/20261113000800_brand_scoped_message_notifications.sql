-- BR-016: Brand message alerts must follow the same campaign-scoped
-- message_creators grant as private-message reads and Realtime invalidations.
-- Keep historical notification rows, but hide them from newly unassigned
-- members and drop unauthorized recipients before creating new in-app alerts.

begin;

create function cosign_private.brand_member_can_receive_campaign_messages(
  p_workspace_id uuid,
  p_user_id uuid,
  p_campaign_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_user_id
      and membership.revoked_at is null
      and (
        membership.role = 'owner'
        or exists (
          select 1
          from public.brand_workspace_member_access access
          join public.brand_workspace_campaign_assignments assignment
            on assignment.workspace_id = access.workspace_id
            and assignment.user_id = access.user_id
            and assignment.campaign_id = p_campaign_id
          where access.workspace_id = membership.workspace_id
            and access.user_id = membership.user_id
            and access.can_message_creators
        )
      )
  );
$$;
revoke all on function
  cosign_private.brand_member_can_receive_campaign_messages(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.guard_message_notification_recipient()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_campaign_id uuid;
  v_workspace_id uuid;
  v_creator_id uuid;
begin
  if tg_table_name = 'deal_message_notification_outbox' then
    select deal.campaign_id, deal.brand_workspace_id, deal.creator_user_id
      into v_campaign_id, v_workspace_id, v_creator_id
    from public.deal_private_messages message
    join public.deals deal on deal.id = message.deal_id
    where message.id = new.message_id;
    if v_campaign_id is null then return null; end if;
    if new.recipient_user_id = v_creator_id
        or cosign_private.brand_member_can_receive_campaign_messages(
          v_workspace_id, new.recipient_user_id, v_campaign_id
        ) then
      return new;
    end if;
    return null;
  end if;

  if tg_table_name = 'campaign_room_notification_outbox' then
    select campaign.id, campaign.brand_workspace_id
      into v_campaign_id, v_workspace_id
    from public.campaign_room_messages message
    join public.campaigns campaign on campaign.id = message.campaign_id
    where message.id = new.message_id;
    if v_campaign_id is null then return null; end if;
    if exists (
      select 1 from public.deals deal
      where deal.campaign_id = v_campaign_id
        and deal.creator_user_id = new.recipient_user_id
        and deal.stage not in ('completed', 'read_only_archive')
    ) or cosign_private.brand_member_can_receive_campaign_messages(
      v_workspace_id, new.recipient_user_id, v_campaign_id
    ) then
      return new;
    end if;
    return null;
  end if;

  return null;
end;
$$;
revoke all on function cosign_private.guard_message_notification_recipient()
  from public, anon, authenticated, service_role;

create trigger deal_message_notification_recipient_scope
  before insert on cosign_private.deal_message_notification_outbox
  for each row execute function cosign_private.guard_message_notification_recipient();
create trigger campaign_room_notification_recipient_scope
  before insert on cosign_private.campaign_room_notification_outbox
  for each row execute function cosign_private.guard_message_notification_recipient();

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_message_scope;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_message_scope(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select case
    when notification.event_type = 'private_message'
      or notification.source_kind = 'private' then exists (
        select 1
        from public.deal_private_messages message
        join public.deals deal on deal.id = message.deal_id
        where message.id = notification.source_message_id
          and message.sender_user_id <> p_actor
          and notification.recipient_user_id = p_actor
          and notification.event_type = 'private_message'
          and notification.source_kind = 'private'
          and notification.campaign_id = deal.campaign_id
          and notification.deal_id = deal.id
          and notification.brand_workspace_id = deal.brand_workspace_id
          and notification.created_at = message.sent_at
          and (
            (notification.recipient_role = 'creator'
              and deal.creator_user_id = p_actor
              and notification.target_path =
                '/deals/' || deal.id::text || '/messages')
            or (notification.recipient_role = 'brand'
              and notification.target_path = '/brand/inbox/' || deal.id::text
                || '?workspace=' || deal.brand_workspace_id::text
              and cosign_private.brand_member_can_receive_campaign_messages(
                deal.brand_workspace_id, p_actor, deal.campaign_id
              ))
          )
      )
    when notification.event_type in (
        'campaign_announcement', 'campaign_room_message'
      ) or notification.source_kind = 'room' then exists (
        select 1
        from public.campaign_room_messages message
        join public.campaigns campaign on campaign.id = message.campaign_id
        where message.id = notification.source_message_id
          and message.sender_user_id <> p_actor
          and notification.recipient_user_id = p_actor
          and notification.source_kind = 'room'
          and notification.campaign_id = campaign.id
          and notification.brand_workspace_id = campaign.brand_workspace_id
          and notification.created_at = message.sent_at
          and ((message.channel = 'announcement'
                and notification.event_type = 'campaign_announcement')
            or (message.channel = 'main'
                and notification.event_type = 'campaign_room_message'))
          and (
            (notification.recipient_role = 'brand'
              and notification.deal_id is null
              and notification.target_path = '/brand/inbox/room/'
                || campaign.id::text || '?workspace='
                || campaign.brand_workspace_id::text
              and cosign_private.brand_member_can_receive_campaign_messages(
                campaign.brand_workspace_id, p_actor, campaign.id
              ))
            or (notification.recipient_role = 'creator'
              and notification.deal_id is not null
              and exists (
                select 1 from public.deals deal
                where deal.id = notification.deal_id
                  and deal.campaign_id = campaign.id
                  and deal.creator_user_id = p_actor
              )
              and notification.target_path = '/deals/'
                || notification.deal_id::text || '/room')
          )
      )
    else cosign_private.can_read_in_app_notification_pre_message_scope(
      p_notification_id, p_actor
    )
  end
  from public.in_app_notifications notification
  where notification.id = p_notification_id;
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

comment on function cosign_private.brand_member_can_receive_campaign_messages(
  uuid, uuid, uuid
) is
  'Checks recipient-side Brand message permission for internal notification triggers without allowing clients to test another member’s access.';
comment on function cosign_private.guard_message_notification_recipient() is
  'Drops message alert recipients who cannot read the corresponding campaign conversation.';
comment on function cosign_private.can_read_in_app_notification(uuid, uuid) is
  'Keeps message alerts readable only while their recipient retains matching deal/campaign message permission.';

commit;

-- Durable in-app notification records for the two canonical message outboxes.
-- No push/email delivery is claimed or marked in the existing outboxes.
-- Backfill: current authorized recipients of prior message intents.
-- RLS: no client table grants; owner reads/marks use party-checked RPCs.
-- Repair: forward migration preserving message IDs and read state.
-- Test: in_app_message_notifications.sql checks deduplication, roles,
-- revocation, read state, and exact target paths.

create table public.in_app_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users (id) on delete restrict,
  recipient_role text not null check (recipient_role in ('creator', 'brand')),
  event_type text not null check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message'
  )),
  source_kind text not null check (source_kind in ('private', 'room')),
  source_message_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  deal_id uuid references public.deals (id) on delete restrict,
  brand_workspace_id uuid not null
    references public.brand_workspaces (id) on delete restrict,
  target_path text not null check (
    pg_catalog.char_length(target_path) between 1 and 512
    and target_path like '/%'
  ),
  created_at timestamptz not null,
  read_at timestamptz,
  in_app_delivered_at timestamptz not null default now(),
  push_state text not null default 'not_configured'
    check (push_state in ('not_configured', 'pending', 'delivered', 'failed')),
  email_state text not null default 'not_configured'
    check (email_state in ('not_configured', 'pending', 'delivered', 'failed')),
  unique (source_kind, source_message_id, recipient_user_id),
  constraint in_app_notifications_role_deal check (
    recipient_role <> 'creator' or deal_id is not null
  )
);
create index in_app_notifications_page_idx
  on public.in_app_notifications
  (recipient_user_id, created_at desc, id desc);
create index in_app_notifications_unread_idx
  on public.in_app_notifications (recipient_user_id)
  where read_at is null;
alter table public.in_app_notifications enable row level security;
revoke all on public.in_app_notifications from public, anon, authenticated;

create function cosign_private.record_message_notification(
  p_kind text, p_message_id uuid, p_recipient uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_deal public.deals%rowtype;
  v_private public.deal_private_messages%rowtype;
  v_room public.campaign_room_messages%rowtype;
  v_campaign public.campaigns%rowtype;
  v_role text;
  v_event text;
  v_target text;
  v_deal_id uuid;
  v_campaign_id uuid;
  v_workspace_id uuid;
  v_created_at timestamptz;
begin
  if p_kind = 'private' then
    select * into v_private from public.deal_private_messages message
      where message.id = p_message_id;
    if v_private.id is null or v_private.sender_user_id = p_recipient then
      return;
    end if;
    select * into v_deal from public.deals deal
      where deal.id = v_private.deal_id;
    if v_deal.id is null then return; end if;
    v_deal_id := v_deal.id;
    v_campaign_id := v_deal.campaign_id;
    v_workspace_id := v_deal.brand_workspace_id;
    v_created_at := v_private.sent_at;
    v_event := 'private_message';
    if p_recipient = v_deal.creator_user_id then
      v_role := 'creator';
      v_target := '/deals/' || v_deal.id::text || '/messages';
    elsif exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = v_deal.brand_workspace_id
        and membership.user_id = p_recipient
        and membership.revoked_at is null
    ) then
      v_role := 'brand';
      v_target := '/brand/inbox/' || v_deal.id::text
        || '?workspace=' || v_deal.brand_workspace_id::text;
    else
      return;
    end if;
  elsif p_kind = 'room' then
    select * into v_room from public.campaign_room_messages message
      where message.id = p_message_id;
    if v_room.id is null or v_room.sender_user_id = p_recipient then
      return;
    end if;
    select * into v_campaign from public.campaigns campaign
      where campaign.id = v_room.campaign_id;
    if v_campaign.id is null then return; end if;
    v_campaign_id := v_campaign.id;
    v_workspace_id := v_campaign.brand_workspace_id;
    v_created_at := v_room.sent_at;
    v_event := case when v_room.channel = 'announcement'
      then 'campaign_announcement' else 'campaign_room_message' end;
    if exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = v_campaign.brand_workspace_id
        and membership.user_id = p_recipient
        and membership.revoked_at is null
    ) then
      v_role := 'brand';
      v_target := '/brand/inbox/room/' || v_campaign.id::text
        || '?workspace=' || v_campaign.brand_workspace_id::text;
    else
      select deal.id into v_deal_id from public.deals deal
        where deal.campaign_id = v_campaign.id
          and deal.creator_user_id = p_recipient
        order by deal.accepted_at desc, deal.id desc limit 1;
      if v_deal_id is null then return; end if;
      v_role := 'creator';
      v_target := '/deals/' || v_deal_id::text || '/room';
    end if;
  else
    raise exception 'invalid_notification_source' using errcode = '22023';
  end if;
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    p_recipient, v_role, v_event, p_kind,
    p_message_id, v_campaign_id, v_deal_id, v_workspace_id,
    v_target, v_created_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
end;
$$;
revoke all on function cosign_private.record_message_notification(
  text, uuid, uuid
) from public, anon, authenticated;

create function cosign_private.record_message_notification_from_outbox()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.record_message_notification(
    case when TG_TABLE_NAME = 'deal_message_notification_outbox'
      then 'private' else 'room' end,
    new.message_id, new.recipient_user_id
  );
  return new;
end;
$$;
revoke all on function cosign_private.record_message_notification_from_outbox()
  from public, anon, authenticated;
create trigger deal_message_record_in_app_notification
  after insert on cosign_private.deal_message_notification_outbox
  for each row execute function
    cosign_private.record_message_notification_from_outbox();
create trigger campaign_room_record_in_app_notification
  after insert on cosign_private.campaign_room_notification_outbox
  for each row execute function
    cosign_private.record_message_notification_from_outbox();

do $$
declare v_row record;
begin
  for v_row in select message_id, recipient_user_id
      from cosign_private.deal_message_notification_outbox loop
    perform cosign_private.record_message_notification(
      'private', v_row.message_id, v_row.recipient_user_id
    );
  end loop;
  for v_row in select message_id, recipient_user_id
      from cosign_private.campaign_room_notification_outbox loop
    perform cosign_private.record_message_notification(
      'room', v_row.message_id, v_row.recipient_user_id
    );
  end loop;
end;
$$;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.in_app_notifications notification
    where notification.id = p_notification_id
      and notification.recipient_user_id = p_actor
      and (
        (notification.recipient_role = 'brand' and exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = notification.brand_workspace_id
            and membership.user_id = p_actor
            and membership.revoked_at is null
        ))
        or (notification.recipient_role = 'creator' and exists (
          select 1 from public.deals deal
          where deal.id = notification.deal_id
            and deal.creator_user_id = p_actor
        ))
      )
  );
$$;
revoke all on function cosign_private.can_read_in_app_notification(
  uuid, uuid
) from public, anon, authenticated;

create function public.list_my_in_app_notifications(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  notification_id uuid,
  event_type text,
  source_message_id uuid,
  campaign_id uuid,
  deal_id uuid,
  target_path text,
  created_at timestamptz,
  read_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_notification_page' using errcode = '22023';
  end if;
  return query
    select notification.id, notification.event_type,
      notification.source_message_id, notification.campaign_id,
      notification.deal_id, notification.target_path,
      notification.created_at, notification.read_at
    from public.in_app_notifications notification
    where notification.recipient_user_id = v_actor
      and cosign_private.can_read_in_app_notification(
        notification.id, v_actor
      )
      and (p_before_at is null or
        (notification.created_at, notification.id) <
        (p_before_at, p_before_id))
    order by notification.created_at desc, notification.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_in_app_notifications(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_my_in_app_notifications(
  timestamptz, uuid, integer
) to authenticated;

create function public.count_my_unread_in_app_notifications()
returns integer
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_count integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select pg_catalog.count(*)::integer into v_count
    from public.in_app_notifications notification
    where notification.recipient_user_id = v_actor
      and notification.read_at is null
      and cosign_private.can_read_in_app_notification(
        notification.id, v_actor
      );
  return v_count;
end;
$$;
revoke all on function public.count_my_unread_in_app_notifications()
  from public, anon, authenticated;
grant execute on function public.count_my_unread_in_app_notifications()
  to authenticated;

create function public.mark_my_in_app_notification_read(p_notification_id uuid)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_read_at timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_notification_id is null then
    raise exception 'invalid_notification' using errcode = '22023';
  end if;
  update public.in_app_notifications notification
    set read_at = coalesce(notification.read_at, now())
    where notification.id = p_notification_id
      and cosign_private.can_read_in_app_notification(
        notification.id, v_actor
      )
    returning notification.read_at into v_read_at;
  if v_read_at is null then
    raise exception 'notification_unavailable' using errcode = '42501';
  end if;
  return v_read_at;
end;
$$;
revoke all on function public.mark_my_in_app_notification_read(uuid)
  from public, anon, authenticated;
grant execute on function public.mark_my_in_app_notification_read(uuid)
  to authenticated;

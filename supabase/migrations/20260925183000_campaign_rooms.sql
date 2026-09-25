-- One shared room belongs to each canonical campaign. Main chat and Brand
-- announcements are distinct channels within that room; private deal threads
-- remain separate records. Accepted Creators and active Brand members may
-- read; only Brand members may broadcast an announcement.
-- Backfill: one empty room for every existing campaign.
-- RLS: clients have no direct room/message/outbox table grants. Definer RPCs
-- check current party membership on each read/write.
-- Repair: forward migrations preserve room messages and audit history.
-- Test: campaign_rooms.sql covers roles, channel permission, retries, archive,
-- privacy, backfill, new-campaign trigger, and outbox deduplication.

create table public.campaign_rooms (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null unique
    references public.campaigns (id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint campaign_rooms_pair_key unique (id, campaign_id)
);
alter table public.campaign_rooms enable row level security;
revoke all on public.campaign_rooms from public, anon, authenticated;

create function cosign_private.create_campaign_room()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.campaign_rooms (campaign_id) values (new.id);
  return new;
end;
$$;
revoke all on function cosign_private.create_campaign_room()
  from public, anon, authenticated;
create trigger campaigns_create_room
  after insert on public.campaigns
  for each row execute function cosign_private.create_campaign_room();
insert into public.campaign_rooms (campaign_id)
  select id from public.campaigns on conflict (campaign_id) do nothing;

create table public.campaign_room_messages (
  id uuid primary key,
  campaign_id uuid not null
    references public.campaigns (id) on delete restrict,
  room_id uuid not null,
  channel text not null check (channel in ('main', 'announcement')),
  sender_user_id uuid not null
    references auth.users (id) on delete restrict,
  sender_role text not null check (sender_role in ('brand', 'creator')),
  body text not null check (
    body = pg_catalog.regexp_replace(
      body, '^[[:space:]]+|[[:space:]]+$', '', 'g')
    and pg_catalog.char_length(body) between 1 and 4000
  ),
  sent_at timestamptz not null default now(),
  constraint campaign_room_messages_room_fk
    foreign key (room_id, campaign_id)
    references public.campaign_rooms (id, campaign_id) on delete restrict
);
create index campaign_room_messages_page_idx
  on public.campaign_room_messages (
    campaign_id, channel, sent_at desc, id desc
  );
alter table public.campaign_room_messages enable row level security;
revoke all on public.campaign_room_messages from public, anon, authenticated;

create table cosign_private.campaign_room_notification_outbox (
  message_id uuid not null
    references public.campaign_room_messages (id) on delete restrict,
  recipient_user_id uuid not null
    references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0),
  primary key (message_id, recipient_user_id)
);
create index campaign_room_outbox_pending_idx
  on cosign_private.campaign_room_notification_outbox (created_at)
  where delivered_at is null;
alter table cosign_private.campaign_room_notification_outbox
  enable row level security;
revoke all on cosign_private.campaign_room_notification_outbox
  from public, anon, authenticated;

create function public.send_campaign_room_message(
  p_campaign_id uuid, p_message_id uuid, p_channel text, p_body text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_room_id uuid;
  v_is_brand boolean;
  v_is_creator boolean;
  v_creator_active boolean;
  v_body text := pg_catalog.regexp_replace(
    p_body, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_existing public.campaign_room_messages%rowtype;
  v_inserted_id uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_message_id is null
      or p_channel not in ('main', 'announcement') or p_body is null
      or pg_catalog.char_length(p_body) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    raise exception 'invalid_campaign_room_message' using errcode = '22023';
  end if;
  -- Serialize sends against a future campaign archive transition.
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  select exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) into v_is_brand;
  select exists (
    select 1 from public.deals deal
    where deal.campaign_id = v_campaign.id
      and deal.creator_user_id = v_actor
  ) into v_is_creator;
  if not (v_is_brand or v_is_creator) then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  if p_channel = 'announcement' and not v_is_brand then
    raise exception 'announcement_permission_denied' using errcode = '42501';
  end if;
  select id into v_room_id from public.campaign_rooms
    where campaign_id = v_campaign.id;
  if v_room_id is null then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;

  select * into v_existing from public.campaign_room_messages message
    where message.id = p_message_id;
  if v_existing.id is not null then
    if v_existing.campaign_id <> v_campaign.id
        or v_existing.sender_user_id <> v_actor
        or v_existing.channel <> p_channel
        or v_existing.body <> v_body then
      raise exception 'campaign_room_request_conflict' using errcode = '23505';
    end if;
    return v_existing.id;
  end if;
  if v_campaign.state in ('archived', 'removed') then
    raise exception 'campaign_room_read_only' using errcode = '55000';
  end if;
  if not v_is_brand then
    select exists (
      select 1 from public.deals deal
      where deal.campaign_id = v_campaign.id
        and deal.creator_user_id = v_actor
        and deal.stage not in ('completed', 'read_only_archive')
    ) into v_creator_active;
    if not v_creator_active then
      raise exception 'campaign_room_read_only' using errcode = '55000';
    end if;
  end if;

  insert into public.campaign_room_messages (
    id, campaign_id, room_id, channel, sender_user_id, sender_role, body
  ) values (
    p_message_id, v_campaign.id, v_room_id, p_channel, v_actor,
    case when v_is_brand then 'brand' else 'creator' end, v_body
  ) on conflict (id) do nothing returning id into v_inserted_id;
  if v_inserted_id is null then
    select * into v_existing from public.campaign_room_messages message
      where message.id = p_message_id;
    if v_existing.id is null or v_existing.campaign_id <> v_campaign.id
        or v_existing.sender_user_id <> v_actor
        or v_existing.channel <> p_channel
        or v_existing.body <> v_body then
      raise exception 'campaign_room_request_conflict' using errcode = '23505';
    end if;
    return v_existing.id;
  end if;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case when p_channel = 'announcement'
      then 'campaign_announcement_posted'
      else 'campaign_room_message_sent' end,
    'campaign_room_message', p_message_id, p_message_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', v_campaign.id, 'channel', p_channel
    )
  );
  insert into cosign_private.campaign_room_notification_outbox (
    message_id, recipient_user_id
  )
    select p_message_id, recipient.user_id
    from (
      select distinct deal.creator_user_id as user_id
      from public.deals deal
      where deal.campaign_id = v_campaign.id
        and deal.stage not in ('completed', 'read_only_archive')
      union
      select membership.user_id
      from public.brand_memberships membership
      where membership.workspace_id = v_campaign.brand_workspace_id
        and membership.revoked_at is null
    ) recipient
    where recipient.user_id <> v_actor;
  return p_message_id;
end;
$$;
revoke all on function public.send_campaign_room_message(
  uuid, uuid, text, text
) from public, anon, authenticated;
grant execute on function public.send_campaign_room_message(
  uuid, uuid, text, text
) to authenticated;

create function public.list_campaign_room_messages(
  p_campaign_id uuid,
  p_channel text,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  message_id uuid,
  body text,
  sent_at timestamptz,
  sender_role text,
  sent_by_me boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_channel not in ('main', 'announcement')
      or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_campaign_room_query' using errcode = '22023';
  end if;
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id;
  if v_campaign.id is null or not (
    exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = v_campaign.brand_workspace_id
        and membership.user_id = v_actor
        and membership.revoked_at is null
    ) or exists (
      select 1 from public.deals deal
      where deal.campaign_id = v_campaign.id
        and deal.creator_user_id = v_actor
    )
  ) then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  return query
    select message.id, message.body, message.sent_at,
      message.sender_role,
      message.sender_user_id = v_actor
    from public.campaign_room_messages message
    where message.campaign_id = v_campaign.id
      and message.channel = p_channel
      and (p_before_at is null or
        (message.sent_at, message.id) < (p_before_at, p_before_id))
    order by message.sent_at desc, message.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_campaign_room_messages(
  uuid, text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_campaign_room_messages(
  uuid, text, timestamptz, uuid, integer
) to authenticated;

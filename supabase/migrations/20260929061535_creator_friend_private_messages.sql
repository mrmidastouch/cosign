-- Persistent private Creator-to-Creator messages for accepted friend pairs.
-- Forward intent: one thread per durable friend connection, ordered messages,
-- exact client-ID retries, participant-only reads, and in-app notifications.
-- Backfill: create an empty thread for existing accepted friend connections.
-- RLS: message/thread/outbox/rate tables have no client grants; access uses
-- narrowly scoped Creator RPCs with auth.uid(), accepted friendship, and block checks.
-- Repair: forward-only; preserve threads/messages and notification read state.
-- Test: creator_friend_private_messages.sql covers privacy, transitions,
-- retries, notification paths, rate limits, and message-body isolation.

create table public.creator_friend_threads (
  id uuid primary key default gen_random_uuid(),
  connection_id uuid not null unique
    references public.creator_friend_connections (id) on delete restrict,
  created_at timestamptz not null default now()
);
alter table public.creator_friend_threads enable row level security;
revoke all on public.creator_friend_threads from public, anon, authenticated;

create function cosign_private.ensure_creator_friend_thread()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.state = 'accepted' then
    insert into public.creator_friend_threads (connection_id)
      values (new.id) on conflict (connection_id) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.ensure_creator_friend_thread()
  from public, anon, authenticated;
create trigger creator_friend_connections_ensure_thread
  after insert or update of state on public.creator_friend_connections
  for each row execute function cosign_private.ensure_creator_friend_thread();
insert into public.creator_friend_threads (connection_id)
  select id from public.creator_friend_connections where state = 'accepted'
  on conflict (connection_id) do nothing;

create table public.creator_friend_messages (
  id uuid primary key,
  thread_id uuid not null references public.creator_friend_threads (id)
    on delete restrict,
  sender_user_id uuid not null references auth.users (id) on delete restrict,
  body text not null check (
    body = pg_catalog.regexp_replace(
      body, '^[[:space:]]+|[[:space:]]+$', '', 'g'
    ) and pg_catalog.char_length(body) between 1 and 4000
  ),
  sent_at timestamptz not null default now()
);
create index creator_friend_messages_page_idx
  on public.creator_friend_messages (thread_id, sent_at desc, id desc);
alter table public.creator_friend_messages enable row level security;
revoke all on public.creator_friend_messages from public, anon, authenticated;

create table cosign_private.creator_friend_message_rate_events (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  message_id uuid not null,
  occurred_at timestamptz not null default now(),
  primary key (actor_user_id, message_id)
);
create index creator_friend_message_rate_idx
  on cosign_private.creator_friend_message_rate_events
  (actor_user_id, occurred_at desc);
alter table cosign_private.creator_friend_message_rate_events
  enable row level security;
revoke all on cosign_private.creator_friend_message_rate_events
  from public, anon, authenticated;

create table cosign_private.creator_friend_message_notification_outbox (
  message_id uuid not null references public.creator_friend_messages (id)
    on delete restrict,
  recipient_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0),
  primary key (message_id, recipient_user_id)
);
create index creator_friend_message_outbox_pending_idx
  on cosign_private.creator_friend_message_notification_outbox (created_at)
  where delivered_at is null;
alter table cosign_private.creator_friend_message_notification_outbox
  enable row level security;
revoke all on cosign_private.creator_friend_message_notification_outbox
  from public, anon, authenticated;

create function public.get_creator_friend_thread(p_profile_id uuid)
returns table (
  thread_id uuid,
  connection_id uuid,
  connection_version integer,
  profile_id uuid,
  handle text,
  display_name text,
  avatar_path text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_profile_id is null then
    raise exception 'invalid_creator_friend_thread' using errcode = '22023';
  end if;
  return query
    select thread.id, connection.id, connection.version, profile.id,
      profile.handle, profile.display_name, profile.avatar_path
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    join public.creator_friend_connections connection
      on connection.user_low_id = least(v_actor, profile.owner_user_id)
        and connection.user_high_id = greatest(v_actor, profile.owner_user_id)
        and connection.state = 'accepted'
    join public.creator_friend_threads thread
      on thread.connection_id = connection.id
    where profile.id = p_profile_id and profile.kind = 'creator'
      and profile.owner_user_id <> v_actor
      and not exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = profile.owner_user_id)
          or (block.blocker_user_id = profile.owner_user_id
            and block.blocked_user_id = v_actor)
      )
    limit 1;
end;
$$;
revoke all on function public.get_creator_friend_thread(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_friend_thread(uuid)
  to authenticated;

create function public.list_creator_friend_messages(
  p_thread_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  message_id uuid,
  body text,
  sent_at timestamptz,
  sent_by_me boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_thread public.creator_friend_threads%rowtype;
  v_connection public.creator_friend_connections%rowtype;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_thread_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_friend_message_page' using errcode = '22023';
  end if;
  select * into v_thread from public.creator_friend_threads thread
    where thread.id = p_thread_id;
  if v_thread.id is null then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;
  select * into v_connection from public.creator_friend_connections connection
    where connection.id = v_thread.connection_id
      and v_actor in (connection.user_low_id, connection.user_high_id);
  if v_connection.id is null or v_connection.state <> 'accepted'
      or exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = case
              when v_connection.user_low_id = v_actor then v_connection.user_high_id
              else v_connection.user_low_id end)
          or (block.blocker_user_id = case
              when v_connection.user_low_id = v_actor then v_connection.user_high_id
              else v_connection.user_low_id end
            and block.blocked_user_id = v_actor)
      ) then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;

  return query
    select message.id, message.body, message.sent_at,
      message.sender_user_id = v_actor
    from public.creator_friend_messages message
    where message.thread_id = v_thread.id
      and (p_before_at is null
        or (message.sent_at, message.id) < (p_before_at, p_before_id))
    order by message.sent_at desc, message.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_creator_friend_messages(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_creator_friend_messages(
  uuid, timestamptz, uuid, integer
) to authenticated;

create function public.send_creator_friend_message(
  p_thread_id uuid, p_message_id uuid, p_body text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_thread public.creator_friend_threads%rowtype;
  v_connection public.creator_friend_connections%rowtype;
  v_existing public.creator_friend_messages%rowtype;
  v_body text := pg_catalog.regexp_replace(
    p_body, '^[[:space:]]+|[[:space:]]+$', '', 'g'
  );
  v_recent integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_thread_id is null or p_message_id is null or p_body is null
      or pg_catalog.char_length(p_body) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    raise exception 'invalid_creator_friend_message' using errcode = '22023';
  end if;
  select * into v_thread from public.creator_friend_threads thread
    where thread.id = p_thread_id;
  if v_thread.id is null then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;
  select * into v_connection from public.creator_friend_connections connection
    where connection.id = v_thread.connection_id
      and v_actor in (connection.user_low_id, connection.user_high_id)
    for update;
  if v_connection.id is null then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;

  -- Exact retry confirms an earlier commit before applying the send limit.
  select * into v_existing from public.creator_friend_messages message
    where message.id = p_message_id;
  if v_existing.id is not null then
    if v_existing.thread_id <> v_thread.id
        or v_existing.sender_user_id <> v_actor
        or v_existing.body <> v_body then
      raise exception 'creator_friend_message_request_conflict'
        using errcode = '23505';
    end if;
    return v_existing.id;
  end if;

  if v_connection.state <> 'accepted'
      or exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = case
              when v_connection.user_low_id = v_actor then v_connection.user_high_id
              else v_connection.user_low_id end)
          or (block.blocker_user_id = case
              when v_connection.user_low_id = v_actor then v_connection.user_high_id
              else v_connection.user_low_id end
            and block.blocked_user_id = v_actor)
      ) then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'creator_friend_message_rate:' || v_actor::text, 0
  ));
  delete from cosign_private.creator_friend_message_rate_events event
    where event.actor_user_id = v_actor
      and event.occurred_at <= pg_catalog.now() - interval '1 minute';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.creator_friend_message_rate_events event
    where event.actor_user_id = v_actor
      and event.occurred_at > pg_catalog.now() - interval '1 minute';
  if v_recent >= 30 then
    raise exception 'creator_friend_message_rate_limited' using errcode = '54000';
  end if;

  insert into public.creator_friend_messages (id, thread_id, sender_user_id, body)
    values (p_message_id, v_thread.id, v_actor, v_body);
  insert into cosign_private.creator_friend_message_rate_events (
    actor_user_id, message_id
  ) values (v_actor, p_message_id);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_friend_message_sent', 'creator_friend_message',
    p_message_id, p_message_id,
    pg_catalog.jsonb_build_object('thread_id', v_thread.id)
  );
  insert into cosign_private.creator_friend_message_notification_outbox (
    message_id, recipient_user_id
  ) values (
    p_message_id,
    case when v_connection.user_low_id = v_actor
      then v_connection.user_high_id else v_connection.user_low_id end
  );
  return p_message_id;
end;
$$;
revoke all on function public.send_creator_friend_message(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.send_creator_friend_message(uuid, uuid, text)
  to authenticated;

-- Friend message notification records contain no message text or deal metadata.
alter table public.in_app_notifications alter column campaign_id drop not null;
alter table public.in_app_notifications alter column brand_workspace_id drop not null;
alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null or source_kind = 'friend')
    and (source_kind <> 'friend' or (
      recipient_role = 'creator' and event_type = 'creator_friend_message'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
  );

create function cosign_private.record_creator_friend_message_notification(
  p_message_id uuid, p_recipient uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_message public.creator_friend_messages%rowtype;
  v_thread public.creator_friend_threads%rowtype;
  v_connection public.creator_friend_connections%rowtype;
  v_peer uuid;
  v_peer_profile uuid;
begin
  select * into v_message from public.creator_friend_messages message
    where message.id = p_message_id;
  if v_message.id is null or v_message.sender_user_id = p_recipient then return; end if;
  select * into v_thread from public.creator_friend_threads thread
    where thread.id = v_message.thread_id;
  select * into v_connection from public.creator_friend_connections connection
    where connection.id = v_thread.connection_id;
  if v_connection.id is null or v_connection.state <> 'accepted'
      or p_recipient not in (v_connection.user_low_id, v_connection.user_high_id)
      or v_message.sender_user_id not in (
        v_connection.user_low_id, v_connection.user_high_id
      )
      or exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_connection.user_low_id
            and block.blocked_user_id = v_connection.user_high_id)
          or (block.blocker_user_id = v_connection.user_high_id
            and block.blocked_user_id = v_connection.user_low_id)
      ) then return;
  end if;
  v_peer := v_message.sender_user_id;
  select profile.id into v_peer_profile from public.profiles profile
    where profile.owner_user_id = v_peer and profile.kind = 'creator'
      and profile.published_at is not null;
  if v_peer_profile is null then return; end if;
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    p_recipient, 'creator', 'creator_friend_message', 'friend',
    p_message_id, null, null, null,
    '/app/creator/community/friends/' || v_peer_profile::text || '/messages',
    v_message.sent_at
  ) on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;
end;
$$;
revoke all on function cosign_private.record_creator_friend_message_notification(
  uuid, uuid
) from public, anon, authenticated;

create function cosign_private.record_creator_friend_message_from_outbox()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.record_creator_friend_message_notification(
    new.message_id, new.recipient_user_id
  );
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_friend_message_from_outbox()
  from public, anon, authenticated;
create trigger creator_friend_message_record_notification
  after insert on cosign_private.creator_friend_message_notification_outbox
  for each row execute function
    cosign_private.record_creator_friend_message_from_outbox();

create or replace function cosign_private.can_read_in_app_notification(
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
        or (notification.recipient_role = 'creator' and (
          exists (
            select 1 from public.deals deal
            where deal.id = notification.deal_id
              and deal.creator_user_id = p_actor
          )
          or (notification.source_kind = 'friend'
            and notification.event_type = 'creator_friend_message'
            and exists (
              select 1 from public.creator_friend_messages message
              join public.creator_friend_threads thread
                on thread.id = message.thread_id
              join public.creator_friend_connections connection
                on connection.id = thread.connection_id
              where message.id = notification.source_message_id
                and message.sender_user_id <> p_actor
                and p_actor in (connection.user_low_id, connection.user_high_id)
                and message.sender_user_id in (
                  connection.user_low_id, connection.user_high_id
                ) and connection.state = 'accepted'
                and notification.target_path =
                  '/app/creator/community/friends/' || (
                    select profile.id::text from public.profiles profile
                    where profile.owner_user_id = message.sender_user_id
                      and profile.kind = 'creator' and profile.published_at is not null
                  ) || '/messages'
                and not exists (
                  select 1 from public.creator_friend_blocks block
                  where (block.blocker_user_id = connection.user_low_id
                      and block.blocked_user_id = connection.user_high_id)
                    or (block.blocker_user_id = connection.user_high_id
                      and block.blocked_user_id = connection.user_low_id)
                )
            )
          )
        ))
      )
  );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

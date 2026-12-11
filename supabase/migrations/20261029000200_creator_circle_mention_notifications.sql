-- Notify a current Circle member when a message mentions their published Cosign handle.
-- Scope: Creator Community only; no mention text is copied to push or email.
-- Backfill: none; old messages do not create delayed mention alerts.
-- Access: mention lookup is private; notification and exact-message reads recheck membership.
-- Repair: forward-only; source messages and notifications retain their existing history.
-- Verification: apply to disposable/non-production Staging, then accept with controlled accounts.

begin;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response',
    'application_under_review', 'completion_submitted', 'support_ticket_reply',
    'application_withdrawn', 'application_passed', 'completion_approved',
    'friend_request', 'friend_accepted', 'circle_mention'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support',
        'application_passed', 'friend_request', 'friend_accepted',
        'circle_mention'
      ))
    and (source_kind <> 'friend' or (
      recipient_role = 'creator' and event_type = 'creator_friend_message'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle' or (
      recipient_role = 'creator' and event_type = 'circle_invite'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'friend_request' or (
      recipient_role = 'creator' and event_type = 'friend_request'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'friend_accepted' or (
      recipient_role = 'creator' and event_type = 'friend_accepted'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle_mention' or (
      recipient_role = 'creator' and event_type = 'circle_mention'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'application_review' or (
      recipient_role = 'creator' and event_type = 'application_under_review'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'application_passed' or (
      recipient_role = 'creator' and event_type = 'application_passed'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (source_kind <> 'completion' or (
      campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
      and (
        (recipient_role = 'brand' and event_type = 'completion_submitted')
        or (recipient_role = 'creator' and event_type = 'completion_approved')
      )
    ))
    and (source_kind <> 'support' or (
      event_type = 'support_ticket_reply'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'application_withdrawal' or (
      recipient_role = 'brand' and event_type = 'application_withdrawn'
      and campaign_id is not null and deal_id is null
      and brand_workspace_id is not null
    ))
    and (event_type <> 'support_ticket_reply' or source_kind = 'support')
    and (event_type <> 'application_withdrawn'
      or source_kind = 'application_withdrawal')
    and (event_type <> 'application_passed'
      or source_kind = 'application_passed')
    and (event_type not in ('completion_submitted', 'completion_approved')
      or source_kind = 'completion')
    and (event_type <> 'friend_request' or source_kind = 'friend_request')
    and (event_type <> 'friend_accepted' or source_kind = 'friend_accepted')
    and (event_type <> 'circle_mention' or source_kind = 'circle_mention')
  );

create or replace function cosign_private.notification_category(
  p_event_type text, p_role text
)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_event_type in (
      'private_message', 'application_accepted', 'deliverable_submitted',
      'revision_requested', 'deliverable_approved', 'completion_submitted',
      'completion_approved'
    ) then 'deals'
    when p_event_type in (
      'campaign_announcement', 'campaign_room_message', 'new_application',
      'application_under_review', 'campaign_outreach_response',
      'application_withdrawn', 'application_passed'
    ) then 'campaigns'
    when p_event_type in (
      'creator_friend_message', 'circle_invite', 'friend_request',
      'friend_accepted', 'circle_mention'
    ) and p_role = 'creator' then 'community'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;
revoke all on function cosign_private.notification_category(text, text)
  from public, anon, authenticated;

create table cosign_private.creator_circle_message_mentions (
  message_id uuid not null references public.creator_circle_messages (id) on delete restrict,
  circle_id uuid not null references public.creator_circles (id) on delete restrict,
  channel_id uuid not null references public.creator_circle_channels (id) on delete restrict,
  recipient_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (message_id, recipient_user_id)
);
alter table cosign_private.creator_circle_message_mentions enable row level security;
revoke all on cosign_private.creator_circle_message_mentions
  from public, anon, authenticated;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_circle_mentions;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_circle_mentions(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_circle_mentions(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.creator_circle_message_mentions mention
        on mention.message_id = notification.source_message_id
        and mention.recipient_user_id = notification.recipient_user_id
      join public.creator_circle_messages message
        on message.id = mention.message_id
        and message.circle_id = mention.circle_id
        and message.channel_id = mention.channel_id
      join public.creator_circles circle on circle.id = message.circle_id
      join public.creator_circle_channels channel
        on channel.id = message.channel_id and channel.circle_id = message.circle_id
      join public.creator_circle_memberships membership
        on membership.circle_id = circle.id and membership.user_id = p_actor
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.event_type = 'circle_mention'
        and notification.source_kind = 'circle_mention'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and notification.target_path = '/app/creator/community?circle='
          || circle.id::text || '&channel=' || channel.id::text
          || '&message=' || message.id::text
        and membership.state = 'member'
        and circle.state = 'active'
        and channel.state = 'active'
        and message.sender_user_id <> p_actor
        and message.redacted_at is null
        and not exists (
          select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = p_actor and block.blocked_user_id = message.sender_user_id)
             or (block.blocked_user_id = p_actor and block.blocker_user_id = message.sender_user_id)
        )
        and exists (
          select 1 from public.creator_accounts account
          where account.user_id = p_actor
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

create or replace function cosign_private.queue_notification_email()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_category text := cosign_private.notification_category(new.event_type, new.recipient_role);
  v_email_enabled boolean := false;
  v_categories jsonb;
begin
  -- Community social notifications are in-app and optional push only.
  if new.event_type in ('friend_request', 'friend_accepted', 'circle_mention') then
    return new;
  end if;
  if v_category is null then
    return new;
  end if;
  select coalesce(preference.email_enabled, false), preference.category_preferences
    into v_email_enabled, v_categories
    from public.notification_preferences preference
    where preference.user_id = new.recipient_user_id
      and preference.role = new.recipient_role;
  if not found or not v_email_enabled
      or coalesce((v_categories ->> v_category)::boolean, false) is not true then
    return new;
  end if;

  insert into cosign_private.notification_delivery_outbox (
    notification_id, recipient_user_id, recipient_role, channel, category
  ) values (
    new.id, new.recipient_user_id, new.recipient_role, 'email', v_category
  ) on conflict (notification_id, channel) do nothing;
  update public.in_app_notifications notification
    set email_state = 'pending'
    where notification.id = new.id;
  return new;
end;
$$;
revoke all on function cosign_private.queue_notification_email()
  from public, anon, authenticated;

create function public.list_creator_circle_messages_around(
  p_circle_id uuid, p_channel_id uuid, p_message_id uuid
)
returns table (
  message_id uuid, profile_id uuid, handle text, display_name text, avatar_path text,
  body text, sent_at timestamptz, version integer, is_redacted boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_channel_id is null or p_message_id is null
      or not exists (
        select 1 from public.creator_circle_memberships membership
        where membership.circle_id = p_circle_id and membership.user_id = v_actor
          and membership.state = 'member'
      )
      or not exists (
        select 1 from public.creator_circle_channels channel
        join public.creator_circles circle on circle.id = channel.circle_id
        where channel.id = p_channel_id and channel.circle_id = p_circle_id
          and channel.state = 'active' and circle.state = 'active'
      ) then
    raise exception 'creator_circle_messages_unavailable' using errcode = '42501';
  end if;
  return query
    with target as (
      select message.sent_at, message.id
      from public.creator_circle_messages message
      join public.creator_circles circle on circle.id = message.circle_id
      join public.creator_circle_channels channel
        on channel.id = message.channel_id and channel.circle_id = message.circle_id
      where message.id = p_message_id
        and message.circle_id = p_circle_id
        and message.channel_id = p_channel_id
        and circle.state = 'active'
        and channel.state = 'active'
        and message.redacted_at is null
        and not exists (
          select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = v_actor and block.blocked_user_id = message.sender_user_id)
             or (block.blocked_user_id = v_actor and block.blocker_user_id = message.sender_user_id)
        )
    ), page as (
      select message.*
      from public.creator_circle_messages message
      cross join target
      where message.circle_id = p_circle_id
        and message.channel_id = p_channel_id
        and (message.sent_at, message.id) >= (target.sent_at, target.id)
        and not exists (
          select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = v_actor and block.blocked_user_id = message.sender_user_id)
             or (block.blocked_user_id = v_actor and block.blocker_user_id = message.sender_user_id)
        )
      order by message.sent_at asc, message.id asc
      limit 50
    )
    select page.id, profile.id, profile.handle, profile.display_name,
      profile.avatar_path,
      case when page.redacted_at is null then page.body else '[Message removed]' end,
      page.sent_at, page.version, page.redacted_at is not null
    from page
    join public.profiles profile on profile.owner_user_id = page.sender_user_id
      and profile.kind = 'creator'
    order by page.sent_at desc, page.id desc;
end;
$$;
revoke all on function public.list_creator_circle_messages_around(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.list_creator_circle_messages_around(uuid, uuid, uuid)
  to authenticated;

create function cosign_private.record_creator_circle_message_mentions()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_index integer;
  v_handle text;
  v_handle_match text[];
  v_target_user_id uuid;
begin
  if new.redacted_at is not null then return new; end if;
  for v_index in 1..pg_catalog.char_length(new.body) loop
    if pg_catalog.substr(new.body, v_index, 1) <> '@'
        or (v_index > 1 and pg_catalog.substr(new.body, v_index - 1, 1) ~ '[[:alnum:]_@]') then
      continue;
    end if;
    v_handle_match := pg_catalog.regexp_match(
      pg_catalog.substr(new.body, v_index + 1), '^([[:alnum:]_]{1,80})'
    );
    v_handle := v_handle_match[1];
    if v_handle is null or v_handle = '' then continue; end if;
    if pg_catalog.char_length(v_handle) = 80
        and pg_catalog.substr(new.body, v_index + 81, 1) ~ '[[:alnum:]_]' then
      continue;
    end if;

    select account.user_id into v_target_user_id
    from public.profiles profile
    join public.creator_accounts account on account.profile_id = profile.id
    join public.creator_circle_memberships membership
      on membership.circle_id = new.circle_id
      and membership.user_id = account.user_id
      and membership.state = 'member'
    join public.creator_circles circle on circle.id = membership.circle_id
    join public.creator_circle_channels channel
      on channel.id = new.channel_id and channel.circle_id = new.circle_id
    where profile.kind = 'creator'
      and profile.published_at is not null
      and pg_catalog.lower(profile.handle) = pg_catalog.lower(v_handle)
      and account.user_id <> new.sender_user_id
      and circle.state = 'active'
      and channel.state = 'active'
    limit 1;

    if v_target_user_id is null then continue; end if;
    insert into cosign_private.creator_circle_message_mentions (
      message_id, circle_id, channel_id, recipient_user_id
    ) values (new.id, new.circle_id, new.channel_id, v_target_user_id)
    on conflict (message_id, recipient_user_id) do nothing;

    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    ) values (
      v_target_user_id, 'creator', 'circle_mention', 'circle_mention',
      new.id, null, null, null,
      '/app/creator/community?circle=' || new.circle_id::text
        || '&channel=' || new.channel_id::text || '&message=' || new.id::text,
      new.sent_at
    ) on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
    v_target_user_id := null;
  end loop;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_circle_message_mentions()
  from public, anon, authenticated;
create trigger creator_circle_message_mention_notifications
  after insert on public.creator_circle_messages
  for each row execute function cosign_private.record_creator_circle_message_mentions();

commit;

-- Public Circle membership is request/approval based. Keep private Circles
-- invitation-only and enforce rank, blocking, membership, and capacity rules
-- at the database boundary.
-- Test: creator_circle_join_approval.sql.

alter table public.creator_circle_memberships
  drop constraint if exists creator_circle_memberships_state_check;
alter table public.creator_circle_memberships
  add constraint creator_circle_memberships_state_check
  check (state in ('invited', 'requested', 'member', 'left', 'removed', 'blocked'));

alter table cosign_private.creator_circle_command_receipts
  drop constraint if exists creator_circle_command_receipts_operation_check;
alter table cosign_private.creator_circle_command_receipts
  add constraint creator_circle_command_receipts_operation_check
  check (operation in (
    'create', 'join', 'respond_join_request', 'invite', 'respond_invite', 'leave',
    'transfer_owner', 'moderator', 'remove_member', 'close', 'create_channel',
    'archive_channel', 'send_message', 'redact_message', 'report'
  ));

alter table cosign_private.creator_circle_membership_events
  drop constraint if exists creator_circle_membership_events_action_check;
alter table cosign_private.creator_circle_membership_events
  add constraint creator_circle_membership_events_action_check
  check (action in (
    'created', 'join_requested', 'join_approved', 'join_declined', 'joined',
    'invited', 'accepted_invite', 'declined_invite', 'left', 'removed',
    'ownership_transferred', 'closed', 'channel_created', 'channel_archived',
    'message_redacted', 'reported', 'moderator_promoted', 'moderator_demoted'
  ));

-- Join-request and decision alerts are in-app only. These event types have no
-- email category and the delivery trigger below explicitly skips them.
alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'application_under_review',
    'completion_submitted', 'support_ticket_reply', 'application_withdrawn',
    'application_passed', 'completion_approved', 'friend_request',
    'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_approved', 'circle_join_declined'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_decision'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_role_deal;
alter table public.in_app_notifications
  add constraint in_app_notifications_role_deal check (
    (recipient_role <> 'creator' or deal_id is not null
      or source_kind in (
        'friend', 'circle', 'application_review', 'support', 'application_passed',
        'friend_request', 'friend_accepted', 'circle_mention',
        'circle_join_request', 'circle_join_decision'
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
    and (source_kind <> 'circle_join_request' or (
      recipient_role = 'creator' and event_type = 'circle_join_request'
      and campaign_id is null and deal_id is null and brand_workspace_id is null
    ))
    and (source_kind <> 'circle_join_decision' or (
      recipient_role = 'creator'
      and event_type in ('circle_join_approved', 'circle_join_declined')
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
    and (event_type <> 'application_withdrawn' or source_kind = 'application_withdrawal')
    and (event_type <> 'application_passed' or source_kind = 'application_passed')
    and (event_type not in ('completion_submitted', 'completion_approved')
      or source_kind = 'completion')
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_circle_join_requests;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_circle_join_requests(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_circle_join_requests(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.creator_circle_membership_events event
        on event.request_id = notification.source_message_id
      join public.creator_circles circle on circle.id = event.circle_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.recipient_role = 'creator'
        and notification.campaign_id is null
        and notification.deal_id is null
        and notification.brand_workspace_id is null
        and (
          (notification.event_type = 'circle_join_request'
            and notification.source_kind = 'circle_join_request'
            and notification.target_path = '/app/creator/community?circle=' || circle.id::text
            and event.action = 'join_requested'
            and event.target_user_id <> p_actor
            and circle.state = 'active' and circle.visibility = 'public'
            and exists (
              select 1 from public.creator_circle_memberships manager
              join public.creator_circle_memberships requested
                on requested.circle_id = manager.circle_id
              where manager.circle_id = circle.id and manager.user_id = p_actor
                and manager.state = 'member' and manager.role in ('owner', 'moderator')
                and requested.user_id = event.target_user_id and requested.state = 'requested'
            ))
          or (notification.event_type in ('circle_join_approved', 'circle_join_declined')
            and notification.source_kind = 'circle_join_decision'
            and event.target_user_id = p_actor
            and ((notification.event_type = 'circle_join_approved' and event.action = 'join_approved')
              or (notification.event_type = 'circle_join_declined' and event.action = 'join_declined'))
            and ((notification.event_type = 'circle_join_approved'
                and notification.target_path = '/app/creator/community?circle=' || circle.id::text)
              or (notification.event_type = 'circle_join_declined'
                and notification.target_path = '/app/creator/community'))
            and exists (select 1 from public.creator_accounts account
              where account.user_id = p_actor))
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
  if new.event_type in ('circle_join_request', 'circle_join_approved', 'circle_join_declined') then
    return new;
  end if;
  if new.event_type in ('friend_request', 'friend_accepted', 'circle_mention') then
    return new;
  end if;
  if v_category is null then return new; end if;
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

create function cosign_private.record_creator_circle_join_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_event_type text;
  v_source_kind text;
  v_target_path text;
begin
  if new.action = 'join_requested' then
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
    select manager.user_id, 'creator', 'circle_join_request', 'circle_join_request',
      new.request_id, null, null, null,
      '/app/creator/community?circle=' || circle.id::text, new.occurred_at
    from public.creator_circle_memberships manager
    join public.creator_circles circle on circle.id = manager.circle_id
    where manager.circle_id = new.circle_id and manager.state = 'member'
      and manager.role in ('owner', 'moderator') and manager.user_id <> new.target_user_id
      and circle.state = 'active' and circle.visibility = 'public'
    on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  elsif new.action in ('join_approved', 'join_declined') then
    v_event_type := case new.action
      when 'join_approved' then 'circle_join_approved'
      else 'circle_join_declined' end;
    v_source_kind := 'circle_join_decision';
    select case when new.action = 'join_declined'
      then '/app/creator/community'
      else '/app/creator/community?circle=' || circle.id::text end into v_target_path
      from public.creator_circles circle where circle.id = new.circle_id;
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    ) values (
      new.target_user_id, 'creator', v_event_type, v_source_kind,
      new.request_id, null, null, null, v_target_path, new.occurred_at
    ) on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_circle_join_notification()
  from public, anon, authenticated;
create trigger creator_circle_join_notification
  after insert on cosign_private.creator_circle_membership_events
  for each row execute function cosign_private.record_creator_circle_join_notification();

-- Keep the existing general creation gate, while reserving private Circles for
-- the two established top ranks. Rank checks use the live server ledger.
drop function public.get_my_creator_circle_access();
create function public.get_my_creator_circle_access()
returns table (
  milestones_completed integer,
  milestones_total integer,
  join_unlocked boolean,
  create_unlocked boolean,
  private_create_unlocked boolean,
  configuration_available boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_progress record;
begin
  perform cosign_private.require_complete_creator(v_actor);
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  milestones_completed := v_progress.milestones_completed;
  milestones_total := v_progress.milestones_total;
  configuration_available := milestones_total > 0;
  join_unlocked := milestones_total > 0
    and milestones_completed * 4 >= milestones_total;
  create_unlocked := milestones_total > 0
    and milestones_completed * 2 >= milestones_total;
  private_create_unlocked := create_unlocked and exists (
    select 1 from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.rank_key in ('featured', 'icon')
      and milestone.credits_required <= v_progress.credits_balance
  );
  return next;
end;
$$;
revoke all on function public.get_my_creator_circle_access() from public, anon, authenticated;
grant execute on function public.get_my_creator_circle_access() to authenticated;

create or replace function public.create_creator_circle(
  p_name text, p_focus text, p_other_focus text, p_purpose text,
  p_visibility text, p_invite_policy text, p_request_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
  v_circle uuid;
  v_top_rank boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_request_id is null or p_name is null or p_focus is null or p_purpose is null
      or p_visibility is null or p_visibility not in ('public', 'private')
      or p_invite_policy is null or p_invite_policy not in ('managers_only', 'members')
      or p_focus not in ('shop', 'ugc', 'meta', 'all', 'other')
      or p_name <> pg_catalog.btrim(p_name)
      or pg_catalog.char_length(p_name) not between 3 and 48
      or p_name ~ '[[:cntrl:]]'
      or p_purpose <> pg_catalog.btrim(p_purpose)
      or pg_catalog.char_length(p_purpose) not between 1 and 240
      or p_purpose ~ '[[:cntrl:]]'
      or (p_focus = 'other' and (p_other_focus is null
        or p_other_focus <> pg_catalog.btrim(p_other_focus)
        or pg_catalog.char_length(p_other_focus) not between 2 and 60
        or p_other_focus ~ '[[:cntrl:]]'))
      or (p_focus <> 'other' and p_other_focus is not null) then
    raise exception 'invalid_creator_circle' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'name', p_name, 'focus', p_focus, 'other_focus', p_other_focus,
    'purpose', p_purpose, 'visibility', p_visibility, 'invite_policy', p_invite_policy);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'create', v_payload);
  if v_prior is not null then return (v_prior ->> 'circle_id')::uuid; end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  if v_progress.milestones_total = 0 then
    raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
  end if;
  if v_progress.milestones_completed * 2 < v_progress.milestones_total then
    raise exception 'creator_circle_creation_locked' using errcode = '42501';
  end if;
  select exists (
    select 1 from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.rank_key in ('featured', 'icon')
      and milestone.credits_required <= v_progress.credits_balance
  ) into v_top_rank;
  if p_visibility = 'private' and not v_top_rank then
    raise exception 'creator_circle_private_creation_locked' using errcode = '42501';
  end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'create', 'day', 3);
  insert into public.creator_circles (
    owner_user_id, name, focus, other_focus, purpose, visibility, invite_policy
  ) values (v_actor, p_name, p_focus, p_other_focus, p_purpose, p_visibility, p_invite_policy)
  returning id into v_circle;
  insert into public.creator_circle_memberships (circle_id, user_id, role, state, joined_at)
    values (v_circle, v_actor, 'owner', 'member', now());
  insert into public.creator_circle_channels (circle_id, name, kind, created_by_user_id)
    values (v_circle, 'Main chat', 'main', v_actor),
      (v_circle, 'Announcements', 'announcements', v_actor);
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action, details
  ) values (v_circle, v_actor, v_actor, p_request_id, 'created',
    pg_catalog.jsonb_build_object('visibility', p_visibility, 'focus', p_focus));
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_created', 'creator_circle', v_circle, p_request_id,
    pg_catalog.jsonb_build_object('visibility', p_visibility, 'focus', p_focus));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'create', v_payload,
    pg_catalog.jsonb_build_object('circle_id', v_circle));
  return v_circle;
end;
$$;
revoke all on function public.create_creator_circle(text, text, text, text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.create_creator_circle(text, text, text, text, text, text, uuid)
  to authenticated;

comment on function public.create_creator_circle(text, text, text, text, text, text, uuid) is
  'Creates public Circles at the general rank gate; private invite-only Circles require Featured or Icon rank.';

create or replace function public.list_my_creator_circles(p_limit integer default 50)
returns table (
  circle_id uuid, name text, focus text, other_focus text, purpose text,
  visibility text, invite_policy text, member_count integer,
  my_state text, my_role text, can_join boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_progress record;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_creator_circle_page' using errcode = '22023';
  end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  return query
    select circle.id, circle.name, circle.focus, circle.other_focus,
      circle.purpose, circle.visibility, circle.invite_policy,
      (select count(*)::integer from public.creator_circle_memberships count_member
        where count_member.circle_id = circle.id and count_member.state = 'member'),
      case when membership.state in ('member', 'requested') then membership.state
        when membership.state = 'invited' and invitation.id is not null then membership.state
        else null end,
      case when membership.state = 'member' then membership.role else null end,
      circle.visibility = 'public'
        and v_progress.milestones_total > 0
        and v_progress.milestones_completed * 4 >= v_progress.milestones_total
        and (select count(*) from public.creator_circle_memberships available_member
          where available_member.circle_id = circle.id and available_member.state = 'member') < 500
        and not exists (select 1 from public.creator_circle_memberships other_member
          join public.creator_friend_blocks block
            on (block.blocker_user_id = v_actor and block.blocked_user_id = other_member.user_id)
            or (block.blocked_user_id = v_actor and block.blocker_user_id = other_member.user_id)
          where other_member.circle_id = circle.id and other_member.state = 'member')
        and (membership.state is null or membership.state = 'left')
    from public.creator_circles circle
    left join public.creator_circle_memberships membership
      on membership.circle_id = circle.id and membership.user_id = v_actor
    left join cosign_private.creator_circle_invitations invitation
      on invitation.circle_id = circle.id and invitation.invited_user_id = v_actor
        and invitation.status = 'pending'
        and not exists (select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = v_actor
              and block.blocked_user_id = invitation.invited_by_user_id)
             or (block.blocked_user_id = v_actor
              and block.blocker_user_id = invitation.invited_by_user_id))
    where circle.state = 'active'
      and (circle.visibility = 'public' or membership.state = 'member'
        or (membership.state = 'invited' and invitation.id is not null))
    order by circle.created_at desc, circle.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_creator_circles(integer) from public, anon, authenticated;
grant execute on function public.list_my_creator_circles(integer) to authenticated;

-- The general Circle directory is paged for fast entry. Search has its own
-- bounded RPC so a name match is not limited to the newest 100 Circles, and
-- private Circles can never leak through a search result.
create function public.search_creator_circles(p_query text, p_limit integer default 50)
returns table (
  circle_id uuid, name text, focus text, other_focus text, purpose text,
  visibility text, invite_policy text, member_count integer,
  my_state text, my_role text, can_join boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_progress record;
  v_query text := pg_catalog.btrim(coalesce(p_query, ''));
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_query is null or pg_catalog.char_length(v_query) not between 2 and 48
      or v_query ~ '[[:cntrl:]]'
      or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_creator_circle_search' using errcode = '22023';
  end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  return query
    select circle.id, circle.name, circle.focus, circle.other_focus,
      circle.purpose, circle.visibility, circle.invite_policy,
      (select count(*)::integer from public.creator_circle_memberships count_member
        where count_member.circle_id = circle.id and count_member.state = 'member'),
      case when membership.state in ('member', 'requested') then membership.state
        when membership.state = 'invited' and invitation.id is not null then membership.state
        else null end,
      case when membership.state = 'member' then membership.role else null end,
      v_progress.milestones_total > 0
        and v_progress.milestones_completed * 4 >= v_progress.milestones_total
        and (select count(*) from public.creator_circle_memberships available_member
          where available_member.circle_id = circle.id and available_member.state = 'member') < 500
        and not exists (select 1 from public.creator_circle_memberships other_member
          join public.creator_friend_blocks block
            on (block.blocker_user_id = v_actor and block.blocked_user_id = other_member.user_id)
            or (block.blocked_user_id = v_actor and block.blocker_user_id = other_member.user_id)
          where other_member.circle_id = circle.id and other_member.state = 'member')
        and (membership.state is null or membership.state = 'left')
    from public.creator_circles circle
    left join public.creator_circle_memberships membership
      on membership.circle_id = circle.id and membership.user_id = v_actor
    left join cosign_private.creator_circle_invitations invitation
      on invitation.circle_id = circle.id and invitation.invited_user_id = v_actor
        and invitation.status = 'pending'
        and not exists (select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = v_actor
              and block.blocked_user_id = invitation.invited_by_user_id)
             or (block.blocked_user_id = v_actor
              and block.blocker_user_id = invitation.invited_by_user_id))
    where circle.state = 'active' and circle.visibility = 'public'
      and pg_catalog.strpos(pg_catalog.lower(circle.name), pg_catalog.lower(v_query)) > 0
    order by circle.created_at desc, circle.id desc
    limit p_limit;
end;
$$;
revoke all on function public.search_creator_circles(text, integer)
  from public, anon, authenticated;
grant execute on function public.search_creator_circles(text, integer)
  to authenticated;
comment on function public.search_creator_circles(text, integer) is
  'Searches public Circles by name only. Private Circles are never returned.';

create or replace function public.join_creator_circle(p_circle_id uuid, p_request_id uuid)
returns table (circle_id uuid, membership_state text, membership_version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_join' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'join', v_payload);
  if v_prior is not null then
    circle_id := (v_prior ->> 'circle_id')::uuid;
    membership_state := v_prior ->> 'state';
    membership_version := (v_prior ->> 'version')::integer;
    return next; return;
  end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' or v_circle.visibility <> 'public' then
    raise exception 'creator_circle_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor for update;
  if v_membership.state in ('member', 'requested') then
    circle_id := p_circle_id;
    membership_state := v_membership.state;
    membership_version := v_membership.version;
    perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'join', v_payload,
      pg_catalog.jsonb_build_object('circle_id', circle_id, 'state', membership_state,
        'version', membership_version));
    return next; return;
  end if;
  if v_membership.state in ('invited', 'removed', 'blocked') then
    raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
  end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  if v_progress.milestones_total = 0 then
    raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
  end if;
  if v_progress.milestones_completed * 4 < v_progress.milestones_total then
    raise exception 'creator_circle_join_locked' using errcode = '42501';
  end if;
  if (select count(*) from public.creator_circle_memberships membership
      where membership.circle_id = p_circle_id and membership.state = 'member') >= 500 then
    raise exception 'creator_circle_full' using errcode = '54000';
  end if;
  if exists (
    select 1 from public.creator_circle_memberships member
    join public.creator_friend_blocks block
      on (block.blocker_user_id = v_actor and block.blocked_user_id = member.user_id)
      or (block.blocked_user_id = v_actor and block.blocker_user_id = member.user_id)
    where member.circle_id = p_circle_id and member.state = 'member'
  ) then
    raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
  end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'join', 'day', 10);
  insert into public.creator_circle_memberships as current_membership
    (circle_id, user_id, role, state, version, joined_at)
    values (p_circle_id, v_actor, 'member', 'requested', 1, null)
  on conflict on constraint creator_circle_memberships_pkey do update set
    role = 'member', state = 'requested',
    version = current_membership.version + 1, joined_at = null;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_actor, p_request_id, 'join_requested');
  circle_id := p_circle_id; membership_state := v_membership.state;
  membership_version := v_membership.version;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'join', v_payload,
    pg_catalog.jsonb_build_object('circle_id', circle_id, 'state', membership_state,
      'version', membership_version));
  return next;
end;
$$;
revoke all on function public.join_creator_circle(uuid, uuid) from public, anon, authenticated;
grant execute on function public.join_creator_circle(uuid, uuid) to authenticated;

create function public.list_creator_circle_join_requests(
  p_circle_id uuid, p_limit integer default 50
)
returns table (
  profile_id uuid, handle text, display_name text, avatar_path text,
  rank_name text, mutual_friend_count integer, requested_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_creator_circle_page' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.creator_circles circle
    join public.creator_circle_memberships manager
      on manager.circle_id = circle.id and manager.user_id = v_actor
        and manager.state = 'member' and manager.role in ('owner', 'moderator')
    where circle.id = p_circle_id and circle.state = 'active'
      and circle.visibility = 'public'
  ) then
    raise exception 'creator_circle_join_requests_unavailable' using errcode = '42501';
  end if;
  return query
    select profile.id, profile.handle, profile.display_name, profile.avatar_path,
      coalesce(rank.display_name, 'Starter'),
      (select count(*)::integer from (
        (select case when connection.user_low_id = v_actor
            then connection.user_high_id else connection.user_low_id end as friend_id
          from public.creator_friend_connections connection
          where connection.state = 'accepted'
            and v_actor in (connection.user_low_id, connection.user_high_id))
        intersect
        (select case when connection.user_low_id = membership.user_id
            then connection.user_high_id else connection.user_low_id end as friend_id
          from public.creator_friend_connections connection
          where connection.state = 'accepted'
            and membership.user_id in (connection.user_low_id, connection.user_high_id))
      ) mutual
      where not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = mutual.friend_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = mutual.friend_id))
        and not exists (select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = membership.user_id and block.blocked_user_id = mutual.friend_id)
             or (block.blocked_user_id = membership.user_id and block.blocker_user_id = mutual.friend_id))),
      membership.updated_at
    from public.creator_circle_memberships membership
    join public.profiles profile on profile.owner_user_id = membership.user_id
      and profile.kind = 'creator'
    join public.creator_accounts account on account.user_id = membership.user_id
      and account.profile_id = profile.id and account.onboarding_state = 'complete'
    left join lateral (
      select milestone.display_name
      from cosign_private.creator_rank_milestones milestone
      cross join lateral cosign_private.creator_circle_progress(membership.user_id) progress
      where milestone.active and milestone.credits_required <= progress.credits_balance
      order by milestone.credits_required desc, milestone.sort_order desc
      limit 1
    ) rank on true
    where membership.circle_id = p_circle_id and membership.state = 'requested'
      and not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = membership.user_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = membership.user_id))
    order by membership.updated_at, membership.user_id
    limit p_limit;
end;
$$;
revoke all on function public.list_creator_circle_join_requests(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_creator_circle_join_requests(uuid, integer)
  to authenticated;

create function public.respond_to_creator_circle_join_request(
  p_circle_id uuid, p_profile_id uuid, p_action text, p_request_id uuid
)
returns table (
  circle_id uuid, profile_id uuid, membership_state text, membership_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_target uuid;
  v_membership public.creator_circle_memberships%rowtype;
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
  v_event text;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_profile_id is null or p_request_id is null
      or p_action is null or p_action not in ('approve', 'decline') then
    raise exception 'invalid_creator_circle_join_response' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'circle_id', p_circle_id, 'profile_id', p_profile_id, 'action', p_action);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'respond_join_request', v_payload);
  if v_prior is not null then
    circle_id := (v_prior ->> 'circle_id')::uuid;
    profile_id := (v_prior ->> 'profile_id')::uuid;
    membership_state := v_prior ->> 'state';
    membership_version := (v_prior ->> 'version')::integer;
    return next; return;
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    join public.creator_accounts account on account.profile_id = profile.id
      and account.onboarding_state = 'complete'
    where profile.id = p_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_join_request_unavailable' using errcode = '42501';
  end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' or v_circle.visibility <> 'public'
      or not exists (select 1 from public.creator_circle_memberships manager
        where manager.circle_id = p_circle_id and manager.user_id = v_actor
          and manager.state = 'member' and manager.role in ('owner', 'moderator')) then
    raise exception 'creator_circle_join_request_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_target
    for update;
  if not found or v_membership.state <> 'requested' then
    raise exception 'creator_circle_join_request_unavailable' using errcode = '42501';
  end if;
  if p_action = 'approve' then
    select * into v_progress from cosign_private.creator_circle_progress(v_target);
    if v_progress.milestones_total = 0 then
      raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
    end if;
    if v_progress.milestones_completed * 4 < v_progress.milestones_total then
      raise exception 'creator_circle_join_locked' using errcode = '42501';
    end if;
    if (select count(*) from public.creator_circle_memberships member
        where member.circle_id = p_circle_id and member.state = 'member') >= 500 then
      raise exception 'creator_circle_full' using errcode = '54000';
    end if;
    if exists (
      select 1 from public.creator_circle_memberships member
      join public.creator_friend_blocks block
        on (block.blocker_user_id = v_target and block.blocked_user_id = member.user_id)
        or (block.blocked_user_id = v_target and block.blocker_user_id = member.user_id)
      where member.circle_id = p_circle_id and member.state = 'member'
    ) then
      raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
    end if;
    update public.creator_circle_memberships membership set
      state = 'member', role = 'member', version = membership.version + 1, joined_at = now()
      where membership.circle_id = p_circle_id and membership.user_id = v_target
      returning * into v_membership;
    v_event := 'join_approved';
  else
    update public.creator_circle_memberships membership set
      state = 'left', role = 'member', version = membership.version + 1, joined_at = null
      where membership.circle_id = p_circle_id and membership.user_id = v_target
      returning * into v_membership;
    v_event := 'join_declined';
  end if;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_target, p_request_id, v_event);
  circle_id := p_circle_id;
  profile_id := p_profile_id;
  membership_state := v_membership.state;
  membership_version := v_membership.version;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id,
    'respond_join_request', v_payload,
    pg_catalog.jsonb_build_object('circle_id', circle_id, 'profile_id', profile_id,
      'state', membership_state, 'version', membership_version));
  return next;
end;
$$;
revoke all on function public.respond_to_creator_circle_join_request(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.respond_to_creator_circle_join_request(uuid, uuid, text, uuid)
  to authenticated;

comment on function public.join_creator_circle(uuid, uuid) is
  'Creates a rank-eligible public Circle membership request; it does not grant access until an owner or moderator approves it.';
comment on function public.respond_to_creator_circle_join_request(uuid, uuid, text, uuid) is
  'Owner/moderator decision on a rank-eligible public Circle request with server-side block and capacity rechecks.';

-- Notification deep links open the exact authorized resource, even when the
-- mentioned message or applicant is older than the first page.
begin;

-- The invite-policy migration carried forward the old membership event list.
-- Preserve the join lifecycle alongside the newer policy audit event.
alter table cosign_private.creator_circle_membership_events
  drop constraint creator_circle_membership_events_action_check,
  add constraint creator_circle_membership_events_action_check check (action in (
    'created', 'join_requested', 'join_approved', 'join_declined', 'joined',
    'invited', 'accepted_invite', 'declined_invite', 'left', 'removed',
    'ownership_transferred', 'closed', 'channel_created', 'channel_archived',
    'message_redacted', 'reported', 'moderator_promoted', 'moderator_demoted',
    'invite_policy_updated'
  ));

-- Scope post and Brand dispute notices before the historical membership-only
-- branches can authorize them. Feed, count, mark-read and deep links use this
-- same guard after a reviewer loses campaign permission.
alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_web_destinations;
revoke all on function cosign_private.can_read_in_app_notification_pre_web_destinations(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(p_notification_id uuid, p_actor uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select cosign_private.can_read_in_app_notification_pre_web_destinations(notice.id, p_actor)
      and (
        not (notice.event_type = 'campaign_post_linked'
          or (notice.recipient_role = 'brand' and notice.source_kind = 'dispute'))
        or exists (
          select 1 from public.deals deal
          where deal.id = notice.deal_id and deal.campaign_id = notice.campaign_id
            and deal.brand_workspace_id = notice.brand_workspace_id
            and notice.recipient_role = 'brand'
            and notice.target_path = '/brand/inbox/' || deal.id::text
              || '?workspace=' || deal.brand_workspace_id::text
            and cosign_private.brand_workspace_member_has_permission(
              deal.brand_workspace_id, p_actor, 'approve_deliverables', deal.campaign_id
            )
        )
      )
    from public.in_app_notifications notice
    where notice.id = p_notification_id and notice.recipient_user_id = p_actor
  ), false)
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

-- Creator signup accepts hyphenated handles. Match the entire name so this
-- alert targets its actual account instead of silently stopping at a hyphen.
create or replace function cosign_private.record_creator_circle_message_mentions()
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
      pg_catalog.substr(new.body, v_index + 1), '^([[:alnum:]_-]{1,80})'
    );
    v_handle := v_handle_match[1];
    if v_handle is null or v_handle = '' then continue; end if;
    if pg_catalog.char_length(v_handle) = 80
        and pg_catalog.substr(new.body, v_index + 81, 1) ~ '[[:alnum:]_-]' then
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

create function public.get_my_creator_circle_mention(
  p_notification_id uuid, p_circle_id uuid, p_channel_id uuid, p_message_id uuid
)
returns table (message_id uuid, display_name text, body text, sent_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select message.id, profile.display_name, message.body, message.sent_at
  from public.in_app_notifications notice
  join public.creator_circle_messages message on message.id = notice.source_message_id
  join public.profiles profile on profile.owner_user_id = message.sender_user_id and profile.kind = 'creator'
  where notice.id = p_notification_id and notice.event_type = 'circle_mention'
    and notice.recipient_user_id = auth.uid() and notice.recipient_role = 'creator'
    and message.circle_id = p_circle_id and message.channel_id = p_channel_id and message.id = p_message_id
    and message.redacted_at is null
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
$$;
revoke all on function public.get_my_creator_circle_mention(uuid, uuid, uuid, uuid) from public, anon;
grant execute on function public.get_my_creator_circle_mention(uuid, uuid, uuid, uuid) to authenticated;

create function public.get_my_creator_circle_join_request_notice(p_notification_id uuid, p_circle_id uuid)
returns table (profile_id uuid, display_name text, handle text, membership_version integer)
language sql stable security definer set search_path = ''
as $$
  select profile.id, profile.display_name, profile.handle, applicant.version
  from public.in_app_notifications notice
  join cosign_private.creator_circle_membership_events request
    on request.request_id = notice.source_message_id and request.action = 'join_requested'
  join public.creator_circle_memberships applicant
    on applicant.circle_id = request.circle_id and applicant.user_id = request.target_user_id
  join public.profiles profile on profile.owner_user_id = applicant.user_id and profile.kind = 'creator'
  join public.creator_accounts account
    on account.user_id = applicant.user_id and account.profile_id = profile.id and account.onboarding_state = 'complete'
  where notice.id = p_notification_id and notice.event_type = 'circle_join_request'
    and notice.recipient_user_id = auth.uid() and notice.recipient_role = 'creator'
    and request.circle_id = p_circle_id and applicant.state = 'requested'
    and notice.target_path = '/app/creator/community?circle=' || request.circle_id::text
    and notice.created_at = request.occurred_at
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
    and not exists (
      select 1 from cosign_private.creator_circle_membership_events newer
      where newer.circle_id = request.circle_id and newer.target_user_id = request.target_user_id
        and newer.action = 'join_requested' and newer.event_id > request.event_id
    )
    and not exists (
      select 1 from public.creator_friend_blocks block
      where (block.blocker_user_id = auth.uid() and block.blocked_user_id = applicant.user_id)
         or (block.blocker_user_id = applicant.user_id and block.blocked_user_id = auth.uid())
    )
$$;
revoke all on function public.get_my_creator_circle_join_request_notice(uuid, uuid) from public, anon;
grant execute on function public.get_my_creator_circle_join_request_notice(uuid, uuid) to authenticated;

create function public.respond_to_creator_circle_join_request_version(
  p_circle_id uuid, p_profile_id uuid, p_expected_version integer, p_action text, p_request_id uuid
)
returns table (circle_id uuid, profile_id uuid, membership_state text, membership_version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_expected_version is null or p_expected_version < 1 or p_request_id is null
      or p_circle_id is null or p_profile_id is null
      or p_action is null or p_action not in ('approve', 'decline') then
    raise exception 'invalid_creator_circle_join_response' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  perform 1 from public.creator_circles circle
  join public.creator_circle_memberships manager on manager.circle_id = circle.id
  where circle.id = p_circle_id and circle.state = 'active' and circle.visibility = 'public'
    and manager.user_id = v_actor and manager.state = 'member' and manager.role in ('owner', 'moderator')
  for update of circle;
  if not found then
    raise exception 'creator_circle_join_request_unavailable' using errcode = '42501';
  end if;
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'respond_join_request',
    pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'profile_id', p_profile_id, 'action', p_action));
  if v_prior is null then
    perform 1 from public.creator_circle_memberships applicant
    join public.profiles profile on profile.owner_user_id = applicant.user_id and profile.kind = 'creator'
    where applicant.circle_id = p_circle_id and profile.id = p_profile_id
      and applicant.state = 'requested' and applicant.version = p_expected_version
    for update of applicant;
    if not found then
      raise exception 'creator_circle_join_request_changed' using errcode = '40001';
    end if;
  end if;
  return query select * from public.respond_to_creator_circle_join_request(
    p_circle_id, p_profile_id, p_action, p_request_id);
end;
$$;
revoke all on function public.respond_to_creator_circle_join_request_version(uuid, uuid, integer, text, uuid) from public, anon;
grant execute on function public.respond_to_creator_circle_join_request_version(uuid, uuid, integer, text, uuid) to authenticated;

create function public.get_my_creator_wallet_notice_record(p_notification_id uuid)
returns table (event_type text, currency_code text, amount_minor bigint,
  occurred_at timestamptz, payout_state text, deal_id uuid)
language sql stable security definer set search_path = ''
as $$
  select notice.event_type, ledger.currency_code, ledger.amount_minor,
    notice.created_at, null::text, ledger.deal_id
  from public.in_app_notifications notice
  join cosign_private.creator_wallet_ledger_entries ledger on ledger.id = notice.source_message_id
  where notice.id = p_notification_id and notice.event_type = 'payment_available'
    and notice.recipient_user_id = auth.uid() and ledger.owner_user_id = auth.uid()
    and notice.recipient_role = 'creator'
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
  union all
  select notice.event_type, withdrawal.currency_code, withdrawal.payout_amount_minor,
    notice.created_at, withdrawal.payout_state, null::uuid
  from public.in_app_notifications notice
  join cosign_private.creator_wallet_withdrawal_requests withdrawal
    on withdrawal.withdrawal_id = notice.source_message_id
  where notice.id = p_notification_id and notice.event_type in ('creator_payout_paid', 'creator_payout_failed')
    and notice.recipient_user_id = auth.uid() and withdrawal.owner_user_id = auth.uid()
    and notice.recipient_role = 'creator'
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
$$;
revoke all on function public.get_my_creator_wallet_notice_record(uuid) from public, anon;
grant execute on function public.get_my_creator_wallet_notice_record(uuid) to authenticated;

create function public.get_my_brand_campaign_post_notice_target(p_notification_id uuid, p_deal_id uuid)
returns table (platform text, provider_content_id text)
language sql stable security definer set search_path = ''
as $$
  select source.platform, source.content_id
  from public.in_app_notifications notice
  join lateral (
    select 'tiktok'::text as platform, request.provider_content_id as content_id
    from cosign_private.creator_campaign_post_link_requests request
    where request.request_id = notice.source_message_id and request.deal_id = notice.deal_id
    union all
    select 'instagram', request.provider_content_id
    from cosign_private.creator_instagram_campaign_post_link_requests request
    where request.request_id = notice.source_message_id and request.deal_id = notice.deal_id
    union all
    select 'youtube', request.video_id
    from cosign_private.creator_youtube_campaign_post_link_requests request
    where request.request_id = notice.source_message_id and request.deal_id = notice.deal_id
  ) source on true
  where notice.id = p_notification_id and notice.deal_id = p_deal_id
    and notice.recipient_user_id = auth.uid() and notice.recipient_role = 'brand'
    and notice.event_type = 'campaign_post_linked' and notice.source_kind = 'campaign_post_link'
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
$$;
revoke all on function public.get_my_brand_campaign_post_notice_target(uuid, uuid) from public, anon;
grant execute on function public.get_my_brand_campaign_post_notice_target(uuid, uuid) to authenticated;

create function public.get_my_creator_friend_notice_connection(p_event_id uuid, p_connection_id uuid)
returns table (
  connection_id uuid, state text, direction text, version integer,
  profile_id uuid, handle text, display_name text, avatar_path text, updated_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select connection.id, connection.state,
    case when connection.state = 'accepted' then 'friends' else 'incoming' end,
    connection.version, profile.id, profile.handle, profile.display_name, profile.avatar_path, connection.updated_at
  from public.in_app_notifications notice
  join cosign_private.creator_friend_action_requests action
    on action.request_id = notice.source_message_id and action.target_user_id = auth.uid()
  join public.creator_friend_connections connection on connection.id = action.connection_id
  join public.profiles profile on profile.owner_user_id = action.actor_user_id and profile.kind = 'creator'
  where notice.source_message_id = p_event_id and connection.id = p_connection_id
    and notice.recipient_role = 'creator' and notice.recipient_user_id = auth.uid()
    and ((notice.event_type = 'friend_request' and connection.state = 'pending'
          and connection.requested_by_user_id = action.actor_user_id)
       or (notice.event_type = 'friend_accepted' and connection.state = 'accepted'))
    and connection.version = action.result_version
    and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
    and not exists (select 1 from public.creator_friend_blocks block
      where (block.blocker_user_id = auth.uid() and block.blocked_user_id = action.actor_user_id)
        or (block.blocker_user_id = action.actor_user_id and block.blocked_user_id = auth.uid()))
$$;
revoke all on function public.get_my_creator_friend_notice_connection(uuid, uuid) from public, anon;
grant execute on function public.get_my_creator_friend_notice_connection(uuid, uuid) to authenticated;

commit;

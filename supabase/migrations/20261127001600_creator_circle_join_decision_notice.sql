begin;

create index creator_circle_join_decision_notice_lookup_idx
  on cosign_private.creator_circle_membership_events (request_id, target_user_id, occurred_at)
  where action in ('join_approved', 'join_declined');

create function public.get_my_creator_circle_join_decision_notice(p_notification_id uuid)
returns table (
  notification_id uuid,
  circle_id uuid,
  decision text,
  decided_at timestamptz,
  circle_name text,
  can_open_circle boolean
)
language sql stable security definer set search_path = ''
as $$
  with matching_decisions as (
    select notice.id as notification_id, notice.recipient_user_id,
      decision_event.circle_id, decision_event.occurred_at,
      case decision_event.action
        when 'join_approved' then 'approved'
        when 'join_declined' then 'declined'
      end as decision,
      count(*) over () as match_count
    from public.in_app_notifications notice
    join cosign_private.creator_circle_membership_events decision_event
      on decision_event.request_id = notice.source_message_id
      and decision_event.target_user_id = notice.recipient_user_id
      and decision_event.occurred_at = notice.created_at
      and decision_event.action in ('join_approved', 'join_declined')
    where notice.id = p_notification_id
      and notice.recipient_user_id = auth.uid()
      and notice.recipient_role = 'creator'
      and notice.source_kind = 'circle_join_decision'
      and notice.campaign_id is null and notice.deal_id is null and notice.brand_workspace_id is null
      and (
        (notice.event_type = 'circle_join_approved' and decision_event.action = 'join_approved'
          and notice.target_path = '/app/creator/community?circle=' || decision_event.circle_id::text)
        or (notice.event_type = 'circle_join_declined' and decision_event.action = 'join_declined'
          and notice.target_path = '/app/creator/community')
      )
      and cosign_private.can_read_in_app_notification(notice.id, auth.uid())
  ), scoped_decisions as (
    select historical.notification_id, historical.circle_id, historical.decision, historical.occurred_at,
      circle.name, room_access.can_open,
      room_access.can_open
        or (creator.user_id is not null and circle.visibility = 'public' and circle.state = 'active')
        as can_identify_circle
    from matching_decisions historical
    join public.creator_circles circle on circle.id = historical.circle_id
    left join public.creator_accounts creator
      on creator.user_id = historical.recipient_user_id and creator.onboarding_state = 'complete'
    left join public.creator_circle_memberships membership
      on membership.circle_id = circle.id and membership.user_id = creator.user_id
      and membership.state = 'member'
    cross join lateral (
      -- Same access conditions as get_creator_circle_room, which also reads closed rooms.
      select membership.user_id is not null and exists (
        select 1 from public.profiles owner_profile
        where owner_profile.owner_user_id = circle.owner_user_id and owner_profile.kind = 'creator'
      ) as can_open
    ) room_access
    -- A legacy decline path has no Circle ID. Never guess between events with identical notice keys.
    where historical.match_count = 1
  )
  select historical.notification_id,
    case when historical.can_identify_circle then historical.circle_id end,
    historical.decision, historical.occurred_at,
    case when historical.can_identify_circle then historical.name end,
    historical.can_open
  from scoped_decisions historical;
$$;

revoke all on function public.get_my_creator_circle_join_decision_notice(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_circle_join_decision_notice(uuid) to authenticated;

commit;

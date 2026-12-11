-- Attribute opt-in Creator workspace visits to their actual destination while
-- retaining bounded, identifier-free route categories.
alter table public.product_analytics_events
  drop constraint product_analytics_events_route_key_check;
alter table public.product_analytics_events
  add constraint product_analytics_events_route_key_check check (route_key in (
    'creator_desk', 'creator_board', 'creator_campaign_detail', 'creator_deals',
    'creator_deal_detail', 'creator_deal_messages', 'creator_campaign_room',
    'creator_community', 'creator_friend_profile', 'creator_friend_shared_analytics',
    'creator_friend_messages', 'creator_notifications', 'creator_office',
    'creator_daily_featured', 'creator_public_profile', 'creator_referrals',
    'creator_calendar', 'creator_wallet', 'creator_performance', 'creator_rank_path',
    'creator_quests', 'creator_usage_analytics', 'creator_profile_settings',
    'creator_social_accounts', 'creator_training',
    'brand_desk', 'brand_campaigns', 'brand_campaign_editor', 'brand_applicants',
    'brand_creators', 'brand_inbox', 'brand_deal_messages', 'brand_campaign_room',
    'brand_contracts', 'brand_billing', 'brand_profile_settings', 'brand_referrals',
    'brand_public_profile', 'brand_notifications'
  ));

create or replace function public.record_my_product_analytics_event(
  p_event_id uuid,
  p_session_id uuid,
  p_role text,
  p_event_name text,
  p_route_key text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz := now();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_event_id is null or p_session_id is null
      or p_role is null or p_role not in ('creator', 'brand')
      or p_event_name is null or p_route_key is null
      or p_event_name not in (
        'workspace_page_viewed', 'campaign_application_submitted',
        'campaign_application_accepted', 'campaign_published',
        'brand_outreach_sent', 'deal_message_sent', 'campaign_room_message_sent',
        'creator_circle_message_sent', 'deliverable_submitted', 'deliverable_approved',
        'deliverable_revision_requested', 'notification_opened', 'profile_saved'
      )
      or p_route_key not in (
        'creator_desk', 'creator_board', 'creator_campaign_detail', 'creator_deals',
        'creator_deal_detail', 'creator_deal_messages', 'creator_campaign_room',
        'creator_community', 'creator_friend_profile', 'creator_friend_shared_analytics',
        'creator_friend_messages', 'creator_notifications', 'creator_office',
        'creator_daily_featured', 'creator_public_profile', 'creator_referrals',
        'creator_calendar', 'creator_wallet', 'creator_performance', 'creator_rank_path',
        'creator_quests', 'creator_usage_analytics', 'creator_profile_settings',
        'creator_social_accounts', 'creator_training',
        'brand_desk', 'brand_campaigns', 'brand_campaign_editor', 'brand_applicants',
        'brand_creators', 'brand_inbox', 'brand_deal_messages', 'brand_campaign_room',
        'brand_contracts', 'brand_billing', 'brand_profile_settings', 'brand_referrals',
        'brand_public_profile', 'brand_notifications'
      )
      or (p_role = 'creator' and left(p_route_key, 8) <> 'creator_')
      or (p_role = 'brand' and left(p_route_key, 6) <> 'brand_')
      or (p_event_name = 'campaign_application_accepted'
        and (p_role <> 'brand' or p_route_key <> 'brand_applicants'))
      or (p_event_name in ('deliverable_approved', 'deliverable_revision_requested')
        and (p_role <> 'brand' or p_route_key <> 'brand_deal_messages'))
      or (p_event_name = 'campaign_room_message_sent'
        and p_route_key not in ('creator_campaign_room', 'brand_campaign_room')) then
    raise exception 'invalid_product_analytics_event' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':product-analytics-preference', 0)
  );
  if p_role = 'creator' and not exists (
      select 1 from public.creator_accounts account where account.user_id = v_actor
  ) then
    raise exception 'product_analytics_unavailable' using errcode = '42501';
  end if;
  if p_role = 'brand' and not exists (
      select 1 from public.brand_memberships membership
      where membership.user_id = v_actor and membership.revoked_at is null
  ) then
    raise exception 'product_analytics_unavailable' using errcode = '42501';
  end if;
  if not exists (
      select 1 from public.product_analytics_preferences preference
      where preference.user_id = v_actor and preference.enabled
  ) then
    return false;
  end if;
  if (select count(*) from public.product_analytics_events event
      where event.actor_user_id = v_actor and event.session_id = p_session_id
        and event.recorded_at > v_now - interval '1 minute') >= 120 then
    raise exception 'product_analytics_rate_limited' using errcode = '54000';
  end if;
  delete from public.product_analytics_events event
    where event.recorded_at < v_now - interval '30 days';
  insert into public.product_analytics_events (
    actor_user_id, event_id, session_id, role, event_name, route_key, recorded_at
  ) values (v_actor, p_event_id, p_session_id, p_role, p_event_name, p_route_key, v_now)
  on conflict (actor_user_id, event_id) do nothing;
  if not found then return false; end if;
  return true;
end;
$$;
revoke all on function public.record_my_product_analytics_event(uuid, uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.record_my_product_analytics_event(uuid, uuid, text, text, text)
  to authenticated;

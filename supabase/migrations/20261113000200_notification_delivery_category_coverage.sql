-- Keep push and optional email eligibility separate. In-app-only events stay
-- unmapped; shared category preferences do not authorize a channel that the
-- event matrix does not allow. Consent/preferences, provider setup, workers,
-- and release gates still apply.

begin;

create or replace function cosign_private.notification_category(
  p_event_type text,
  p_role text
)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_event_type = 'private_message'
      and p_role in ('creator', 'brand') then 'deals'
    when p_event_type = 'application_accepted'
      and p_role = 'creator' then 'deals'
    when p_event_type in ('completion_submitted', 'deliverable_submitted')
      and p_role = 'brand' then 'deals'
    when p_event_type in (
      'completion_approved', 'deliverable_approved', 'revision_requested',
      'contract_for_review'
    ) and p_role = 'creator' then 'deals'
    when p_event_type = 'campaign_announcement'
      and p_role = 'creator' then 'campaigns'
    when p_event_type = 'campaign_room_message'
      and p_role in ('creator', 'brand') then 'campaigns'
    when p_event_type in ('application_under_review', 'application_passed')
      and p_role = 'creator' then 'campaigns'
    when p_event_type = 'new_application'
      and p_role = 'brand' then 'campaigns'
    when p_event_type = 'campaign_outreach_response'
      and p_role = 'brand' then 'campaigns'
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

create or replace function cosign_private.notification_email_category(
  p_event_type text,
  p_role text
)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when p_event_type = 'private_message'
      and p_role in ('creator', 'brand') then 'deals'
    when p_event_type in ('application_accepted', 'contract_for_review', 'revision_requested')
      and p_role = 'creator' then 'deals'
    when p_event_type in ('completion_submitted', 'deliverable_submitted')
      and p_role = 'brand' then 'deals'
    when p_event_type = 'new_application' and p_role = 'brand' then 'campaigns'
    when p_event_type = 'support_ticket_reply'
      and p_role in ('creator', 'brand') then 'support'
    else null
  end
$$;

revoke all on function cosign_private.notification_email_category(text, text)
  from public, anon, authenticated;

create or replace function cosign_private.queue_notification_email()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_category text := cosign_private.notification_email_category(
    new.event_type, new.recipient_role
  );
  v_email_enabled boolean := false;
  v_categories jsonb;
begin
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

comment on function cosign_private.notification_category(text, text) is
  'Maps role-correct event types to push preference categories only when the generic APNs payload supports that event. Explicitly in-app-only notices remain unmapped. Push consent, per-role preferences, APNs setup, worker flags, and release gates still control delivery.';

comment on function cosign_private.notification_email_category(text, text) is
  'Maps only events with documented optional email delivery to email preference categories. Push-only and in-app-only notices cannot enter the email outbox. Consent, per-role preferences, sender setup, worker flags, and release gates still control delivery.';

commit;

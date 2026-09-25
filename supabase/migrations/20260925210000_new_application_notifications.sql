-- Fan out each submitted application to current active Brand members' in-app
-- feeds. The existing outbox remains pending for future push/email delivery.
-- Backfill: prior submission intents for members active at migration time.
-- RLS: recipient and current workspace membership are checked by the feed RPC.
-- Repair: forward migration preserving each recipient's read state.
-- Test: new_application_notifications.sql.

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement',
    'campaign_room_message', 'application_accepted', 'new_application'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in ('private', 'room', 'accept', 'application'));

-- source_message_id is the existing feed's opaque source UUID. For this event
-- it is the application UUID; no pitch or account evidence is copied.
create function cosign_private.record_new_application_in_app_notifications(
  p_application_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_row record;
begin
  select application.id as application_id, application.campaign_id,
    application.creator_user_id, intent.brand_workspace_id,
    intent.created_at
    into v_row
    from cosign_private.application_notification_outbox intent
    join public.campaign_applications application
      on application.id = intent.application_id
    join public.campaigns campaign
      on campaign.id = application.campaign_id
      and campaign.brand_workspace_id = intent.brand_workspace_id
    where intent.application_id = p_application_id;
  if not found then return; end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
    select membership.user_id, 'brand', 'new_application', 'application',
      v_row.application_id, v_row.campaign_id, null,
      v_row.brand_workspace_id,
      '/brand/campaigns/' || v_row.campaign_id::text
        || '/applicants/' || v_row.application_id::text
        || '?workspace=' || v_row.brand_workspace_id::text,
      v_row.created_at
    from public.brand_memberships membership
    where membership.workspace_id = v_row.brand_workspace_id
      and membership.revoked_at is null
      and membership.user_id <> v_row.creator_user_id
    on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
end;
$$;
revoke all on function
  cosign_private.record_new_application_in_app_notifications(uuid)
  from public, anon, authenticated;

create function cosign_private.record_new_application_from_outbox()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.record_new_application_in_app_notifications(
    new.application_id
  );
  return new;
end;
$$;
revoke all on function cosign_private.record_new_application_from_outbox()
  from public, anon, authenticated;
create trigger application_record_in_app_notification
  after insert on cosign_private.application_notification_outbox
  for each row execute function
    cosign_private.record_new_application_from_outbox();

do $$
declare v_row record;
begin
  for v_row in select application_id
      from cosign_private.application_notification_outbox loop
    perform cosign_private.record_new_application_in_app_notifications(
      v_row.application_id
    );
  end loop;
end;
$$;

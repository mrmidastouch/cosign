-- Separate Creator and Brand notification feeds for users who hold both
-- roles. Retain the original internal functions but remove client grants.
-- Backfill: none; existing rows already carry recipient_role.
-- RLS: party checks stay in the definer read/mark functions.
-- Repair: forward migration preserving notification read state.
-- Test: role_scoped_message_notifications.sql.

revoke execute on function public.list_my_in_app_notifications(
  timestamptz, uuid, integer
) from authenticated;
revoke execute on function public.count_my_unread_in_app_notifications()
  from authenticated;

create function public.list_my_in_app_notifications_for_role(
  p_role text,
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
  if p_role is null or p_role not in ('creator', 'brand')
      or p_limit is null or p_limit < 1 or p_limit > 50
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
      and notification.recipient_role = p_role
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
revoke all on function public.list_my_in_app_notifications_for_role(
  text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_my_in_app_notifications_for_role(
  text, timestamptz, uuid, integer
) to authenticated;

create function public.count_my_unread_in_app_notifications_for_role(
  p_role text
)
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
  if p_role is null or p_role not in ('creator', 'brand') then
    raise exception 'invalid_notification_role' using errcode = '22023';
  end if;
  select pg_catalog.count(*)::integer into v_count
    from public.in_app_notifications notification
    where notification.recipient_user_id = v_actor
      and notification.recipient_role = p_role
      and notification.read_at is null
      and cosign_private.can_read_in_app_notification(
        notification.id, v_actor
      );
  return v_count;
end;
$$;
revoke all on function public.count_my_unread_in_app_notifications_for_role(
  text
) from public, anon, authenticated;
grant execute on function public.count_my_unread_in_app_notifications_for_role(
  text
) to authenticated;

-- Bind notification preference mutations to the owner observed by the client.
-- A session can change after the UI's ownership check but before the RPC is
-- dispatched; these wrappers reject that stale request inside the transaction.
begin;

create function public.save_my_notification_preferences_for_owner(
  p_expected_user_id uuid,
  p_role text,
  p_push_enabled boolean,
  p_category_preferences jsonb,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  push_enabled boolean,
  category_preferences jsonb,
  version integer,
  updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
begin
  if p_expected_user_id is null or p_expected_user_id is distinct from auth.uid() then
    raise exception 'notification_preference_owner_changed' using errcode = '42501';
  end if;
  return query select * from public.save_my_notification_preferences(
    p_role, p_push_enabled, p_category_preferences, p_expected_version, p_request_id
  );
end;
$$;
revoke all on function public.save_my_notification_preferences_for_owner(
  uuid, text, boolean, jsonb, integer, uuid
) from public, anon, authenticated;
grant execute on function public.save_my_notification_preferences_for_owner(
  uuid, text, boolean, jsonb, integer, uuid
) to authenticated;

create function public.save_my_notification_email_preference_for_owner(
  p_expected_user_id uuid,
  p_role text,
  p_email_enabled boolean,
  p_expected_version integer,
  p_request_id uuid
)
returns table (email_enabled boolean, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
begin
  if p_expected_user_id is null or p_expected_user_id is distinct from auth.uid() then
    raise exception 'notification_preference_owner_changed' using errcode = '42501';
  end if;
  return query select * from public.save_my_notification_email_preference(
    p_role, p_email_enabled, p_expected_version, p_request_id
  );
end;
$$;
revoke all on function public.save_my_notification_email_preference_for_owner(
  uuid, text, boolean, integer, uuid
) from public, anon, authenticated;
grant execute on function public.save_my_notification_email_preference_for_owner(
  uuid, text, boolean, integer, uuid
) to authenticated;

commit;

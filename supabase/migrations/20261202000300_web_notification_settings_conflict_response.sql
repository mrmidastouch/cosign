-- Translate only the deterministic stale-version error for the web client.
create function public.save_my_notification_settings_for_owner_web(
  p_expected_user_id uuid, p_role text, p_push_enabled boolean, p_email_enabled boolean,
  p_category_preferences jsonb, p_expected_version integer, p_request_id uuid
) returns table (push_enabled boolean, email_enabled boolean, category_preferences jsonb,
  version integer, updated_at timestamptz)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.save_my_notification_settings_for_owner(
    p_expected_user_id, p_role, p_push_enabled, p_email_enabled,
    p_category_preferences, p_expected_version, p_request_id
  );
exception when serialization_failure then
  if sqlerrm = 'stale_notification_preferences' then
    raise exception 'stale_notification_preferences' using errcode = 'P0001';
  end if;
  raise;
end;
$$;
revoke all on function public.save_my_notification_settings_for_owner_web(uuid,text,boolean,boolean,jsonb,integer,uuid) from public, anon;
grant execute on function public.save_my_notification_settings_for_owner_web(uuid,text,boolean,boolean,jsonb,integer,uuid) to authenticated;

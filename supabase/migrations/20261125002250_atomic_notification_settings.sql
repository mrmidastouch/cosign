begin;

-- A null email value identifies a receipt written by the legacy push/category RPC.
alter table cosign_private.notification_preference_requests
  add column email_enabled boolean;

create function public.get_my_notification_settings(p_role text)
returns table (
  push_enabled boolean,
  email_enabled boolean,
  category_preferences jsonb,
  version integer,
  updated_at timestamptz
)
language sql stable security invoker set search_path = ''
as $$
  select preferences.push_enabled, email.email_enabled, preferences.category_preferences,
    preferences.version, preferences.updated_at
  from public.get_my_notification_preferences(p_role) preferences
  cross join public.get_my_notification_email_preference(p_role) email;
$$;
revoke all on function public.get_my_notification_settings(text) from public, anon, authenticated;
grant execute on function public.get_my_notification_settings(text) to authenticated;

create function public.save_my_notification_settings_for_owner(
  p_expected_user_id uuid,
  p_role text,
  p_push_enabled boolean,
  p_email_enabled boolean,
  p_category_preferences jsonb,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  push_enabled boolean,
  email_enabled boolean,
  category_preferences jsonb,
  version integer,
  updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid;
  v_current public.notification_preferences%rowtype;
  v_prior cosign_private.notification_preference_requests%rowtype;
begin
  if p_expected_user_id is null or p_expected_user_id is distinct from auth.uid() then
    raise exception 'notification_preference_owner_changed' using errcode = '42501';
  end if;
  v_actor := cosign_private.require_notification_preference_role(p_role);
  if p_push_enabled is null or p_email_enabled is null or p_expected_version is null
      or p_expected_version < 0 or p_request_id is null
      or not cosign_private.valid_notification_categories(p_role, p_category_preferences) then
    raise exception 'invalid_notification_preferences' using errcode = '22023';
  end if;

  -- Share the lock order with the separately deployed channel writers.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':' || p_request_id::text, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':notification-preferences:' || p_role, 0)
  );
  select * into v_prior
  from cosign_private.notification_preference_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.role <> p_role or v_prior.expected_version <> p_expected_version
        or v_prior.push_enabled <> p_push_enabled
        or v_prior.email_enabled is distinct from p_email_enabled
        or v_prior.category_preferences <> p_category_preferences then
      raise exception 'notification_preferences_idempotency_conflict' using errcode = '22023';
    end if;
    return query select v_prior.push_enabled, v_prior.email_enabled, v_prior.category_preferences,
      v_prior.result_version, v_prior.result_updated_at;
    return;
  end if;
  if exists (
    select 1 from cosign_private.notification_email_preference_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id
  ) then
    raise exception 'notification_preference_request_id_in_use' using errcode = '22023';
  end if;

  select * into v_current
  from public.notification_preferences preference
  where preference.user_id = v_actor and preference.role = p_role
  for update;
  if coalesce(v_current.version, 0) <> p_expected_version then
    raise exception 'stale_notification_preferences' using errcode = '40001';
  end if;

  if (v_current.push_enabled, v_current.email_enabled, v_current.category_preferences)
      is distinct from (p_push_enabled, p_email_enabled, p_category_preferences) then
    insert into public.notification_preferences as preference (
      user_id, role, push_enabled, email_enabled, category_preferences, version, updated_at
    ) values (
      v_actor, p_role, p_push_enabled, p_email_enabled, p_category_preferences,
      p_expected_version + 1, pg_catalog.clock_timestamp()
    ) on conflict (user_id, role) do update
      set push_enabled = excluded.push_enabled, email_enabled = excluded.email_enabled,
          category_preferences = excluded.category_preferences, version = excluded.version,
          updated_at = excluded.updated_at
    returning preference.* into v_current;

    insert into public.audit_events (actor_user_id, action, subject_type, subject_id, request_id, details)
    values (v_actor, 'notification_preferences.updated', 'notification_preferences', v_actor, p_request_id,
      pg_catalog.jsonb_build_object('role', p_role, 'push_enabled', v_current.push_enabled,
        'email_enabled', v_current.email_enabled, 'category_preferences', v_current.category_preferences,
        'version', v_current.version));
  end if;
  insert into cosign_private.notification_preference_requests (
    actor_user_id, request_id, role, push_enabled, email_enabled, category_preferences,
    expected_version, result_version, result_updated_at
  ) values (
    v_actor, p_request_id, p_role, v_current.push_enabled, v_current.email_enabled,
    v_current.category_preferences, p_expected_version, v_current.version, v_current.updated_at
  );
  return query select v_current.push_enabled, v_current.email_enabled, v_current.category_preferences,
    v_current.version, v_current.updated_at;
end;
$$;
revoke all on function public.save_my_notification_settings_for_owner(uuid, text, boolean, boolean, jsonb, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.save_my_notification_settings_for_owner(uuid, text, boolean, boolean, jsonb, integer, uuid)
  to authenticated;

commit;

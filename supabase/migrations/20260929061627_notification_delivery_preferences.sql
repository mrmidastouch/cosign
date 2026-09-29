-- Role-scoped, owner-controlled preferences for optional push delivery.
-- In-app notifications remain available regardless of these preferences.
-- Push transport remains unconfigured; saved choices are not delivery proof.
-- Backfill: none; absent rows read as opted out of push with all categories on.
-- RLS: server-only tables; authenticated clients use scoped getter/save RPCs.
-- Repair: forward-only; preserve preference versions and request receipts.
-- Test: notification_delivery_preferences.sql.

create table public.notification_preferences (
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null check (role in ('creator', 'brand')),
  push_enabled boolean not null default false,
  category_preferences jsonb not null,
  version integer not null check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, role),
  constraint notification_preferences_category_shape check (
    (role = 'creator'
      and category_preferences - array[
        'campaigns', 'deals', 'payments', 'community', 'progression', 'support'
      ] = '{}'::jsonb)
    or (role = 'brand'
      and category_preferences - array[
        'campaigns', 'deals', 'payments', 'support'
      ] = '{}'::jsonb)
  ),
  constraint notification_preferences_category_values check (
    coalesce(pg_catalog.jsonb_typeof(category_preferences) = 'object'
    and pg_catalog.jsonb_typeof(category_preferences -> 'campaigns') = 'boolean'
    and pg_catalog.jsonb_typeof(category_preferences -> 'deals') = 'boolean'
    and pg_catalog.jsonb_typeof(category_preferences -> 'payments') = 'boolean'
    and pg_catalog.jsonb_typeof(category_preferences -> 'support') = 'boolean'
    and (role <> 'creator' or (
      pg_catalog.jsonb_typeof(category_preferences -> 'community') = 'boolean'
      and pg_catalog.jsonb_typeof(category_preferences -> 'progression') = 'boolean'
    )), false)
  )
);
alter table public.notification_preferences enable row level security;
revoke all on public.notification_preferences from public, anon, authenticated;

create table cosign_private.notification_preference_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  role text not null check (role in ('creator', 'brand')),
  push_enabled boolean not null,
  category_preferences jsonb not null,
  expected_version integer not null check (expected_version >= 0),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.notification_preference_requests enable row level security;
revoke all on cosign_private.notification_preference_requests
  from public, anon, authenticated;

create function cosign_private.require_notification_preference_role(p_role text)
returns uuid
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_role is null or p_role not in ('creator', 'brand') then
    raise exception 'invalid_notification_role' using errcode = '22023';
  end if;
  if p_role = 'creator' and not exists (
      select 1 from public.creator_accounts account
      where account.user_id = v_actor and account.onboarding_state = 'complete'
  ) then
    raise exception 'notification_preferences_unavailable' using errcode = '42501';
  end if;
  if p_role = 'brand' and not exists (
      select 1 from public.brand_memberships membership
      where membership.user_id = v_actor and membership.revoked_at is null
  ) then
    raise exception 'notification_preferences_unavailable' using errcode = '42501';
  end if;
  return v_actor;
end;
$$;
revoke all on function cosign_private.require_notification_preference_role(text)
  from public, anon, authenticated;

create function cosign_private.valid_notification_categories(
  p_role text, p_categories jsonb
)
returns boolean
language sql immutable set search_path = ''
as $$
  select coalesce(case p_role
    when 'creator' then
      pg_catalog.jsonb_typeof(p_categories) = 'object'
      and p_categories - array[
        'campaigns', 'deals', 'payments', 'community', 'progression', 'support'
      ] = '{}'::jsonb
      and pg_catalog.jsonb_typeof(p_categories -> 'campaigns') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'deals') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'payments') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'community') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'progression') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'support') = 'boolean'
    when 'brand' then
      pg_catalog.jsonb_typeof(p_categories) = 'object'
      and p_categories - array[
        'campaigns', 'deals', 'payments', 'support'
      ] = '{}'::jsonb
      and pg_catalog.jsonb_typeof(p_categories -> 'campaigns') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'deals') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'payments') = 'boolean'
      and pg_catalog.jsonb_typeof(p_categories -> 'support') = 'boolean'
    else false
  end, false)
$$;
revoke all on function cosign_private.valid_notification_categories(text, jsonb)
  from public, anon, authenticated;

create function public.get_my_notification_preferences(p_role text)
returns table (
  push_enabled boolean,
  category_preferences jsonb,
  version integer,
  updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_notification_preference_role(p_role);
begin
  return query
    select coalesce(preference.push_enabled, false),
      coalesce(preference.category_preferences,
        case p_role
          when 'creator' then pg_catalog.jsonb_build_object(
            'campaigns', true, 'deals', true, 'payments', true,
            'community', true, 'progression', true, 'support', true
          )
          else pg_catalog.jsonb_build_object(
            'campaigns', true, 'deals', true, 'payments', true, 'support', true
          )
        end),
      coalesce(preference.version, 0), preference.updated_at
    from (select 1) seed
    left join public.notification_preferences preference
      on preference.user_id = v_actor and preference.role = p_role;
end;
$$;
revoke all on function public.get_my_notification_preferences(text)
  from public, anon, authenticated;
grant execute on function public.get_my_notification_preferences(text)
  to authenticated;

create function public.save_my_notification_preferences(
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
declare
  v_actor uuid;
  v_current public.notification_preferences%rowtype;
  v_prior cosign_private.notification_preference_requests%rowtype;
  v_push boolean;
  v_categories jsonb;
  v_version integer;
  v_updated_at timestamptz;
  v_changed boolean := false;
begin
  v_actor := cosign_private.require_notification_preference_role(p_role);
  if p_push_enabled is null or p_expected_version is null
      or p_expected_version < 0 or p_request_id is null
      or p_category_preferences is null
      or not cosign_private.valid_notification_categories(
        p_role, p_category_preferences
      ) then
    raise exception 'invalid_notification_preferences' using errcode = '22023';
  end if;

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
    if v_prior.role <> p_role
        or v_prior.push_enabled <> p_push_enabled
        or v_prior.category_preferences <> p_category_preferences
        or v_prior.expected_version <> p_expected_version then
      raise exception 'notification_preferences_idempotency_conflict'
        using errcode = '22023';
    end if;
    -- Return the snapshot recorded by this attempt, even if a later device
    -- has since changed the user's current preferences.
    push_enabled := v_prior.push_enabled;
    category_preferences := v_prior.category_preferences;
    version := v_prior.result_version;
    updated_at := v_prior.result_updated_at;
    return next;
    return;
  end if;

  select * into v_current
    from public.notification_preferences preference
    where preference.user_id = v_actor and preference.role = p_role
    for update;
  if found then
    if v_current.version <> p_expected_version then
      raise exception 'stale_notification_preferences' using errcode = '40001';
    end if;
    v_changed := v_current.push_enabled <> p_push_enabled
      or v_current.category_preferences <> p_category_preferences;
    if v_changed then
      update public.notification_preferences preference
        set push_enabled = p_push_enabled,
            category_preferences = p_category_preferences,
            version = preference.version + 1,
            updated_at = pg_catalog.clock_timestamp()
        where preference.user_id = v_actor and preference.role = p_role
        returning preference.push_enabled, preference.category_preferences,
          preference.version, preference.updated_at
          into v_push, v_categories, v_version, v_updated_at;
    else
      v_push := v_current.push_enabled;
      v_categories := v_current.category_preferences;
      v_version := v_current.version;
      v_updated_at := v_current.updated_at;
    end if;
  else
    if p_expected_version <> 0 then
      raise exception 'stale_notification_preferences' using errcode = '40001';
    end if;
    insert into public.notification_preferences (
      user_id, role, push_enabled, category_preferences, version
    ) values (
      v_actor, p_role, p_push_enabled, p_category_preferences, 1
    ) returning notification_preferences.push_enabled,
      notification_preferences.category_preferences,
      notification_preferences.version, notification_preferences.updated_at
      into v_push, v_categories, v_version, v_updated_at;
    v_changed := true;
  end if;

  if v_changed then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'notification_preferences.updated',
      'notification_preferences', v_actor, p_request_id,
      pg_catalog.jsonb_build_object(
        'role', p_role,
        'push_enabled', v_push,
        'category_preferences', v_categories,
        'version', v_version
      )
    );
  end if;

  insert into cosign_private.notification_preference_requests (
    actor_user_id, request_id, role, push_enabled, category_preferences,
    expected_version, result_version, result_updated_at
  ) values (
    v_actor, p_request_id, p_role, p_push_enabled, p_category_preferences,
    p_expected_version, v_version, v_updated_at
  );

  push_enabled := v_push;
  category_preferences := v_categories;
  version := v_version;
  updated_at := v_updated_at;
  return next;
end;
$$;
revoke all on function public.save_my_notification_preferences(
  text, boolean, jsonb, integer, uuid
) from public, anon, authenticated;
grant execute on function public.save_my_notification_preferences(
  text, boolean, jsonb, integer, uuid
) to authenticated;

comment on table public.notification_preferences is
  'Owner-controlled optional push preferences by role; in-app delivery is not disabled.';

-- First-party workspace usage analytics. Collection is opt-in and stores only
-- a bounded event name, route category, role, owner, browser session, and time.
-- Message content, payment data, provider tokens, and social metrics have no
-- columns or event inputs in this contract.

create table public.product_analytics_preferences (
  user_id uuid primary key references auth.users (id) on delete cascade,
  enabled boolean not null,
  version integer not null check (version > 0),
  updated_at timestamptz not null default now()
);
alter table public.product_analytics_preferences enable row level security;
revoke all on public.product_analytics_preferences from public, anon, authenticated;

create table cosign_private.product_analytics_preference_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  enabled boolean not null,
  expected_version integer not null check (expected_version >= 0),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.product_analytics_preference_requests enable row level security;
revoke all on cosign_private.product_analytics_preference_requests
  from public, anon, authenticated, service_role;

create table public.product_analytics_events (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  event_id uuid not null,
  session_id uuid not null,
  role text not null check (role in ('creator', 'brand')),
  event_name text not null check (event_name in (
    'workspace_page_viewed',
    'campaign_application_submitted',
    'campaign_published',
    'brand_outreach_sent',
    'deal_message_sent',
    'deliverable_submitted',
    'notification_opened',
    'profile_saved'
  )),
  route_key text not null check (route_key in (
    'creator_desk', 'creator_board', 'creator_campaign_detail', 'creator_deals',
    'creator_deal_detail', 'creator_deal_messages', 'creator_campaign_room',
    'creator_community', 'creator_friend_profile', 'creator_friend_messages',
    'creator_notifications', 'creator_office', 'creator_training',
    'brand_desk', 'brand_campaigns', 'brand_campaign_editor', 'brand_applicants',
    'brand_creators', 'brand_inbox', 'brand_deal_messages', 'brand_campaign_room',
    'brand_contracts', 'brand_notifications'
  )),
  recorded_at timestamptz not null default now(),
  primary key (actor_user_id, event_id),
  constraint product_analytics_event_role_route check (
    (role = 'creator' and left(route_key, 8) = 'creator_')
    or (role = 'brand' and left(route_key, 6) = 'brand_')
  )
);
alter table public.product_analytics_events enable row level security;
revoke all on public.product_analytics_events from public, anon, authenticated, service_role;
create index product_analytics_events_recent_idx
  on public.product_analytics_events (recorded_at desc, role, event_name, route_key);
create index product_analytics_events_owner_recent_idx
  on public.product_analytics_events (actor_user_id, recorded_at desc);

create function public.get_my_product_analytics_preference()
returns table (enabled boolean, version integer, updated_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  return query
    select coalesce(preference.enabled, false),
      coalesce(preference.version, 0), preference.updated_at
    from (select 1) seed
    left join public.product_analytics_preferences preference
      on preference.user_id = v_actor;
end;
$$;
revoke all on function public.get_my_product_analytics_preference()
  from public, anon, authenticated;
grant execute on function public.get_my_product_analytics_preference()
  to authenticated;

create function public.save_my_product_analytics_preference(
  p_enabled boolean,
  p_expected_version integer,
  p_request_id uuid
)
returns table (enabled boolean, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_prior cosign_private.product_analytics_preference_requests%rowtype;
  v_enabled boolean := false;
  v_version integer := 0;
  v_updated timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_enabled is null or p_expected_version is null or p_expected_version < 0
      or p_request_id is null then
    raise exception 'invalid_product_analytics_preference' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':product-analytics-preference', 0)
  );
  select * into v_prior
    from cosign_private.product_analytics_preference_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.enabled <> p_enabled
        or v_prior.expected_version <> p_expected_version then
      raise exception 'product_analytics_preference_request_conflict'
        using errcode = '23505';
    end if;
    return query select v_prior.enabled, v_prior.result_version, v_prior.result_updated_at;
    return;
  end if;

  select preference.enabled, preference.version, preference.updated_at
    into v_enabled, v_version, v_updated
    from public.product_analytics_preferences preference
    where preference.user_id = v_actor
    for update;
  if not found then
    v_enabled := false;
    v_version := 0;
    v_updated := null;
  end if;
  if v_version <> p_expected_version then
    raise exception 'stale_product_analytics_preference' using errcode = '40001';
  end if;

  insert into public.product_analytics_preferences (user_id, enabled, version)
    values (v_actor, p_enabled, 1)
    on conflict (user_id) do update set
      enabled = excluded.enabled,
      version = public.product_analytics_preferences.version + 1,
      updated_at = now()
    returning product_analytics_preferences.enabled,
      product_analytics_preferences.version,
      product_analytics_preferences.updated_at
    into v_enabled, v_version, v_updated;

  insert into cosign_private.product_analytics_preference_requests (
    actor_user_id, request_id, enabled, expected_version,
    result_version, result_updated_at
  ) values (v_actor, p_request_id, p_enabled, p_expected_version, v_version, v_updated);

  if not p_enabled then
    delete from public.product_analytics_events event
      where event.actor_user_id = v_actor;
  end if;

  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, request_id)
    values (v_actor,
      case when p_enabled then 'product_analytics_opted_in' else 'product_analytics_opted_out' end,
      'product_analytics_preference', v_actor, p_request_id);

  return query select v_enabled, v_version, v_updated;
end;
$$;
revoke all on function public.save_my_product_analytics_preference(boolean, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.save_my_product_analytics_preference(boolean, integer, uuid)
  to authenticated;

create function public.record_my_product_analytics_event(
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
        'workspace_page_viewed', 'campaign_application_submitted', 'campaign_published',
        'brand_outreach_sent', 'deal_message_sent', 'deliverable_submitted',
        'notification_opened', 'profile_saved'
      )
      or p_route_key not in (
        'creator_desk', 'creator_board', 'creator_campaign_detail', 'creator_deals',
        'creator_deal_detail', 'creator_deal_messages', 'creator_campaign_room',
        'creator_community', 'creator_friend_profile', 'creator_friend_messages',
        'creator_notifications', 'creator_office', 'creator_training',
        'brand_desk', 'brand_campaigns', 'brand_campaign_editor', 'brand_applicants',
        'brand_creators', 'brand_inbox', 'brand_deal_messages', 'brand_campaign_room',
        'brand_contracts', 'brand_notifications'
      )
      or (p_role = 'creator' and left(p_route_key, 8) <> 'creator_')
      or (p_role = 'brand' and left(p_route_key, 6) <> 'brand_') then
    raise exception 'invalid_product_analytics_event' using errcode = '22023';
  end if;
  -- Serialize writes with preference revocation. An event that started before
  -- opt-out must not be able to insert after the opt-out deletes owner rows.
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

create function public.get_product_analytics_summary()
returns table (
  role text,
  event_name text,
  route_key text,
  event_count bigint,
  contributing_accounts bigint
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('product_analytics:read');
  return query
    select event.role, event.event_name, event.route_key,
      count(*)::bigint, count(distinct event.actor_user_id)::bigint
    from public.product_analytics_events event
    where event.recorded_at >= now() - interval '30 days'
    group by event.role, event.event_name, event.route_key
    having count(distinct event.actor_user_id) >= 5
    order by event.role, event.event_name, event.route_key;
end;
$$;
revoke all on function public.get_product_analytics_summary()
  from public, anon, authenticated;
grant execute on function public.get_product_analytics_summary()
  to authenticated;

create function public.prune_product_analytics_events()
returns bigint
language plpgsql security definer set search_path = ''
as $$
declare v_deleted bigint;
begin
  delete from public.product_analytics_events
    where recorded_at < now() - interval '30 days';
  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$$;
revoke all on function public.prune_product_analytics_events()
  from public, anon, authenticated;
grant execute on function public.prune_product_analytics_events()
  to service_role;

comment on table public.product_analytics_events is
  'Opt-in, first-party route and workflow events. Direct client access is denied; inputs have no free-form payload or sensitive content fields. Delete rows after 30 days and when the owner revokes consent.';
comment on function public.get_product_analytics_summary() is
  'Staff AAL2 aggregate for the last 30 days; groups with fewer than five distinct Creator/Brand accounts are suppressed.';
comment on function public.prune_product_analytics_events() is
  'Run from a trusted scheduled database job at least daily to enforce the 30-day event retention window.';

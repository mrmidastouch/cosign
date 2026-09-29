-- Creator-to-Creator friend requests and safety controls.
-- Forward intent: exact-handle search, versioned request transitions, explicit
-- blocking, and private reports. Requests are limited to 20 new sends/day.
-- Backfill: none. No existing Creator relationships are present.
-- RLS: all relationship tables are server-only; authenticated clients use
-- role-checked security-definer RPCs that return public profile columns only.
-- Indexes: canonical pair uniqueness, participant/status feeds, and rate checks.
-- Repair: forward-only state repair; preserve audit and report evidence.
-- Test: creator_friend_connections.sql covers scope, privacy, retries,
-- transitions, blocking, reporting, and the request limit.

create table public.creator_friend_connections (
  id uuid primary key default gen_random_uuid(),
  user_low_id uuid not null references auth.users (id) on delete restrict,
  user_high_id uuid not null references auth.users (id) on delete restrict,
  requested_by_user_id uuid not null references auth.users (id) on delete restrict,
  state text not null check (
    state in ('pending', 'accepted', 'declined', 'canceled', 'removed')
  ),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  decided_at timestamptz,
  constraint creator_friend_distinct_users check (user_low_id < user_high_id),
  constraint creator_friend_requester_is_member check (
    requested_by_user_id in (user_low_id, user_high_id)
  ),
  unique (user_low_id, user_high_id)
);
create index creator_friend_low_feed_idx
  on public.creator_friend_connections (user_low_id, state, updated_at desc, id desc);
create index creator_friend_high_feed_idx
  on public.creator_friend_connections (user_high_id, state, updated_at desc, id desc);
alter table public.creator_friend_connections enable row level security;
revoke all on public.creator_friend_connections from public, anon, authenticated;

create table public.creator_friend_blocks (
  blocker_user_id uuid not null references auth.users (id) on delete restrict,
  blocked_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint creator_friend_block_distinct_users check (
    blocker_user_id <> blocked_user_id
  ),
  primary key (blocker_user_id, blocked_user_id)
);
create index creator_friend_blocks_blocked_idx
  on public.creator_friend_blocks (blocked_user_id, blocker_user_id);
alter table public.creator_friend_blocks enable row level security;
revoke all on public.creator_friend_blocks from public, anon, authenticated;

create table cosign_private.creator_friend_action_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (
    operation in ('send', 'accept', 'decline', 'cancel', 'remove', 'block', 'unblock', 'report')
  ),
  target_user_id uuid not null references auth.users (id) on delete restrict,
  connection_id uuid references public.creator_friend_connections (id) on delete restrict,
  expected_version integer,
  result_state text not null,
  result_version integer,
  result_id uuid,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.creator_friend_action_requests enable row level security;
revoke all on cosign_private.creator_friend_action_requests
  from public, anon, authenticated;

create table cosign_private.creator_friend_request_events (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  target_user_id uuid not null references auth.users (id) on delete restrict,
  occurred_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
create index creator_friend_request_events_rate_idx
  on cosign_private.creator_friend_request_events (actor_user_id, occurred_at desc);
alter table cosign_private.creator_friend_request_events enable row level security;
revoke all on cosign_private.creator_friend_request_events
  from public, anon, authenticated;

create table cosign_private.creator_safety_reports (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null,
  reporter_user_id uuid not null references auth.users (id) on delete restrict,
  target_user_id uuid not null references auth.users (id) on delete restrict,
  category text not null check (
    category in ('harassment', 'spam', 'impersonation', 'unsafe_content', 'other')
  ),
  details text not null default '' check (
    char_length(details) <= 2000 and details = btrim(details)
  ),
  state text not null default 'open' check (state in ('open', 'reviewing', 'resolved')),
  created_at timestamptz not null default now(),
  constraint creator_safety_report_distinct_users check (
    reporter_user_id <> target_user_id
  ),
  unique (reporter_user_id, request_id)
);
create index creator_safety_reports_queue_idx
  on cosign_private.creator_safety_reports (state, created_at, id);
alter table cosign_private.creator_safety_reports enable row level security;
revoke all on cosign_private.creator_safety_reports from public, anon, authenticated;

create function cosign_private.require_complete_creator(p_user_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_user_id is null or not exists (
    select 1 from public.creator_accounts account
    where account.user_id = p_user_id and account.onboarding_state = 'complete'
  ) then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;
end;
$$;
revoke all on function cosign_private.require_complete_creator(uuid)
  from public, anon, authenticated;

create function public.search_creators_for_friends(p_handle text)
returns table (
  profile_id uuid,
  handle text,
  display_name text,
  avatar_path text,
  friendship_state text,
  connection_id uuid
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_handle text;
begin
  perform cosign_private.require_complete_creator(v_actor);
  v_handle := pg_catalog.lower(pg_catalog.regexp_replace(
    pg_catalog.btrim(p_handle), '^@', ''
  ));
  if p_handle is null or pg_catalog.char_length(v_handle) < 1
      or pg_catalog.char_length(v_handle) > 80 then
    raise exception 'invalid_creator_handle' using errcode = '22023';
  end if;

  return query
    select profile.id, profile.handle, profile.display_name, profile.avatar_path,
      case
        when connection.id is null then 'none'
        when connection.state = 'accepted' then 'friends'
        when connection.requested_by_user_id = v_actor then 'outgoing_pending'
        else 'incoming_pending'
      end,
      connection.id
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    left join public.creator_friend_connections connection
      on connection.user_low_id = least(v_actor, profile.owner_user_id)
        and connection.user_high_id = greatest(v_actor, profile.owner_user_id)
        and connection.state in ('pending', 'accepted')
    where profile.kind = 'creator'
      and profile.published_at is not null
      and pg_catalog.lower(profile.handle) = v_handle
      and profile.owner_user_id <> v_actor
      and not exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = profile.owner_user_id)
          or (block.blocker_user_id = profile.owner_user_id
            and block.blocked_user_id = v_actor)
      )
    limit 1;
end;
$$;
revoke all on function public.search_creators_for_friends(text)
  from public, anon, authenticated;
grant execute on function public.search_creators_for_friends(text)
  to authenticated;

create function public.get_creator_friend_profile(p_profile_id uuid)
returns table (
  profile_id uuid,
  handle text,
  display_name text,
  avatar_path text,
  bio text,
  friendship_state text,
  connection_id uuid,
  connection_version integer,
  connection_direction text
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_profile_id is null then
    raise exception 'invalid_creator_profile' using errcode = '22023';
  end if;
  return query
    select profile.id, profile.handle, profile.display_name,
      profile.avatar_path, profile.bio,
      case
        when connection.id is null then 'none'
        when connection.state = 'accepted' then 'friends'
        when connection.requested_by_user_id = v_actor then 'outgoing_pending'
        else 'incoming_pending'
      end,
      connection.id, connection.version,
      case
        when connection.id is null then null
        when connection.state = 'accepted' then 'friends'
        when connection.requested_by_user_id = v_actor then 'sent'
        else 'incoming'
      end
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    left join public.creator_friend_connections connection
      on connection.user_low_id = least(v_actor, profile.owner_user_id)
        and connection.user_high_id = greatest(v_actor, profile.owner_user_id)
        and connection.state in ('pending', 'accepted')
    where profile.id = p_profile_id and profile.kind = 'creator'
      and profile.published_at is not null and profile.owner_user_id <> v_actor
      and not exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = profile.owner_user_id)
          or (block.blocker_user_id = profile.owner_user_id
            and block.blocked_user_id = v_actor)
      )
    limit 1;
end;
$$;
revoke all on function public.get_creator_friend_profile(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_friend_profile(uuid)
  to authenticated;

create function public.list_my_creator_friend_connections(
  p_bucket text default 'all',
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  connection_id uuid,
  state text,
  direction text,
  version integer,
  profile_id uuid,
  handle text,
  display_name text,
  avatar_path text,
  updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_bucket is null or p_bucket not in ('all', 'incoming', 'sent', 'friends')
      or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_friend_page' using errcode = '22023';
  end if;

  return query
    select connection.id, connection.state,
      case when connection.state = 'accepted' then 'friends'
        when connection.requested_by_user_id = v_actor then 'sent'
        else 'incoming' end,
      connection.version, profile.id, profile.handle, profile.display_name,
      profile.avatar_path, connection.updated_at
    from public.creator_friend_connections connection
    join public.profiles profile on profile.owner_user_id =
      case when connection.user_low_id = v_actor
        then connection.user_high_id else connection.user_low_id end
    where v_actor in (connection.user_low_id, connection.user_high_id)
      and connection.state in ('pending', 'accepted')
      and profile.kind = 'creator'
      and not exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor
            and block.blocked_user_id = profile.owner_user_id)
          or (block.blocker_user_id = profile.owner_user_id
            and block.blocked_user_id = v_actor)
      )
      and (p_bucket = 'all'
        or (p_bucket = 'incoming' and connection.state = 'pending'
          and connection.requested_by_user_id <> v_actor)
        or (p_bucket = 'sent' and connection.state = 'pending'
          and connection.requested_by_user_id = v_actor)
        or (p_bucket = 'friends' and connection.state = 'accepted'))
      and (p_before_at is null
        or (connection.updated_at, connection.id) < (p_before_at, p_before_id))
    order by connection.updated_at desc, connection.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_creator_friend_connections(
  text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_my_creator_friend_connections(
  text, timestamptz, uuid, integer
) to authenticated;

create function public.send_creator_friend_request(
  p_target_profile_id uuid,
  p_request_id uuid
)
returns table (connection_id uuid, state text, version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_low uuid;
  v_high uuid;
  v_connection public.creator_friend_connections%rowtype;
  v_prior cosign_private.creator_friend_action_requests%rowtype;
  v_recent integer;
  v_created boolean := false;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_friend_request' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    where profile.id = p_target_profile_id
      and profile.kind = 'creator' and profile.published_at is not null;
  if v_target is null or v_target = v_actor then
    raise exception 'creator_unavailable' using errcode = '42501';
  end if;

  v_low := least(v_actor, v_target);
  v_high := greatest(v_actor, v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_low::text || ':' || v_high::text, 0
  ));
  if exists (
    select 1 from public.creator_friend_blocks block
    where (block.blocker_user_id = v_actor and block.blocked_user_id = v_target)
      or (block.blocker_user_id = v_target and block.blocked_user_id = v_actor)
  ) then
    raise exception 'creator_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.creator_friend_action_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'send' or v_prior.target_user_id <> v_target
        or v_prior.connection_id is null then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    select * into v_connection from public.creator_friend_connections connection
      where connection.id = v_prior.connection_id for update;
    if v_connection.id is null or v_connection.version <> v_prior.result_version
        or v_connection.state <> v_prior.result_state then
      raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
    end if;
    return query select v_connection.id, v_connection.state, v_connection.version;
    return;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'creator_friend_request_rate:' || v_actor::text, 0
  ));
  delete from cosign_private.creator_friend_request_events event
    where event.actor_user_id = v_actor
      and event.occurred_at <= pg_catalog.now() - interval '24 hours';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.creator_friend_request_events event
    where event.actor_user_id = v_actor
      and event.occurred_at > pg_catalog.now() - interval '24 hours';
  if v_recent >= 20 then
    raise exception 'creator_friend_request_rate_limited' using errcode = '54000';
  end if;

  select * into v_connection from public.creator_friend_connections connection
    where connection.user_low_id = v_low
      and connection.user_high_id = v_high for update;
  if v_connection.id is null then
    insert into public.creator_friend_connections (
      user_low_id, user_high_id, requested_by_user_id, state
    ) values (v_low, v_high, v_actor, 'pending')
    returning * into v_connection;
    v_created := true;
  elsif v_connection.state = 'pending'
      and v_connection.requested_by_user_id = v_actor then
    null;
  elsif v_connection.state = 'pending' then
    raise exception 'creator_friend_incoming_request_exists' using errcode = 'P0001';
  elsif v_connection.state = 'accepted' then
    raise exception 'creator_already_friends' using errcode = 'P0001';
  else
    update public.creator_friend_connections connection set
      requested_by_user_id = v_actor, state = 'pending',
      version = connection.version + 1, created_at = pg_catalog.now(),
      updated_at = pg_catalog.now(), decided_at = null
      where connection.id = v_connection.id
      returning * into v_connection;
    v_created := true;
  end if;

  if v_created then
    insert into cosign_private.creator_friend_request_events (
      actor_user_id, request_id, target_user_id
    ) values (v_actor, p_request_id, v_target);
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'creator_friend_requested', 'creator_friend_connection',
      v_connection.id, p_request_id,
      pg_catalog.jsonb_build_object('state', v_connection.state,
        'version', v_connection.version)
    );
  end if;
  insert into cosign_private.creator_friend_action_requests (
    actor_user_id, request_id, operation, target_user_id, connection_id,
    result_state, result_version
  ) values (
    v_actor, p_request_id, 'send', v_target, v_connection.id,
    v_connection.state, v_connection.version
  );
  return query select v_connection.id, v_connection.state, v_connection.version;
end;
$$;
revoke all on function public.send_creator_friend_request(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.send_creator_friend_request(uuid, uuid)
  to authenticated;

create function public.transition_creator_friend_connection(
  p_connection_id uuid,
  p_action text,
  p_expected_version integer,
  p_request_id uuid
)
returns table (connection_id uuid, state text, version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_connection public.creator_friend_connections%rowtype;
  v_prior cosign_private.creator_friend_action_requests%rowtype;
  v_target uuid;
  v_new_state text;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_connection_id is null or p_action is null
      or p_action not in ('accept', 'decline', 'cancel', 'remove')
      or p_expected_version is null or p_expected_version < 1
      or p_request_id is null then
    raise exception 'invalid_creator_friend_transition' using errcode = '22023';
  end if;
  select * into v_connection from public.creator_friend_connections connection
    where connection.id = p_connection_id
      and v_actor in (connection.user_low_id, connection.user_high_id)
    for update;
  if v_connection.id is null then
    raise exception 'creator_friend_connection_unavailable' using errcode = '42501';
  end if;
  v_target := case when v_connection.user_low_id = v_actor
    then v_connection.user_high_id else v_connection.user_low_id end;
  if exists (
    select 1 from public.creator_friend_blocks block
    where (block.blocker_user_id = v_actor and block.blocked_user_id = v_target)
      or (block.blocker_user_id = v_target and block.blocked_user_id = v_actor)
  ) then
    raise exception 'creator_friend_connection_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.creator_friend_action_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> p_action or v_prior.target_user_id <> v_target
        or v_prior.connection_id <> p_connection_id
        or v_prior.expected_version <> p_expected_version then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    if v_connection.version <> v_prior.result_version
        or v_connection.state <> v_prior.result_state then
      raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
    end if;
    return query select v_connection.id, v_connection.state, v_connection.version;
    return;
  end if;

  if v_connection.version <> p_expected_version then
    raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
  end if;
  if p_action in ('accept', 'decline') then
    if v_connection.state <> 'pending'
        or v_connection.requested_by_user_id = v_actor then
      raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
    end if;
    v_new_state := case when p_action = 'accept' then 'accepted' else 'declined' end;
  elsif p_action = 'cancel' then
    if v_connection.state <> 'pending'
        or v_connection.requested_by_user_id <> v_actor then
      raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
    end if;
    v_new_state := 'canceled';
  else
    if v_connection.state <> 'accepted' then
      raise exception 'creator_friend_state_conflict' using errcode = 'P0001';
    end if;
    v_new_state := 'removed';
  end if;

  update public.creator_friend_connections connection set
    state = v_new_state, version = connection.version + 1,
    updated_at = pg_catalog.now(), decided_at = pg_catalog.now()
    where connection.id = p_connection_id
    returning * into v_connection;
  insert into cosign_private.creator_friend_action_requests (
    actor_user_id, request_id, operation, target_user_id, connection_id,
    expected_version, result_state, result_version
  ) values (
    v_actor, p_request_id, p_action, v_target, v_connection.id,
    p_expected_version, v_connection.state, v_connection.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_friend_' || p_action, 'creator_friend_connection',
    v_connection.id, p_request_id,
    pg_catalog.jsonb_build_object('state', v_connection.state,
      'version', v_connection.version)
  );
  return query select v_connection.id, v_connection.state, v_connection.version;
end;
$$;
revoke all on function public.transition_creator_friend_connection(
  uuid, text, integer, uuid
) from public, anon, authenticated;
grant execute on function public.transition_creator_friend_connection(
  uuid, text, integer, uuid
) to authenticated;

create function public.list_my_blocked_creators(p_limit integer default 200)
returns table (profile_id uuid, handle text, display_name text, created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'invalid_creator_block_page' using errcode = '22023';
  end if;
  return query
    select profile.id, profile.handle, profile.display_name, block.created_at
    from public.creator_friend_blocks block
    join public.profiles profile on profile.owner_user_id = block.blocked_user_id
      and profile.kind = 'creator'
    where block.blocker_user_id = v_actor
    order by block.created_at desc, profile.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_blocked_creators(integer)
  from public, anon, authenticated;
grant execute on function public.list_my_blocked_creators(integer)
  to authenticated;

create function public.block_creator(
  p_target_profile_id uuid,
  p_request_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_low uuid;
  v_high uuid;
  v_connection public.creator_friend_connections%rowtype;
  v_prior cosign_private.creator_friend_action_requests%rowtype;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_block' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_unavailable' using errcode = '42501';
  end if;
  v_low := least(v_actor, v_target);
  v_high := greatest(v_actor, v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_low::text || ':' || v_high::text, 0
  ));
  select * into v_prior from cosign_private.creator_friend_action_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'block' or v_prior.target_user_id <> v_target then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    return v_prior.result_state = 'blocked';
  end if;

  insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
    values (v_actor, v_target) on conflict do nothing;
  select * into v_connection from public.creator_friend_connections connection
    where connection.user_low_id = v_low
      and connection.user_high_id = v_high for update;
  if v_connection.id is not null and v_connection.state in ('pending', 'accepted') then
    update public.creator_friend_connections connection set
      state = 'removed', version = connection.version + 1,
      updated_at = pg_catalog.now(), decided_at = pg_catalog.now()
      where connection.id = v_connection.id
      returning * into v_connection;
  end if;
  insert into cosign_private.creator_friend_action_requests (
    actor_user_id, request_id, operation, target_user_id, connection_id,
    result_state, result_version
  ) values (
    v_actor, p_request_id, 'block', v_target, v_connection.id,
    'blocked', v_connection.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_block_created', 'creator_profile', p_target_profile_id,
    p_request_id, pg_catalog.jsonb_build_object('connection_removed',
      v_connection.id is not null and v_connection.state = 'removed')
  );
  return true;
end;
$$;
revoke all on function public.block_creator(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.block_creator(uuid, uuid) to authenticated;

create function public.unblock_creator(
  p_target_profile_id uuid,
  p_request_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_low uuid;
  v_high uuid;
  v_prior cosign_private.creator_friend_action_requests%rowtype;
  v_removed integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_unblock' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_unavailable' using errcode = '42501';
  end if;
  v_low := least(v_actor, v_target);
  v_high := greatest(v_actor, v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_low::text || ':' || v_high::text, 0
  ));
  select * into v_prior from cosign_private.creator_friend_action_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'unblock' or v_prior.target_user_id <> v_target then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    return v_prior.result_state = 'unblocked';
  end if;

  delete from public.creator_friend_blocks block
    where block.blocker_user_id = v_actor and block.blocked_user_id = v_target;
  get diagnostics v_removed = row_count;
  insert into cosign_private.creator_friend_action_requests (
    actor_user_id, request_id, operation, target_user_id, result_state
  ) values (
    v_actor, p_request_id, 'unblock', v_target,
    case when v_removed > 0 then 'unblocked' else 'not_blocked' end
  );
  if v_removed > 0 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'creator_block_removed', 'creator_profile', p_target_profile_id,
      p_request_id, '{}'::jsonb
    );
  end if;
  return v_removed > 0;
end;
$$;
revoke all on function public.unblock_creator(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.unblock_creator(uuid, uuid)
  to authenticated;

create function public.report_creator(
  p_target_profile_id uuid,
  p_category text,
  p_details text,
  p_request_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_report cosign_private.creator_safety_reports%rowtype;
  v_prior cosign_private.creator_friend_action_requests%rowtype;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_target_profile_id is null or p_request_id is null
      or p_category is null or p_category not in (
        'harassment', 'spam', 'impersonation', 'unsafe_content', 'other'
      ) or p_details is null or pg_catalog.char_length(p_details) > 2000
      or p_details <> pg_catalog.btrim(p_details) then
    raise exception 'invalid_creator_report' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_unavailable' using errcode = '42501';
  end if;
  select * into v_prior from cosign_private.creator_friend_action_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'report' or v_prior.target_user_id <> v_target then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    select * into v_report from cosign_private.creator_safety_reports report
      where report.reporter_user_id = v_actor and report.request_id = p_request_id;
    if v_report.id is null then
      raise exception 'creator_report_state_conflict' using errcode = 'P0001';
    end if;
    if v_report.category <> p_category or v_report.details <> p_details then
      raise exception 'creator_friend_request_conflict' using errcode = '23505';
    end if;
    return v_report.id;
  end if;

  insert into cosign_private.creator_safety_reports (
    request_id, reporter_user_id, target_user_id, category, details
  ) values (p_request_id, v_actor, v_target, p_category, p_details)
  returning * into v_report;
  insert into cosign_private.creator_friend_action_requests (
    actor_user_id, request_id, operation, target_user_id, result_state, result_id
  ) values (v_actor, p_request_id, 'report', v_target, 'reported', v_report.id);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_user_reported', 'creator_safety_report', v_report.id,
    p_request_id, pg_catalog.jsonb_build_object('category', p_category)
  );
  return v_report.id;
end;
$$;
revoke all on function public.report_creator(uuid, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.report_creator(uuid, text, text, uuid)
  to authenticated;

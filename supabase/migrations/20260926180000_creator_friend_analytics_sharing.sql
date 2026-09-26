-- Friend analytics consent is private, directed, and server-authoritative.
-- A creator may opt in separately for each accepted friend. This migration
-- stores consent only; it does not invent analytics or expose deal data.

create table public.creator_friend_analytics_share_state (
  creator_user_id uuid not null references auth.users (id) on delete restrict,
  friend_user_id uuid not null references auth.users (id) on delete restrict,
  is_shared boolean not null,
  version integer not null check (version > 0),
  updated_at timestamptz not null default now(),
  constraint creator_friend_analytics_share_distinct_users
    check (creator_user_id <> friend_user_id),
  primary key (creator_user_id, friend_user_id)
);
create index creator_friend_analytics_share_recipient_idx
  on public.creator_friend_analytics_share_state
    (friend_user_id, creator_user_id) where is_shared;
alter table public.creator_friend_analytics_share_state enable row level security;
revoke all on public.creator_friend_analytics_share_state from public, anon, authenticated;

-- Each successful command is both the immutable consent audit and its
-- idempotency receipt. Authenticated clients cannot read it directly.
create table cosign_private.creator_friend_analytics_share_actions (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  friend_profile_id uuid not null references public.profiles (id) on delete restrict,
  friend_user_id uuid not null references auth.users (id) on delete restrict,
  requested_shared boolean not null,
  expected_version integer not null check (expected_version >= 0),
  result_shared boolean not null,
  result_version integer not null check (result_version >= 0),
  created_at timestamptz not null default now(),
  constraint creator_friend_analytics_share_action_members_distinct
    check (actor_user_id <> friend_user_id),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.creator_friend_analytics_share_actions enable row level security;
revoke all on cosign_private.creator_friend_analytics_share_actions
  from public, anon, authenticated;

-- Ending a friendship also ends both directions of analytics consent. Keep
-- the version history and audit the automatic revocation so re-friending
-- starts with analytics private again.
create function cosign_private.revoke_creator_friend_analytics_sharing_on_end()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_share public.creator_friend_analytics_share_state%rowtype;
begin
  if old.state = 'accepted' and new.state <> 'accepted' then
    for v_share in
      update public.creator_friend_analytics_share_state state set
        is_shared = false,
        version = state.version + 1,
        updated_at = pg_catalog.now()
        where state.is_shared
          and ((state.creator_user_id = old.user_low_id
                and state.friend_user_id = old.user_high_id)
            or (state.creator_user_id = old.user_high_id
                and state.friend_user_id = old.user_low_id))
        returning state.*
    loop
      insert into public.audit_events (
        actor_user_id, action, subject_type, subject_id, request_id, details
      ) values (
        v_actor, 'creator_friend_analytics_sharing_revoked',
        'creator_friend_analytics_share', new.id, pg_catalog.gen_random_uuid(),
        pg_catalog.jsonb_build_object(
          'creator_user_id', v_share.creator_user_id,
          'friend_user_id', v_share.friend_user_id,
          'version', v_share.version,
          'reason', 'friendship_ended'
        )
      );
    end loop;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.revoke_creator_friend_analytics_sharing_on_end()
  from public, anon, authenticated;

create trigger creator_friend_analytics_sharing_revoke_on_end
  after update of state on public.creator_friend_connections
  for each row execute function cosign_private.revoke_creator_friend_analytics_sharing_on_end();

create function public.get_creator_friend_analytics_sharing(p_profile_id uuid)
returns table (
  shared_by_me boolean,
  shared_with_me boolean,
  my_version integer,
  their_version integer
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_profile_id is null then
    raise exception 'invalid_creator_profile' using errcode = '22023';
  end if;

  select profile.owner_user_id into v_target
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    where profile.id = p_profile_id
      and profile.kind = 'creator'
      and profile.published_at is not null
      and profile.owner_user_id <> v_actor;
  if v_target is null then return; end if;

  if not exists (
    select 1 from public.creator_friend_connections connection
    where connection.user_low_id = pg_catalog.least(v_actor, v_target)
      and connection.user_high_id = pg_catalog.greatest(v_actor, v_target)
      and connection.state = 'accepted'
  ) or exists (
    select 1 from public.creator_friend_blocks block
    where (block.blocker_user_id = v_actor and block.blocked_user_id = v_target)
      or (block.blocker_user_id = v_target and block.blocked_user_id = v_actor)
  ) then
    return;
  end if;

  return query
    select coalesce(mine.is_shared, false),
      coalesce(theirs.is_shared, false),
      coalesce(mine.version, 0), coalesce(theirs.version, 0)
    from (select 1) singleton
    left join public.creator_friend_analytics_share_state mine
      on mine.creator_user_id = v_actor and mine.friend_user_id = v_target
    left join public.creator_friend_analytics_share_state theirs
      on theirs.creator_user_id = v_target and theirs.friend_user_id = v_actor;
end;
$$;
revoke all on function public.get_creator_friend_analytics_sharing(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_friend_analytics_sharing(uuid)
  to authenticated;

create function public.set_creator_friend_analytics_sharing(
  p_profile_id uuid,
  p_shared boolean,
  p_expected_version integer,
  p_request_id uuid
)
returns table (shared boolean, version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_connection_id uuid;
  v_current public.creator_friend_analytics_share_state%rowtype;
  v_prior cosign_private.creator_friend_analytics_share_actions%rowtype;
  v_shared boolean;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_profile_id is null or p_shared is null
      or p_expected_version is null or p_expected_version < 0
      or p_request_id is null then
    raise exception 'invalid_creator_friend_analytics_share' using errcode = '22023';
  end if;

  select profile.owner_user_id into v_target
    from public.profiles profile
    join public.creator_accounts account
      on account.user_id = profile.owner_user_id
        and account.onboarding_state = 'complete'
    where profile.id = p_profile_id
      and profile.kind = 'creator'
      and profile.published_at is not null
      and profile.owner_user_id <> v_actor;
  if v_target is null then
    raise exception 'creator_friend_analytics_share_unavailable' using errcode = '42501';
  end if;

  -- Serialize consent changes with friend removal, block, and another share
  -- action for the same pair.
  select connection.id into v_connection_id
    from public.creator_friend_connections connection
    where connection.user_low_id = pg_catalog.least(v_actor, v_target)
      and connection.user_high_id = pg_catalog.greatest(v_actor, v_target)
      and connection.state = 'accepted'
    for update;
  if v_connection_id is null or exists (
    select 1 from public.creator_friend_blocks block
    where (block.blocker_user_id = v_actor and block.blocked_user_id = v_target)
      or (block.blocker_user_id = v_target and block.blocked_user_id = v_actor)
  ) then
    raise exception 'creator_friend_analytics_share_unavailable' using errcode = '42501';
  end if;

  select * into v_current from public.creator_friend_analytics_share_state state
    where state.creator_user_id = v_actor and state.friend_user_id = v_target
    for update;
  v_shared := coalesce(v_current.is_shared, false);
  v_version := coalesce(v_current.version, 0);

  select * into v_prior from cosign_private.creator_friend_analytics_share_actions action
    where action.actor_user_id = v_actor and action.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.friend_profile_id <> p_profile_id
        or v_prior.friend_user_id <> v_target
        or v_prior.requested_shared <> p_shared
        or v_prior.expected_version <> p_expected_version then
      raise exception 'creator_friend_analytics_share_request_conflict' using errcode = '23505';
    end if;
    if v_version <> v_prior.result_version or v_shared <> v_prior.result_shared then
      raise exception 'creator_friend_analytics_share_state_conflict' using errcode = 'P0001';
    end if;
    return query select v_shared, v_version;
    return;
  end if;

  if v_version <> p_expected_version then
    raise exception 'creator_friend_analytics_share_state_conflict' using errcode = 'P0001';
  end if;

  if p_shared <> v_shared then
    if v_current.creator_user_id is null then
      insert into public.creator_friend_analytics_share_state (
        creator_user_id, friend_user_id, is_shared, version, updated_at
      ) values (v_actor, v_target, p_shared, 1, pg_catalog.now())
      returning * into v_current;
    else
      update public.creator_friend_analytics_share_state state set
        is_shared = p_shared,
        version = state.version + 1,
        updated_at = pg_catalog.now()
        where state.creator_user_id = v_actor and state.friend_user_id = v_target
        returning * into v_current;
    end if;
    v_shared := v_current.is_shared;
    v_version := v_current.version;
  end if;

  insert into cosign_private.creator_friend_analytics_share_actions (
    actor_user_id, request_id, friend_profile_id, friend_user_id,
    requested_shared, expected_version, result_shared, result_version
  ) values (
    v_actor, p_request_id, p_profile_id, v_target,
    p_shared, p_expected_version, v_shared, v_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_friend_analytics_sharing_updated',
    'creator_friend_analytics_share', v_connection_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'friend_profile_id', p_profile_id,
      'shared', v_shared,
      'version', v_version
    )
  );
  return query select v_shared, v_version;
end;
$$;
revoke all on function public.set_creator_friend_analytics_sharing(uuid, boolean, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.set_creator_friend_analytics_sharing(uuid, boolean, integer, uuid)
  to authenticated;

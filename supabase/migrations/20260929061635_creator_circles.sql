-- Creator Circles: rank-gated directory, invitations, membership, and chat.
-- Access thresholds use private founder-owned rank milestones; access stays
-- unavailable until positive milestones are configured. No public tables are
-- directly readable or writable. Every operation uses creator-scoped RPCs.
-- Pending circle invitations are delivered in-app; push is not configured.
-- Reports enter the existing staff-reviewed Creator safety queue.
-- Test: creator_circles.sql covers gates, privacy, retries, safety, and roles.

grant usage on schema cosign_private to service_role;

create table public.creator_circles (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users (id) on delete restrict,
  name text not null check (name = pg_catalog.btrim(name)
    and pg_catalog.char_length(name) between 3 and 48 and name !~ '[[:cntrl:]]'),
  focus text not null check (focus in ('shop', 'ugc', 'meta', 'all', 'other')),
  other_focus text,
  purpose text not null check (purpose = pg_catalog.btrim(purpose)
    and pg_catalog.char_length(purpose) between 1 and 240
    and purpose !~ '[[:cntrl:]]'),
  visibility text not null check (visibility in ('public', 'private')),
  invite_policy text not null default 'managers_only'
    check (invite_policy in ('managers_only', 'members')),
  state text not null default 'active' check (state in ('active', 'closed')),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint creator_circle_other_focus_check check (
    (focus = 'other' and other_focus is not null
      and other_focus = pg_catalog.btrim(other_focus)
      and pg_catalog.char_length(other_focus) between 2 and 60
      and other_focus !~ '[[:cntrl:]]')
    or (focus <> 'other' and other_focus is null)
  )
);
create index creator_circles_directory_idx
  on public.creator_circles (created_at desc, id desc)
  where visibility = 'public' and state = 'active';
alter table public.creator_circles enable row level security;
revoke all on public.creator_circles from public, anon, authenticated;
create trigger creator_circles_updated_at before update on public.creator_circles
  for each row execute function cosign_private.set_updated_at();

create table public.creator_circle_memberships (
  circle_id uuid not null references public.creator_circles (id) on delete restrict,
  user_id uuid not null references auth.users (id) on delete restrict,
  role text not null default 'member' check (role in ('owner', 'moderator', 'member')),
  state text not null default 'member'
    check (state in ('invited', 'member', 'left', 'removed', 'blocked')),
  version integer not null default 1 check (version > 0),
  joined_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (circle_id, user_id),
  constraint creator_circle_owner_is_member check (role <> 'owner' or state = 'member'),
  constraint creator_circle_invited_is_member_role check (state <> 'invited' or role = 'member')
);
create index creator_circle_memberships_user_idx
  on public.creator_circle_memberships (user_id, state, updated_at desc);
create index creator_circle_memberships_members_idx
  on public.creator_circle_memberships (circle_id, state, role, joined_at);
alter table public.creator_circle_memberships enable row level security;
revoke all on public.creator_circle_memberships from public, anon, authenticated;
create trigger creator_circle_memberships_updated_at before update on public.creator_circle_memberships
  for each row execute function cosign_private.set_updated_at();

create table public.creator_circle_channels (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.creator_circles (id) on delete restrict,
  name text not null check (name = pg_catalog.btrim(name)
    and pg_catalog.char_length(name) between 2 and 32 and name !~ '[[:cntrl:]]'),
  kind text not null check (kind in ('main', 'announcements', 'custom')),
  state text not null default 'active' check (state in ('active', 'archived')),
  created_by_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (id, circle_id),
  constraint creator_circle_channel_system_names check (
    (kind = 'main' and name = 'Main chat')
    or (kind = 'announcements' and name = 'Announcements')
    or (kind = 'custom' and name not in ('Main chat', 'Announcements'))
  )
);
create unique index creator_circle_channel_kind_unique
  on public.creator_circle_channels (circle_id, kind) where kind in ('main', 'announcements');
create unique index creator_circle_channel_name_unique
  on public.creator_circle_channels (circle_id, pg_catalog.lower(name));
alter table public.creator_circle_channels enable row level security;
revoke all on public.creator_circle_channels from public, anon, authenticated;

create table public.creator_circle_messages (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null,
  channel_id uuid not null,
  sender_user_id uuid not null references auth.users (id) on delete restrict,
  body text not null check (body = pg_catalog.btrim(body)
    and pg_catalog.char_length(body) between 1 and 1200 and body !~ '[[:cntrl:]]'),
  sent_at timestamptz not null default now(),
  version integer not null default 1 check (version > 0),
  redacted_at timestamptz,
  redacted_by_user_id uuid references auth.users (id) on delete restrict,
  redaction_reason text,
  foreign key (channel_id, circle_id)
    references public.creator_circle_channels (id, circle_id) on delete restrict,
  constraint creator_circle_message_redaction_check check (
    (redacted_at is null and redacted_by_user_id is null and redaction_reason is null)
    or (redacted_at is not null and redacted_by_user_id is not null
      and redaction_reason is not null)
  )
);
create index creator_circle_messages_page_idx
  on public.creator_circle_messages (circle_id, channel_id, sent_at desc, id desc);
alter table public.creator_circle_messages enable row level security;
revoke all on public.creator_circle_messages from public, anon, authenticated;

create table cosign_private.creator_circle_invitations (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.creator_circles (id) on delete restrict,
  invited_user_id uuid not null references auth.users (id) on delete restrict,
  invited_by_user_id uuid not null references auth.users (id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'withdrawn')),
  request_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (invited_by_user_id, request_id)
);
create unique index creator_circle_one_pending_invite_idx
  on cosign_private.creator_circle_invitations (circle_id, invited_user_id)
  where status = 'pending';
create index creator_circle_invites_recipient_idx
  on cosign_private.creator_circle_invitations (invited_user_id, created_at desc, id desc)
  where status = 'pending';
alter table cosign_private.creator_circle_invitations enable row level security;
revoke all on cosign_private.creator_circle_invitations from public, anon, authenticated;
create trigger creator_circle_invitations_updated_at
  before update on cosign_private.creator_circle_invitations
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.creator_circle_command_receipts (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in (
    'create', 'join', 'invite', 'respond_invite', 'leave', 'transfer_owner', 'moderator',
    'remove_member', 'close', 'create_channel', 'archive_channel', 'send_message',
    'redact_message', 'report'
  )),
  payload jsonb not null check (pg_catalog.jsonb_typeof(payload) = 'object'),
  result jsonb not null check (pg_catalog.jsonb_typeof(result) = 'object'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.creator_circle_command_receipts enable row level security;
revoke all on cosign_private.creator_circle_command_receipts from public, anon, authenticated;

create table cosign_private.creator_circle_rate_windows (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  action text not null check (action in ('create', 'join', 'invite', 'message', 'report')),
  period text not null check (period in ('hour', 'day')),
  window_started_at timestamptz not null,
  attempt_count integer not null check (attempt_count > 0),
  primary key (actor_user_id, action, period, window_started_at)
);
alter table cosign_private.creator_circle_rate_windows enable row level security;
revoke all on cosign_private.creator_circle_rate_windows from public, anon, authenticated;

create table cosign_private.creator_circle_membership_events (
  event_id bigint generated always as identity primary key,
  circle_id uuid not null references public.creator_circles (id) on delete restrict,
  actor_user_id uuid references auth.users (id) on delete set null,
  target_user_id uuid references auth.users (id) on delete set null,
  request_id uuid,
  action text not null check (action in (
    'created', 'joined', 'invited', 'accepted_invite', 'declined_invite',
    'left', 'removed', 'ownership_transferred', 'closed', 'channel_created',
    'channel_archived', 'message_redacted', 'reported', 'moderator_promoted',
    'moderator_demoted'
  )),
  details jsonb not null default '{}'::jsonb
    check (pg_catalog.jsonb_typeof(details) = 'object'),
  occurred_at timestamptz not null default now()
);
create index creator_circle_membership_events_circle_idx
  on cosign_private.creator_circle_membership_events (circle_id, occurred_at desc);
alter table cosign_private.creator_circle_membership_events enable row level security;
revoke all on cosign_private.creator_circle_membership_events from public, anon, authenticated;
create function cosign_private.reject_creator_circle_history_mutation()
returns trigger language plpgsql security definer set search_path = ''
as $$ begin
  raise exception 'creator_circle_history_is_immutable' using errcode = '55000';
end; $$;
revoke all on function cosign_private.reject_creator_circle_history_mutation()
  from public, anon, authenticated;
create trigger creator_circle_command_receipts_immutable
  before update or delete on cosign_private.creator_circle_command_receipts
  for each row execute function cosign_private.reject_creator_circle_history_mutation();
create trigger creator_circle_membership_events_immutable
  before update or delete on cosign_private.creator_circle_membership_events
  for each row execute function cosign_private.reject_creator_circle_history_mutation();

create function cosign_private.creator_circle_progress(p_actor uuid)
returns table (milestones_completed integer, milestones_total integer, credits_balance bigint)
language sql stable security definer set search_path = ''
as $$
  with balance as (
    select coalesce(sum(entry.amount), 0)::bigint as amount
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state from cosign_private.creator_credit_ledger_events event
      where event.entry_id = entry.entry_id
      order by event.event_id desc limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = p_actor
  )
  select (select count(*)::integer
      from cosign_private.creator_rank_milestones milestone cross join balance
      where milestone.active and milestone.credits_required > 0
        and milestone.credits_required <= balance.amount),
    (select count(*)::integer from cosign_private.creator_rank_milestones milestone
      where milestone.active and milestone.credits_required > 0),
    balance.amount
  from balance;
$$;
revoke all on function cosign_private.creator_circle_progress(uuid) from public, anon, authenticated;

create function cosign_private.creator_circle_check_receipt(
  p_actor uuid, p_request_id uuid, p_operation text, p_payload jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_receipt cosign_private.creator_circle_command_receipts%rowtype;
begin
  select * into v_receipt from cosign_private.creator_circle_command_receipts receipt
    where receipt.actor_user_id = p_actor and receipt.request_id = p_request_id;
  if not found then return null; end if;
  if v_receipt.operation <> p_operation or v_receipt.payload <> p_payload then
    raise exception 'circle_request_id_conflict' using errcode = '23505';
  end if;
  return v_receipt.result;
end;
$$;
revoke all on function cosign_private.creator_circle_check_receipt(uuid, uuid, text, jsonb)
  from public, anon, authenticated;

create function cosign_private.creator_circle_save_receipt(
  p_actor uuid, p_request_id uuid, p_operation text, p_payload jsonb, p_result jsonb
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  insert into cosign_private.creator_circle_command_receipts (
    actor_user_id, request_id, operation, payload, result
  ) values (p_actor, p_request_id, p_operation, p_payload, p_result);
end;
$$;
revoke all on function cosign_private.creator_circle_save_receipt(uuid, uuid, text, jsonb, jsonb)
  from public, anon, authenticated;

create function cosign_private.creator_circle_consume_limit(
  p_actor uuid, p_action text, p_period text, p_limit integer
)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_window timestamptz; v_count integer;
begin
  if p_period not in ('hour', 'day') or p_limit < 1 then
    raise exception 'invalid_circle_rate_limit' using errcode = '22023';
  end if;
  v_window := pg_catalog.date_trunc(p_period, now());
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_actor::text || ':circle-rate:' || p_action || ':' || p_period || ':' || v_window::text, 0
  ));
  insert into cosign_private.creator_circle_rate_windows as rate_window (
    actor_user_id, action, period, window_started_at, attempt_count
  ) values (p_actor, p_action, p_period, v_window, 1)
  on conflict (actor_user_id, action, period, window_started_at)
  do update set attempt_count = rate_window.attempt_count + 1
    where rate_window.attempt_count < p_limit
  returning attempt_count into v_count;
  if not found then
    raise exception 'creator_circle_rate_limited' using errcode = '54000';
  end if;
end;
$$;
revoke all on function cosign_private.creator_circle_consume_limit(uuid, text, text, integer)
  from public, anon, authenticated;

create function public.get_my_creator_circle_access()
returns table (
  milestones_completed integer,
  milestones_total integer,
  join_unlocked boolean,
  create_unlocked boolean,
  configuration_available boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_progress record;
begin
  perform cosign_private.require_complete_creator(v_actor);
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  milestones_completed := v_progress.milestones_completed;
  milestones_total := v_progress.milestones_total;
  configuration_available := milestones_total > 0;
  join_unlocked := milestones_total > 0
    and milestones_completed * 4 >= milestones_total;
  create_unlocked := milestones_total > 0
    and milestones_completed * 2 >= milestones_total;
  return next;
end;
$$;
revoke all on function public.get_my_creator_circle_access() from public, anon, authenticated;
grant execute on function public.get_my_creator_circle_access() to authenticated;

create function public.list_my_creator_circles(p_limit integer default 50)
returns table (
  circle_id uuid, name text, focus text, other_focus text, purpose text,
  visibility text, invite_policy text, member_count integer,
  my_state text, my_role text, can_join boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_progress record;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_creator_circle_page' using errcode = '22023';
  end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  return query
    select circle.id, circle.name, circle.focus, circle.other_focus,
      circle.purpose, circle.visibility, circle.invite_policy,
      (select count(*)::integer from public.creator_circle_memberships count_member
        where count_member.circle_id = circle.id and count_member.state = 'member'),
      case when membership.state = 'member' then membership.state
        when membership.state = 'invited' and invitation.id is not null then membership.state
        else null end,
      case when membership.state = 'member' then membership.role else null end,
      circle.visibility = 'public'
        and v_progress.milestones_total > 0
        and v_progress.milestones_completed * 4 >= v_progress.milestones_total
        and (select count(*) from public.creator_circle_memberships available_member
          where available_member.circle_id = circle.id and available_member.state = 'member') < 500
        and not exists (select 1 from public.creator_circle_memberships other_member
          join public.creator_friend_blocks block
            on (block.blocker_user_id = v_actor and block.blocked_user_id = other_member.user_id)
            or (block.blocked_user_id = v_actor and block.blocker_user_id = other_member.user_id)
          where other_member.circle_id = circle.id and other_member.state = 'member')
        and (membership.state is null or membership.state = 'left')
    from public.creator_circles circle
    left join public.creator_circle_memberships membership
      on membership.circle_id = circle.id and membership.user_id = v_actor
    left join cosign_private.creator_circle_invitations invitation
      on invitation.circle_id = circle.id and invitation.invited_user_id = v_actor
        and invitation.status = 'pending'
        and not exists (select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id = v_actor
              and block.blocked_user_id = invitation.invited_by_user_id)
             or (block.blocked_user_id = v_actor
              and block.blocker_user_id = invitation.invited_by_user_id))
    where circle.state = 'active'
      and (circle.visibility = 'public' or membership.state = 'member'
        or (membership.state = 'invited' and invitation.id is not null))
    order by circle.created_at desc, circle.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_creator_circles(integer) from public, anon, authenticated;
grant execute on function public.list_my_creator_circles(integer) to authenticated;

create function public.list_my_creator_circle_invitations()
returns table (
  invitation_id uuid, circle_id uuid, circle_name text, focus text,
  purpose text, inviter_handle text, created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  return query
    select invitation.id, circle.id, circle.name, circle.focus, circle.purpose,
      profile.handle, invitation.created_at
    from cosign_private.creator_circle_invitations invitation
    join public.creator_circles circle on circle.id = invitation.circle_id
    join public.profiles profile on profile.owner_user_id = invitation.invited_by_user_id
      and profile.kind = 'creator'
    where invitation.invited_user_id = v_actor and invitation.status = 'pending'
      and circle.state = 'active'
      and not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = invitation.invited_by_user_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = invitation.invited_by_user_id))
    order by invitation.created_at desc, invitation.id desc
    limit 50;
end;
$$;
revoke all on function public.list_my_creator_circle_invitations() from public, anon, authenticated;
grant execute on function public.list_my_creator_circle_invitations() to authenticated;

create function public.create_creator_circle(
  p_name text, p_focus text, p_other_focus text, p_purpose text,
  p_visibility text, p_invite_policy text, p_request_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
  v_circle uuid;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_request_id is null or p_name is null or p_focus is null or p_purpose is null
      or p_visibility is null or p_visibility not in ('public', 'private')
      or p_invite_policy is null or p_invite_policy not in ('managers_only', 'members')
      or p_focus not in ('shop', 'ugc', 'meta', 'all', 'other')
      or p_name <> pg_catalog.btrim(p_name)
      or pg_catalog.char_length(p_name) not between 3 and 48
      or p_name ~ '[[:cntrl:]]'
      or p_purpose <> pg_catalog.btrim(p_purpose)
      or pg_catalog.char_length(p_purpose) not between 1 and 240
      or p_purpose ~ '[[:cntrl:]]'
      or (p_focus = 'other' and (p_other_focus is null
        or p_other_focus <> pg_catalog.btrim(p_other_focus)
        or pg_catalog.char_length(p_other_focus) not between 2 and 60
        or p_other_focus ~ '[[:cntrl:]]'))
      or (p_focus <> 'other' and p_other_focus is not null) then
    raise exception 'invalid_creator_circle' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'name', p_name, 'focus', p_focus, 'other_focus', p_other_focus,
    'purpose', p_purpose, 'visibility', p_visibility, 'invite_policy', p_invite_policy);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'create', v_payload);
  if v_prior is not null then return (v_prior ->> 'circle_id')::uuid; end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  if v_progress.milestones_total = 0 then
    raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
  end if;
  if v_progress.milestones_completed * 2 < v_progress.milestones_total then
    raise exception 'creator_circle_creation_locked' using errcode = '42501';
  end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'create', 'day', 3);
  insert into public.creator_circles (
    owner_user_id, name, focus, other_focus, purpose, visibility, invite_policy
  ) values (v_actor, p_name, p_focus, p_other_focus, p_purpose, p_visibility, p_invite_policy)
  returning id into v_circle;
  insert into public.creator_circle_memberships (circle_id, user_id, role, state, joined_at)
    values (v_circle, v_actor, 'owner', 'member', now());
  insert into public.creator_circle_channels (circle_id, name, kind, created_by_user_id)
    values (v_circle, 'Main chat', 'main', v_actor),
      (v_circle, 'Announcements', 'announcements', v_actor);
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action, details
  ) values (v_circle, v_actor, v_actor, p_request_id, 'created',
    pg_catalog.jsonb_build_object('visibility', p_visibility, 'focus', p_focus));
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_created', 'creator_circle', v_circle, p_request_id,
    pg_catalog.jsonb_build_object('visibility', p_visibility, 'focus', p_focus));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'create', v_payload,
    pg_catalog.jsonb_build_object('circle_id', v_circle));
  return v_circle;
end;
$$;
revoke all on function public.create_creator_circle(text, text, text, text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.create_creator_circle(text, text, text, text, text, text, uuid)
  to authenticated;

create function public.join_creator_circle(p_circle_id uuid, p_request_id uuid)
returns table (circle_id uuid, membership_state text, membership_version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_join' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'join', v_payload);
  if v_prior is not null then
    circle_id := (v_prior ->> 'circle_id')::uuid;
    membership_state := v_prior ->> 'state';
    membership_version := (v_prior ->> 'version')::integer;
    return next; return;
  end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' or v_circle.visibility <> 'public' then
    raise exception 'creator_circle_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor for update;
  if v_membership.state = 'member' then
    circle_id := p_circle_id; membership_state := 'member';
    membership_version := v_membership.version;
    perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'join', v_payload,
      pg_catalog.jsonb_build_object('circle_id', circle_id, 'state', membership_state,
        'version', membership_version));
    return next; return;
  end if;
  if v_membership.state in ('invited', 'removed', 'blocked') then
    raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
  end if;
  select * into v_progress from cosign_private.creator_circle_progress(v_actor);
  if v_progress.milestones_total = 0 then
    raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
  end if;
  if v_progress.milestones_completed * 4 < v_progress.milestones_total then
    raise exception 'creator_circle_join_locked' using errcode = '42501';
  end if;
  if (select count(*) from public.creator_circle_memberships membership
      where membership.circle_id = p_circle_id and membership.state = 'member') >= 500 then
    raise exception 'creator_circle_full' using errcode = '54000';
  end if;
  if exists (
    select 1 from public.creator_circle_memberships member
    join public.creator_friend_blocks block
      on (block.blocker_user_id = v_actor and block.blocked_user_id = member.user_id)
      or (block.blocked_user_id = v_actor and block.blocker_user_id = member.user_id)
    where member.circle_id = p_circle_id and member.state = 'member'
  ) then
    raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
  end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'join', 'day', 10);
  insert into public.creator_circle_memberships as current_membership
    (circle_id, user_id, role, state, version, joined_at)
    values (p_circle_id, v_actor, 'member', 'member', 1, now())
  on conflict on constraint creator_circle_memberships_pkey do update set
    role = 'member', state = 'member',
    version = current_membership.version + 1, joined_at = now();
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_actor, p_request_id, 'joined');
  circle_id := p_circle_id; membership_state := v_membership.state;
  membership_version := v_membership.version;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'join', v_payload,
    pg_catalog.jsonb_build_object('circle_id', circle_id, 'state', membership_state,
      'version', membership_version));
  return next;
end;
$$;
revoke all on function public.join_creator_circle(uuid, uuid) from public, anon, authenticated;
grant execute on function public.join_creator_circle(uuid, uuid) to authenticated;

create function public.invite_creator_to_circle(
  p_circle_id uuid, p_target_profile_id uuid, p_request_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_invitation uuid;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_invitation' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    join public.creator_accounts account on account.profile_id = profile.id
      and account.onboarding_state = 'complete'
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'target_user_id', v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'invite', v_payload);
  if v_prior is not null then return (v_prior ->> 'invitation_id')::uuid; end if;

  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member' for update;
  if not found or (v_membership.role not in ('owner', 'moderator')
      and v_circle.invite_policy <> 'members') then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.creator_friend_connections connection
    where connection.state = 'accepted'
      and connection.user_low_id = least(v_actor, v_target)
      and connection.user_high_id = greatest(v_actor, v_target)
  ) or exists (
    select 1 from public.creator_friend_blocks block
    where (block.blocker_user_id = v_actor and block.blocked_user_id = v_target)
       or (block.blocker_user_id = v_target and block.blocked_user_id = v_actor)
  ) then
    raise exception 'creator_circle_invitation_requires_unblocked_friend'
      using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_target for update;
  if v_membership.state = 'member' or v_membership.state = 'invited' then
    raise exception 'creator_circle_invitation_already_exists' using errcode = '23505';
  end if;
  if exists (select 1 from cosign_private.creator_circle_invitations invitation
      where invitation.circle_id = p_circle_id and invitation.invited_user_id = v_target
        and invitation.status = 'pending') then
    raise exception 'creator_circle_invitation_already_exists' using errcode = '23505';
  end if;

  perform cosign_private.creator_circle_consume_limit(v_actor, 'invite', 'day', 8);
  insert into cosign_private.creator_circle_invitations (
    circle_id, invited_user_id, invited_by_user_id, request_id
  ) values (p_circle_id, v_target, v_actor, p_request_id)
  returning id into v_invitation;
  insert into public.creator_circle_memberships as current_membership (
    circle_id, user_id, role, state, version, joined_at
  ) values (p_circle_id, v_target, 'member', 'invited', 1, null)
  on conflict (circle_id, user_id) do update set
    role = 'member', state = 'invited',
    version = current_membership.version + 1, joined_at = null;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_target, p_request_id, 'invited');
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_invited', 'creator_circle', p_circle_id, p_request_id,
    pg_catalog.jsonb_build_object('recipient_user_id', v_target));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'invite', v_payload,
    pg_catalog.jsonb_build_object('invitation_id', v_invitation));
  return v_invitation;
end;
$$;
revoke all on function public.invite_creator_to_circle(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.invite_creator_to_circle(uuid, uuid, uuid) to authenticated;

create function public.respond_to_creator_circle_invitation(
  p_invitation_id uuid, p_action text, p_request_id uuid
)
returns table (circle_id uuid, membership_state text, membership_version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_invitation cosign_private.creator_circle_invitations%rowtype;
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_progress record;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_invitation_id is null or p_request_id is null or p_action is null
      or p_action not in ('accept', 'decline') then
    raise exception 'invalid_creator_circle_invitation_response' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('invitation_id', p_invitation_id, 'action', p_action);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'respond_invite', v_payload);
  if v_prior is not null then
    circle_id := (v_prior ->> 'circle_id')::uuid;
    membership_state := v_prior ->> 'state';
    membership_version := (v_prior ->> 'version')::integer;
    return next; return;
  end if;
  select * into v_invitation from cosign_private.creator_circle_invitations invitation
    where invitation.id = p_invitation_id and invitation.invited_user_id = v_actor;
  if not found or v_invitation.status <> 'pending' then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = v_invitation.circle_id for update;
  if not found or v_circle.state <> 'active' then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  select * into v_invitation from cosign_private.creator_circle_invitations invitation
    where invitation.id = p_invitation_id and invitation.invited_user_id = v_actor
    for update;
  if not found or v_invitation.status <> 'pending' then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  if p_action = 'accept' and exists (
      select 1 from public.creator_friend_blocks block
      where (block.blocker_user_id = v_actor
          and block.blocked_user_id = v_invitation.invited_by_user_id)
         or (block.blocked_user_id = v_actor
          and block.blocker_user_id = v_invitation.invited_by_user_id)
  ) then
    raise exception 'creator_circle_invitation_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = v_circle.id and membership.user_id = v_actor for update;
  if not found or v_membership.state <> 'invited' then
    raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
  end if;
  if p_action = 'accept' then
    select * into v_progress from cosign_private.creator_circle_progress(v_actor);
    if v_progress.milestones_total = 0 then
      raise exception 'creator_circle_rank_configuration_unavailable' using errcode = '55000';
    end if;
    if v_progress.milestones_completed * 4 < v_progress.milestones_total then
      raise exception 'creator_circle_join_locked' using errcode = '42501';
    end if;
    if (select count(*) from public.creator_circle_memberships member
        where member.circle_id = v_circle.id and member.state = 'member') >= 500
        or exists (select 1 from public.creator_circle_memberships member
          join public.creator_friend_blocks block
            on (block.blocker_user_id = v_actor and block.blocked_user_id = member.user_id)
            or (block.blocked_user_id = v_actor and block.blocker_user_id = member.user_id)
          where member.circle_id = v_circle.id and member.state = 'member') then
      raise exception 'creator_circle_membership_unavailable' using errcode = '42501';
    end if;
    perform cosign_private.creator_circle_consume_limit(v_actor, 'join', 'day', 10);
    update cosign_private.creator_circle_invitations invitation
      set status = 'accepted'
      where invitation.id = p_invitation_id;
    update public.creator_circle_memberships membership set
      state = 'member', role = 'member', version = membership.version + 1, joined_at = now()
      where membership.circle_id = v_circle.id and membership.user_id = v_actor;
    membership_state := 'member';
  else
    update cosign_private.creator_circle_invitations invitation
      set status = 'declined'
      where invitation.id = p_invitation_id;
    update public.creator_circle_memberships membership set
      state = 'left', version = membership.version + 1
      where membership.circle_id = v_circle.id and membership.user_id = v_actor;
    membership_state := 'left';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = v_circle.id and membership.user_id = v_actor;
  circle_id := v_circle.id; membership_version := v_membership.version;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (circle_id, v_actor, v_actor, p_request_id,
    case when p_action = 'accept' then 'accepted_invite' else 'declined_invite' end);
  perform cosign_private.creator_circle_save_receipt(
    v_actor, p_request_id, 'respond_invite', v_payload,
    pg_catalog.jsonb_build_object('circle_id', circle_id, 'state', membership_state,
      'version', membership_version));
  return next;
end;
$$;
revoke all on function public.respond_to_creator_circle_invitation(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.respond_to_creator_circle_invitation(uuid, text, uuid)
  to authenticated;

create function public.leave_creator_circle(p_circle_id uuid, p_request_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_version integer;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_leave' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'leave', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
    for update;
  if not found or v_membership.state <> 'member' or v_membership.role = 'owner' then
    raise exception 'creator_circle_leave_unavailable' using errcode = '42501';
  end if;
  update public.creator_circle_memberships membership set
    state = 'left', role = 'member', version = membership.version + 1
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
    returning version into v_version;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_actor, p_request_id, 'left');
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'leave', v_payload,
    pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.leave_creator_circle(uuid, uuid) from public, anon, authenticated;
grant execute on function public.leave_creator_circle(uuid, uuid) to authenticated;

create function public.transfer_creator_circle_ownership(
  p_circle_id uuid, p_target_profile_id uuid, p_request_id uuid
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_circle public.creator_circles%rowtype;
  v_target_membership public.creator_circle_memberships%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_transfer' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    join public.creator_accounts account on account.profile_id = profile.id
      and account.onboarding_state = 'complete'
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_transfer_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'circle_id', p_circle_id, 'target_user_id', v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'transfer_owner', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' or v_circle.owner_user_id <> v_actor then
    raise exception 'creator_circle_transfer_unavailable' using errcode = '42501';
  end if;
  select * into v_target_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_target
      and membership.state = 'member' for update;
  if not found or v_target_membership.role = 'owner' then
    raise exception 'creator_circle_transfer_target_unavailable' using errcode = '42501';
  end if;
  update public.creator_circle_memberships membership set
    role = 'member', version = membership.version + 1
    where membership.circle_id = p_circle_id and membership.user_id = v_actor;
  update public.creator_circle_memberships membership set
    role = 'owner', version = membership.version + 1
    where membership.circle_id = p_circle_id and membership.user_id = v_target;
  update public.creator_circles circle set
    owner_user_id = v_target, version = circle.version + 1
    where circle.id = p_circle_id returning version into v_version;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_target, p_request_id, 'ownership_transferred');
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_ownership_transferred', 'creator_circle',
    p_circle_id, p_request_id, pg_catalog.jsonb_build_object('new_owner_user_id', v_target));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'transfer_owner',
    v_payload, pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.transfer_creator_circle_ownership(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.transfer_creator_circle_ownership(uuid, uuid, uuid)
  to authenticated;

create function public.set_creator_circle_moderator(
  p_circle_id uuid, p_target_profile_id uuid, p_make_moderator boolean, p_request_id uuid
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_circle public.creator_circles%rowtype;
  v_target_membership public.creator_circle_memberships%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_target_profile_id is null
      or p_make_moderator is null or p_request_id is null then
    raise exception 'invalid_creator_circle_moderator_change' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_moderator_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id,
    'target_user_id', v_target, 'make_moderator', p_make_moderator);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'moderator', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.owner_user_id <> v_actor or v_circle.state <> 'active' then
    raise exception 'creator_circle_moderator_unavailable' using errcode = '42501';
  end if;
  select * into v_target_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_target
      and membership.state = 'member' for update;
  if not found or v_target_membership.role = 'owner'
      or (p_make_moderator and v_target_membership.role = 'moderator')
      or (not p_make_moderator and v_target_membership.role = 'member') then
    raise exception 'creator_circle_moderator_unavailable' using errcode = '42501';
  end if;
  update public.creator_circle_memberships membership set
    role = case when p_make_moderator then 'moderator' else 'member' end,
    version = membership.version + 1
    where membership.circle_id = p_circle_id and membership.user_id = v_target
    returning version into v_version;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_target, p_request_id,
    case when p_make_moderator then 'moderator_promoted' else 'moderator_demoted' end);
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'moderator',
    v_payload, pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.set_creator_circle_moderator(uuid, uuid, boolean, uuid)
  from public, anon, authenticated;
grant execute on function public.set_creator_circle_moderator(uuid, uuid, boolean, uuid)
  to authenticated;

create function public.remove_creator_circle_member(
  p_circle_id uuid, p_target_profile_id uuid, p_request_id uuid
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_circle public.creator_circles%rowtype;
  v_actor_membership public.creator_circle_memberships%rowtype;
  v_target_membership public.creator_circle_memberships%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_target_profile_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_member_removal' using errcode = '22023';
  end if;
  select profile.owner_user_id into v_target from public.profiles profile
    where profile.id = p_target_profile_id and profile.kind = 'creator';
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_member_removal_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'target_user_id', v_target);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'remove_member', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' then
    raise exception 'creator_circle_member_removal_unavailable' using errcode = '42501';
  end if;
  select * into v_actor_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member' for update;
  if not found or v_actor_membership.role not in ('owner', 'moderator') then
    raise exception 'creator_circle_member_removal_unavailable' using errcode = '42501';
  end if;
  select * into v_target_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_target
      and membership.state = 'member' for update;
  if not found or v_target_membership.role = 'owner'
      or (v_actor_membership.role = 'moderator' and v_target_membership.role = 'moderator') then
    raise exception 'creator_circle_member_removal_unavailable' using errcode = '42501';
  end if;
  update public.creator_circle_memberships membership set
    state = 'removed', role = 'member', version = membership.version + 1
    where membership.circle_id = p_circle_id and membership.user_id = v_target
    returning version into v_version;
  update cosign_private.creator_circle_invitations invitation set status = 'withdrawn'
    where invitation.circle_id = p_circle_id and invitation.invited_user_id = v_target
      and invitation.status = 'pending';
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action
  ) values (p_circle_id, v_actor, v_target, p_request_id, 'removed');
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_member_removed', 'creator_circle',
    p_circle_id, p_request_id, '{}'::jsonb);
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'remove_member',
    v_payload, pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.remove_creator_circle_member(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.remove_creator_circle_member(uuid, uuid, uuid)
  to authenticated;

create function public.close_creator_circle(p_circle_id uuid, p_request_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_close' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'close', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.owner_user_id <> v_actor then
    raise exception 'creator_circle_close_unavailable' using errcode = '42501';
  end if;
  if v_circle.state = 'closed' then v_version := v_circle.version;
  else
    update public.creator_circles circle set state = 'closed', version = circle.version + 1
      where circle.id = p_circle_id returning version into v_version;
    insert into cosign_private.creator_circle_membership_events (
      circle_id, actor_user_id, target_user_id, request_id, action
    ) values (p_circle_id, v_actor, v_actor, p_request_id, 'closed');
  end if;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'close', v_payload,
    pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.close_creator_circle(uuid, uuid) from public, anon, authenticated;
grant execute on function public.close_creator_circle(uuid, uuid) to authenticated;

create function public.get_creator_circle_room(p_circle_id uuid)
returns table (
  circle_id uuid, name text, focus text, other_focus text, purpose text,
  visibility text, invite_policy text, state text, owner_profile_id uuid,
  owner_handle text, owner_display_name text, member_count integer
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or not exists (
    select 1 from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member'
  ) then
    raise exception 'creator_circle_unavailable' using errcode = '42501';
  end if;
  return query
    select circle.id, circle.name, circle.focus, circle.other_focus, circle.purpose,
      circle.visibility, circle.invite_policy, circle.state, owner_profile.id,
      owner_profile.handle, owner_profile.display_name,
      (select count(*)::integer from public.creator_circle_memberships member
        where member.circle_id = circle.id and member.state = 'member')
    from public.creator_circles circle
    join public.profiles owner_profile on owner_profile.owner_user_id = circle.owner_user_id
      and owner_profile.kind = 'creator'
    where circle.id = p_circle_id;
end;
$$;
revoke all on function public.get_creator_circle_room(uuid) from public, anon, authenticated;
grant execute on function public.get_creator_circle_room(uuid) to authenticated;

create function public.list_creator_circle_members(p_circle_id uuid, p_limit integer default 500)
returns table (
  profile_id uuid, handle text, display_name text, avatar_path text,
  role text, joined_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_limit is null or p_limit < 1 or p_limit > 500
      or not exists (select 1 from public.creator_circle_memberships membership
        where membership.circle_id = p_circle_id and membership.user_id = v_actor
          and membership.state = 'member') then
    raise exception 'creator_circle_members_unavailable' using errcode = '42501';
  end if;
  return query
    select profile.id, profile.handle, profile.display_name, profile.avatar_path,
      membership.role, membership.joined_at
    from public.creator_circle_memberships membership
    join public.profiles profile on profile.owner_user_id = membership.user_id
      and profile.kind = 'creator'
    where membership.circle_id = p_circle_id and membership.state = 'member'
      and (membership.user_id = v_actor or not exists (
        select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = membership.user_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = membership.user_id)
      ))
    order by case membership.role when 'owner' then 0 when 'moderator' then 1 else 2 end,
      membership.joined_at, profile.id
    limit p_limit;
end;
$$;
revoke all on function public.list_creator_circle_members(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_creator_circle_members(uuid, integer) to authenticated;

create function public.list_creator_circle_channels(p_circle_id uuid)
returns table (channel_id uuid, name text, kind text, state text)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or not exists (
    select 1 from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member'
  ) then
    raise exception 'creator_circle_channels_unavailable' using errcode = '42501';
  end if;
  return query
    select channel.id, channel.name, channel.kind, channel.state
    from public.creator_circle_channels channel
    where channel.circle_id = p_circle_id
      and (channel.state = 'active' or exists (
        select 1 from public.creator_circle_memberships membership
        where membership.circle_id = p_circle_id and membership.user_id = v_actor
          and membership.role in ('owner', 'moderator')
      ))
    order by case channel.kind when 'main' then 0 when 'announcements' then 1 else 2 end,
      channel.created_at, channel.id;
end;
$$;
revoke all on function public.list_creator_circle_channels(uuid)
  from public, anon, authenticated;
grant execute on function public.list_creator_circle_channels(uuid) to authenticated;

create function public.create_creator_circle_channel(
  p_circle_id uuid, p_name text, p_request_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_channel uuid;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null or p_name is null
      or p_name <> pg_catalog.btrim(p_name)
      or pg_catalog.char_length(p_name) not between 2 and 32
      or p_name ~ '[[:cntrl:]]' or p_name in ('Main chat', 'Announcements') then
    raise exception 'invalid_creator_circle_channel' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'name', p_name);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'create_channel', v_payload);
  if v_prior is not null then return (v_prior ->> 'channel_id')::uuid; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member';
  if not found or v_circle.id is null or v_circle.state <> 'active'
      or v_membership.role not in ('owner', 'moderator') then
    raise exception 'creator_circle_channel_unavailable' using errcode = '42501';
  end if;
  if (select count(*) from public.creator_circle_channels channel
      where channel.circle_id = p_circle_id and channel.kind = 'custom'
        and channel.state = 'active') >= 8 then
    raise exception 'creator_circle_channel_limit' using errcode = '54000';
  end if;
  insert into public.creator_circle_channels (
    circle_id, name, kind, created_by_user_id
  ) values (p_circle_id, p_name, 'custom', v_actor)
  returning id into v_channel;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, request_id, action, details
  ) values (p_circle_id, v_actor, p_request_id, 'channel_created',
    pg_catalog.jsonb_build_object('channel_id', v_channel));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'create_channel',
    v_payload, pg_catalog.jsonb_build_object('channel_id', v_channel));
  return v_channel;
end;
$$;
revoke all on function public.create_creator_circle_channel(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.create_creator_circle_channel(uuid, text, uuid)
  to authenticated;

create function public.archive_creator_circle_channel(
  p_circle_id uuid, p_channel_id uuid, p_request_id uuid
)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_channel public.creator_circle_channels%rowtype;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_channel_id is null or p_request_id is null then
    raise exception 'invalid_creator_circle_channel_archive' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'channel_id', p_channel_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'archive_channel', v_payload);
  if v_prior is not null then return (v_prior ->> 'archived')::boolean; end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.state <> 'active' then
    raise exception 'creator_circle_channel_unavailable' using errcode = '42501';
  end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member';
  select * into v_channel from public.creator_circle_channels channel
    where channel.id = p_channel_id and channel.circle_id = p_circle_id for update;
  if not found or v_channel.kind <> 'custom' or v_membership.user_id is null
      or v_membership.role not in ('owner', 'moderator') then
    raise exception 'creator_circle_channel_unavailable' using errcode = '42501';
  end if;
  if v_channel.state = 'active' then
    update public.creator_circle_channels channel set state = 'archived'
      where channel.id = p_channel_id and channel.circle_id = p_circle_id;
    insert into cosign_private.creator_circle_membership_events (
      circle_id, actor_user_id, request_id, action, details
    ) values (p_circle_id, v_actor, p_request_id, 'channel_archived',
      pg_catalog.jsonb_build_object('channel_id', p_channel_id));
  end if;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'archive_channel',
    v_payload, pg_catalog.jsonb_build_object('archived', true));
  return true;
end;
$$;
revoke all on function public.archive_creator_circle_channel(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.archive_creator_circle_channel(uuid, uuid, uuid)
  to authenticated;

create function public.list_creator_circle_messages(
  p_circle_id uuid, p_channel_id uuid,
  p_before_at timestamptz default null, p_before_id uuid default null,
  p_limit integer default 50
)
returns table (
  message_id uuid, profile_id uuid, handle text, display_name text, avatar_path text,
  body text, sent_at timestamptz, version integer, is_redacted boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_channel_id is null
      or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null)
      or not exists (select 1 from public.creator_circle_memberships membership
        where membership.circle_id = p_circle_id and membership.user_id = v_actor
          and membership.state = 'member')
      or not exists (select 1 from public.creator_circle_channels channel
        where channel.id = p_channel_id and channel.circle_id = p_circle_id) then
    raise exception 'creator_circle_messages_unavailable' using errcode = '42501';
  end if;
  return query
    select message.id, profile.id, profile.handle, profile.display_name, profile.avatar_path,
      case when message.redacted_at is null then message.body else '[Message removed]' end,
      message.sent_at, message.version, message.redacted_at is not null
    from public.creator_circle_messages message
    join public.profiles profile on profile.owner_user_id = message.sender_user_id
      and profile.kind = 'creator'
    where message.circle_id = p_circle_id and message.channel_id = p_channel_id
      and (p_before_at is null or (message.sent_at, message.id) < (p_before_at, p_before_id))
      and not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = message.sender_user_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = message.sender_user_id))
    order by message.sent_at desc, message.id desc limit p_limit;
end;
$$;
revoke all on function public.list_creator_circle_messages(uuid, uuid, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_creator_circle_messages(uuid, uuid, timestamptz, uuid, integer)
  to authenticated;

create function public.send_creator_circle_message(
  p_circle_id uuid, p_channel_id uuid, p_body text, p_request_id uuid
)
returns table (message_id uuid, sent_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_channel public.creator_circle_channels%rowtype;
  v_membership public.creator_circle_memberships%rowtype;
  v_payload jsonb;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_channel_id is null or p_request_id is null
      or p_body is null or p_body <> pg_catalog.btrim(p_body)
      or pg_catalog.char_length(p_body) not between 1 and 1200
      or p_body ~ '[[:cntrl:]]' then
    raise exception 'invalid_creator_circle_message' using errcode = '22023';
  end if;
  -- Keep exact-retry comparison without retaining message text in the
  -- immutable receipt after the visible message is redacted.
  v_payload := pg_catalog.jsonb_build_object(
    'circle_id', p_circle_id, 'channel_id', p_channel_id,
    'body_sha256', pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(p_body, 'UTF8')), 'hex'));
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'send_message', v_payload);
  if v_prior is not null then
    message_id := (v_prior ->> 'message_id')::uuid;
    sent_at := (v_prior ->> 'sent_at')::timestamptz;
    return next; return;
  end if;
  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for share;
  select * into v_channel from public.creator_circle_channels channel
    where channel.id = p_channel_id and channel.circle_id = p_circle_id;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member';
  if v_circle.id is null or v_circle.state <> 'active' or v_channel.id is null
      or v_channel.state <> 'active' or v_membership.user_id is null
      or (v_channel.kind = 'announcements' and v_membership.role not in ('owner', 'moderator')) then
    raise exception 'creator_circle_message_unavailable' using errcode = '42501';
  end if;
  if exists (select 1 from public.creator_circle_memberships other_member
      join public.creator_friend_blocks block
        on (block.blocker_user_id = v_actor and block.blocked_user_id = other_member.user_id)
        or (block.blocked_user_id = v_actor and block.blocker_user_id = other_member.user_id)
      where other_member.circle_id = p_circle_id and other_member.state = 'member') then
    raise exception 'creator_circle_message_unavailable' using errcode = '42501';
  end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'message', 'hour', 30);
  insert into public.creator_circle_messages (
    circle_id, channel_id, sender_user_id, body
  ) values (p_circle_id, p_channel_id, v_actor, p_body)
  returning id, creator_circle_messages.sent_at into message_id, sent_at;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'send_message',
    v_payload, pg_catalog.jsonb_build_object('message_id', message_id, 'sent_at', sent_at));
  return next;
end;
$$;
revoke all on function public.send_creator_circle_message(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.send_creator_circle_message(uuid, uuid, text, uuid)
  to authenticated;

create function public.redact_creator_circle_message(
  p_circle_id uuid, p_message_id uuid, p_reason text, p_request_id uuid
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_membership public.creator_circle_memberships%rowtype;
  v_message public.creator_circle_messages%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_message_id is null or p_request_id is null or p_reason is null
      or p_reason <> pg_catalog.btrim(p_reason)
      or pg_catalog.char_length(p_reason) not between 1 and 120
      or p_reason ~ '[[:cntrl:]]' then
    raise exception 'invalid_creator_circle_redaction' using errcode = '22023';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'circle_id', p_circle_id, 'message_id', p_message_id, 'reason', p_reason);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'redact_message', v_payload);
  if v_prior is not null then return (v_prior ->> 'version')::integer; end if;
  select * into v_membership from public.creator_circle_memberships membership
    where membership.circle_id = p_circle_id and membership.user_id = v_actor
      and membership.state = 'member';
  select * into v_message from public.creator_circle_messages message
    where message.id = p_message_id and message.circle_id = p_circle_id for update;
  if not found or v_membership.user_id is null
      or (v_message.sender_user_id <> v_actor
        and v_membership.role not in ('owner', 'moderator')) then
    raise exception 'creator_circle_message_unavailable' using errcode = '42501';
  end if;
  if v_message.redacted_at is null then
    update public.creator_circle_messages message set
      body = '[Message removed]', version = message.version + 1,
      redacted_at = now(), redacted_by_user_id = v_actor, redaction_reason = p_reason
      where message.id = p_message_id returning version into v_version;
    insert into cosign_private.creator_circle_membership_events (
      circle_id, actor_user_id, target_user_id, request_id, action, details
    ) values (p_circle_id, v_actor, v_message.sender_user_id, p_request_id, 'message_redacted',
      pg_catalog.jsonb_build_object('message_id', p_message_id, 'reason', p_reason));
  else
    v_version := v_message.version;
  end if;
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'redact_message',
    v_payload, pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.redact_creator_circle_message(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.redact_creator_circle_message(uuid, uuid, text, uuid)
  to authenticated;

create function public.report_creator_circle(
  p_circle_id uuid, p_target_profile_id uuid, p_message_id uuid,
  p_category text, p_details text, p_request_id uuid
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_target uuid;
  v_message public.creator_circle_messages%rowtype;
  v_report uuid;
  v_payload jsonb;
  v_prior jsonb;
  v_report_details text;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null
      or p_category is null
      or p_category not in ('harassment', 'spam', 'impersonation', 'unsafe_content', 'other')
      or p_details is null or p_details <> pg_catalog.btrim(p_details)
      or pg_catalog.char_length(p_details) not between 1 and 1200 then
    raise exception 'invalid_creator_circle_report' using errcode = '22023';
  end if;
  select * into v_circle from public.creator_circles circle where circle.id = p_circle_id;
  if not found or not exists (select 1 from public.creator_circle_memberships membership
      where membership.circle_id = p_circle_id and membership.user_id = v_actor
        and membership.state = 'member') then
    raise exception 'creator_circle_report_unavailable' using errcode = '42501';
  end if;
  if p_message_id is not null then
    if p_target_profile_id is not null then
      raise exception 'invalid_creator_circle_report' using errcode = '22023';
    end if;
    select * into v_message from public.creator_circle_messages message
      where message.id = p_message_id and message.circle_id = p_circle_id;
    if not found then
      raise exception 'creator_circle_report_unavailable' using errcode = '42501';
    end if;
    v_target := v_message.sender_user_id;
  elsif p_target_profile_id is not null then
    select profile.owner_user_id into v_target from public.profiles profile
      where profile.id = p_target_profile_id and profile.kind = 'creator';
    if v_target is null or not exists (
        select 1 from public.creator_circle_memberships target_membership
        where target_membership.circle_id = p_circle_id
          and target_membership.user_id = v_target
          and target_membership.state = 'member'
    ) then
      raise exception 'creator_circle_report_unavailable' using errcode = '42501';
    end if;
  else
    v_target := v_circle.owner_user_id;
  end if;
  if v_target is null or v_target = v_actor then
    raise exception 'creator_circle_report_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object('circle_id', p_circle_id,
    'target_user_id', v_target, 'message_id', p_message_id,
    'category', p_category, 'details', p_details);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'report', v_payload);
  if v_prior is not null then return (v_prior ->> 'report_id')::uuid; end if;
  perform cosign_private.creator_circle_consume_limit(v_actor, 'report', 'day', 5);
  v_report_details := 'Circle ' || p_circle_id::text
    || case when p_message_id is null then '' else '; message ' || p_message_id::text end
    || '; ' || p_details;
  insert into cosign_private.creator_safety_reports (
    request_id, reporter_user_id, target_user_id, category, details
  ) values (p_request_id, v_actor, v_target, p_category, v_report_details)
  returning id into v_report;
  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, target_user_id, request_id, action, details
  ) values (p_circle_id, v_actor, v_target, p_request_id, 'reported',
    pg_catalog.jsonb_build_object('report_id', v_report, 'category', p_category));
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_reported', 'creator_safety_report',
    v_report, p_request_id, pg_catalog.jsonb_build_object('category', p_category));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id, 'report', v_payload,
    pg_catalog.jsonb_build_object('report_id', v_report));
  return v_report;
end;
$$;
revoke all on function public.report_creator_circle(uuid, uuid, uuid, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.report_creator_circle(uuid, uuid, uuid, text, text, uuid)
  to authenticated;

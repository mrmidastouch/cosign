-- BR-015 Brand workspace team access.
-- Forward intent: owner-authorized team invitations, roster reads, access
-- revocation, and owner/member role changes with a workspace-level mutation
-- lock. Invitations are usable only after a verified-email, one-time link.
-- Backfill: existing memberships remain active with version 1. The historical
-- `editor` value remains a valid non-owner membership; new invitations create
-- `member`, and role management exposes only owner/member.
-- RLS/grants: invitation rows and token hashes stay private; authenticated
-- clients use owner-checked RPCs. Only the trusted invite Edge Function can
-- issue/finalize/accept invitations with service_role.
-- Repair: retry a failed delivery using a new request ID; resend supersedes
-- the previous live token. No raw invitation token is persisted.
-- Test: supabase/tests/brand_workspace_team_members.sql and
-- scripts/test-brand-team-members-race.sh.

alter table public.brand_memberships
  add column team_version bigint not null default 1
    check (team_version > 0);

alter table public.brand_memberships
  add constraint brand_memberships_supported_role
    check (role in ('owner', 'editor', 'member')) not valid;
alter table public.brand_memberships
  validate constraint brand_memberships_supported_role;

create function cosign_private.bump_brand_membership_team_version()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.role is distinct from old.role
      or new.revoked_at is distinct from old.revoked_at then
    new.team_version := old.team_version + 1;
  else
    new.team_version := old.team_version;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.bump_brand_membership_team_version()
  from public, anon, authenticated, service_role;
create trigger brand_memberships_team_version
  before update of role, revoked_at on public.brand_memberships
  for each row execute function cosign_private.bump_brand_membership_team_version();

create table cosign_private.brand_workspace_invitations (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  invited_email text not null
    check (
      invited_email = pg_catalog.lower(pg_catalog.btrim(invited_email))
      and pg_catalog.char_length(invited_email) between 3 and 320
      and invited_email ~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    ),
  invited_by_user_id uuid not null references auth.users (id) on delete restrict,
  role text not null default 'member' check (role = 'member'),
  request_id uuid not null,
  token_hash text check (token_hash is null or token_hash ~ '^[0-9a-f]{64}$'),
  status text not null check (status in (
    'sending', 'pending', 'delivery_failed', 'accepted', 'cancelled',
    'superseded', 'expired'
  )),
  accepted_by_user_id uuid references auth.users (id) on delete restrict,
  accepted_at timestamptz,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  expires_at timestamptz not null,
  version bigint not null default 1 check (version > 0),
  constraint brand_workspace_invitation_acceptance_pair check (
    (status = 'accepted' and accepted_by_user_id is not null and accepted_at is not null)
    or (status <> 'accepted' and accepted_by_user_id is null and accepted_at is null)
  ),
  constraint brand_workspace_invitation_token_status check (
    status in ('sending', 'pending', 'accepted') or token_hash is null
  ),
  constraint brand_workspace_invitation_request_unique
    unique (invited_by_user_id, request_id)
);
create unique index brand_workspace_invitation_token_hash_key
  on cosign_private.brand_workspace_invitations (token_hash)
  where token_hash is not null;
create unique index brand_workspace_invitation_live_email_key
  on cosign_private.brand_workspace_invitations (workspace_id, invited_email)
  where status in ('sending', 'pending');
create index brand_workspace_invitations_workspace_created_idx
  on cosign_private.brand_workspace_invitations (workspace_id, created_at desc, id desc);
alter table cosign_private.brand_workspace_invitations enable row level security;
revoke all on cosign_private.brand_workspace_invitations
  from public, anon, authenticated, service_role;

create function public.list_brand_workspace_team(p_workspace_id uuid)
returns table (
  entry_type text,
  entry_id uuid,
  user_id uuid,
  email text,
  role text,
  status text,
  created_at timestamptz,
  expires_at timestamptz,
  version bigint
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  return query
    select 'member'::text, membership.user_id, membership.user_id,
      account.email::text, membership.role,
      case when membership.revoked_at is null then 'active' else 'revoked' end,
      membership.created_at, null::timestamptz, membership.team_version
    from public.brand_memberships membership
    left join auth.users account on account.id = membership.user_id
    where membership.workspace_id = p_workspace_id
    union all
    select 'invitation'::text, invitation.id, null::uuid,
      invitation.invited_email, invitation.role,
      case
        when invitation.status in ('sending', 'pending')
            and invitation.expires_at <= pg_catalog.now() then 'expired'
        else invitation.status
      end,
      invitation.created_at, invitation.expires_at, invitation.version
    from cosign_private.brand_workspace_invitations invitation
    where invitation.workspace_id = p_workspace_id
      and invitation.status in ('sending', 'pending', 'delivery_failed')
    order by 7 desc, 1, 2;
end;
$$;
revoke all on function public.list_brand_workspace_team(uuid)
  from public, anon;
grant execute on function public.list_brand_workspace_team(uuid) to authenticated;

create function public.cancel_brand_workspace_invitation(
  p_workspace_id uuid,
  p_invitation_id uuid,
  p_expected_version bigint,
  p_request_id uuid
)
returns table (invitation_id uuid, status text, version bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_invitation_id is null
      or p_expected_version is null or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;

  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  select * into v_invitation from cosign_private.brand_workspace_invitations invitation
    where invitation.id = p_invitation_id and invitation.workspace_id = p_workspace_id
    for update;
  if not found then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  if v_invitation.status = 'cancelled' then
    return query select v_invitation.id, v_invitation.status, v_invitation.version;
    return;
  end if;
  if v_invitation.version <> p_expected_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;
  if v_invitation.status not in ('sending', 'pending', 'delivery_failed') then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;

  update cosign_private.brand_workspace_invitations invitation set
    token_hash = null, status = 'cancelled', updated_at = pg_catalog.now(),
    version = invitation.version + 1
    where invitation.id = p_invitation_id
    returning * into v_invitation;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_invitation_cancelled', 'brand_workspace_invitation',
    v_invitation.id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id)
  );
  return query select v_invitation.id, v_invitation.status, v_invitation.version;
end;
$$;
revoke all on function public.cancel_brand_workspace_invitation(uuid, uuid, bigint, uuid)
  from public, anon;
grant execute on function public.cancel_brand_workspace_invitation(uuid, uuid, bigint, uuid)
  to authenticated;

create function public.remove_brand_workspace_member(
  p_workspace_id uuid,
  p_member_user_id uuid,
  p_expected_version bigint,
  p_request_id uuid
)
returns table (member_user_id uuid, role text, status text, version bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_membership public.brand_memberships%rowtype;
  v_owner_count bigint;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_member_user_id is null
      or p_expected_version is null or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;

  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  select * into v_membership from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_member_user_id for update;
  if not found then
    raise exception 'brand_workspace_member_unavailable' using errcode = '42501';
  end if;
  if v_membership.revoked_at is not null then
    return query select v_membership.user_id, v_membership.role, 'revoked'::text,
      v_membership.team_version;
    return;
  end if;
  if v_membership.team_version <> p_expected_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;
  if v_membership.role = 'owner' then
    select count(*) into v_owner_count from public.brand_memberships membership
      where membership.workspace_id = p_workspace_id and membership.role = 'owner'
        and membership.revoked_at is null;
    if v_owner_count <= 1 then
      raise exception 'brand_workspace_last_owner_required' using errcode = 'P0001';
    end if;
  end if;

  update public.brand_memberships membership set revoked_at = pg_catalog.now()
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_member_user_id
    returning * into v_membership;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_member_removed', 'brand_workspace_member',
    p_member_user_id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id,
      'role', v_membership.role)
  );
  return query select v_membership.user_id, v_membership.role, 'revoked'::text,
    v_membership.team_version;
end;
$$;
revoke all on function public.remove_brand_workspace_member(uuid, uuid, bigint, uuid)
  from public, anon;
grant execute on function public.remove_brand_workspace_member(uuid, uuid, bigint, uuid)
  to authenticated;

create function public.set_brand_workspace_member_role(
  p_workspace_id uuid,
  p_member_user_id uuid,
  p_role text,
  p_expected_version bigint,
  p_request_id uuid
)
returns table (member_user_id uuid, role text, version bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_membership public.brand_memberships%rowtype;
  v_owner_count bigint;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_member_user_id is null
      or p_expected_version is null or p_expected_version < 1 or p_request_id is null
      or p_role is null or p_role not in ('owner', 'member') then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;

  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  select * into v_membership from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_member_user_id for update;
  if not found or v_membership.revoked_at is not null then
    raise exception 'brand_workspace_member_unavailable' using errcode = '42501';
  end if;
  if v_membership.role = p_role then
    return query select v_membership.user_id, v_membership.role, v_membership.team_version;
    return;
  end if;
  if v_membership.team_version <> p_expected_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;
  if v_membership.role = 'owner' and p_role = 'member' then
    select count(*) into v_owner_count from public.brand_memberships membership
      where membership.workspace_id = p_workspace_id and membership.role = 'owner'
        and membership.revoked_at is null;
    if v_owner_count <= 1 then
      raise exception 'brand_workspace_last_owner_required' using errcode = 'P0001';
    end if;
  end if;

  update public.brand_memberships membership set role = p_role
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_member_user_id
    returning * into v_membership;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_member_role_changed', 'brand_workspace_member',
    p_member_user_id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id,
      'role', p_role)
  );
  return query select v_membership.user_id, v_membership.role, v_membership.team_version;
end;
$$;
revoke all on function public.set_brand_workspace_member_role(uuid, uuid, text, bigint, uuid)
  from public, anon;
grant execute on function public.set_brand_workspace_member_role(uuid, uuid, text, bigint, uuid)
  to authenticated;

create function public.issue_brand_workspace_invitation(
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_email text,
  p_role text,
  p_request_id uuid,
  p_token_hash text
)
returns table (
  invitation_id uuid,
  invited_email text,
  role text,
  status text,
  expires_at timestamptz,
  should_send boolean
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
  v_existing_user uuid;
begin
  if p_workspace_id is null or p_actor_user_id is null or p_request_id is null
      or p_role is distinct from 'member' or p_token_hash is null
      or p_token_hash !~ '^[0-9a-f]{64}$' or p_email is null
      or pg_catalog.char_length(v_email) not between 3 and 320
      or v_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'invalid_brand_workspace_invitation' using errcode = '22023';
  end if;

  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_actor_user_id and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  select * into v_invitation from cosign_private.brand_workspace_invitations invitation
    where invitation.invited_by_user_id = p_actor_user_id
      and invitation.request_id = p_request_id for update;
  if found then
    if v_invitation.workspace_id <> p_workspace_id
        or v_invitation.invited_email <> v_email or v_invitation.role <> p_role then
      raise exception 'brand_workspace_invitation_request_conflict' using errcode = '23505';
    end if;
    if v_invitation.status in ('sending', 'pending')
        and v_invitation.expires_at <= pg_catalog.now() then
      update cosign_private.brand_workspace_invitations invitation set
        status = 'expired', token_hash = null,
        updated_at = pg_catalog.now(), version = invitation.version + 1
        where invitation.id = v_invitation.id returning * into v_invitation;
    elsif v_invitation.status = 'sending'
        and v_invitation.updated_at < pg_catalog.now() - interval '5 minutes' then
      update cosign_private.brand_workspace_invitations invitation set
        status = 'delivery_failed', token_hash = null,
        updated_at = pg_catalog.now(), version = invitation.version + 1
        where invitation.id = v_invitation.id returning * into v_invitation;
    end if;
    return query select v_invitation.id, v_invitation.invited_email,
      v_invitation.role, v_invitation.status, v_invitation.expires_at, false;
    return;
  end if;

  select account.id into v_existing_user from auth.users account
    where pg_catalog.lower(account.email) = v_email limit 1;
  if v_existing_user is not null then
    if exists (select 1 from public.creator_accounts account
        where account.user_id = v_existing_user)
        or exists (select 1 from cosign_private.staff_accounts staff
          where staff.user_id = v_existing_user and staff.revoked_at is null) then
      raise exception 'account_role_conflict' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.brand_memberships membership
        where membership.workspace_id = p_workspace_id
          and membership.user_id = v_existing_user and membership.revoked_at is null) then
      raise exception 'brand_workspace_member_already_active' using errcode = '23505';
    end if;
  end if;

  update cosign_private.brand_workspace_invitations invitation set
    status = 'superseded', token_hash = null, updated_at = pg_catalog.now(),
    version = invitation.version + 1
    where invitation.workspace_id = p_workspace_id
      and invitation.invited_email = v_email
      and invitation.status in ('sending', 'pending');

  insert into cosign_private.brand_workspace_invitations (
    workspace_id, invited_email, invited_by_user_id, role,
    request_id, token_hash, status, expires_at
  ) values (
    p_workspace_id, v_email, p_actor_user_id, p_role,
    p_request_id, p_token_hash, 'sending', pg_catalog.now() + interval '7 days'
  ) returning * into v_invitation;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    p_actor_user_id, 'brand_workspace_invitation_issued', 'brand_workspace_invitation',
    v_invitation.id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id, 'role', p_role)
  );
  return query select v_invitation.id, v_invitation.invited_email,
    v_invitation.role, v_invitation.status, v_invitation.expires_at, true;
end;
$$;
revoke all on function public.issue_brand_workspace_invitation(uuid, uuid, text, text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.issue_brand_workspace_invitation(uuid, uuid, text, text, uuid, text)
  to service_role;

create function public.finish_brand_workspace_invitation_delivery(
  p_invitation_id uuid,
  p_token_hash text,
  p_delivered boolean
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_updated boolean := false;
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
begin
  if p_invitation_id is null or p_token_hash is null
      or p_token_hash !~ '^[0-9a-f]{64}$' or p_delivered is null then
    raise exception 'invalid_brand_workspace_invitation_delivery' using errcode = '22023';
  end if;
  update cosign_private.brand_workspace_invitations invitation set
    status = case when p_delivered then 'pending' else 'delivery_failed' end,
    token_hash = case when p_delivered then invitation.token_hash else null end,
    updated_at = pg_catalog.now(), version = invitation.version + 1
    where invitation.id = p_invitation_id and invitation.token_hash = p_token_hash
      and invitation.status = 'sending' and invitation.expires_at > pg_catalog.now()
    returning * into v_invitation;
  v_updated := found;
  if v_updated and p_delivered then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_invitation.invited_by_user_id, 'brand_workspace_invitation_sent',
      'brand_workspace_invitation', v_invitation.id, v_invitation.request_id,
      pg_catalog.jsonb_build_object('workspace_id', v_invitation.workspace_id,
        'role', v_invitation.role)
    );
  end if;
  return v_updated;
end;
$$;
revoke all on function public.finish_brand_workspace_invitation_delivery(uuid, text, boolean)
  from public, anon, authenticated;
grant execute on function public.finish_brand_workspace_invitation_delivery(uuid, text, boolean)
  to service_role;

create function public.accept_brand_workspace_invitation(
  p_token_hash text,
  p_actor_user_id uuid
)
returns table (invitation_id uuid, workspace_id uuid, role text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
  v_workspace_id uuid;
  v_email text;
  v_confirmed_at timestamptz;
  v_existing_role text;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or p_actor_user_id is null then
    raise exception 'invalid_brand_workspace_invitation' using errcode = '22023';
  end if;
  select invitation.workspace_id into v_workspace_id
    from cosign_private.brand_workspace_invitations invitation
    where invitation.token_hash = p_token_hash;
  if not found then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  perform 1 from public.brand_workspaces workspace
    where workspace.id = v_workspace_id for update;
  if not found then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  select * into v_invitation from cosign_private.brand_workspace_invitations invitation
    where invitation.workspace_id = v_workspace_id and invitation.token_hash = p_token_hash
    for update;
  if not found then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  if v_invitation.status = 'accepted'
      and v_invitation.accepted_by_user_id = p_actor_user_id then
    return query select v_invitation.id, v_invitation.workspace_id, v_invitation.role;
    return;
  end if;
  if v_invitation.status <> 'pending' or v_invitation.expires_at <= pg_catalog.now() then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;

  select pg_catalog.lower(account.email), account.email_confirmed_at
    into v_email, v_confirmed_at from auth.users account
    where account.id = p_actor_user_id;
  if not found or v_confirmed_at is null or v_email <> v_invitation.invited_email then
    raise exception 'brand_workspace_invitation_email_mismatch' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || p_actor_user_id::text, 0)
  );
  if exists (select 1 from public.creator_accounts account
      where account.user_id = p_actor_user_id)
      or exists (select 1 from cosign_private.staff_accounts staff
      where staff.user_id = p_actor_user_id and staff.revoked_at is null) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;

  select membership.role into v_existing_role from public.brand_memberships membership
    where membership.workspace_id = v_workspace_id
      and membership.user_id = p_actor_user_id and membership.revoked_at is null
    for update;
  if not found then
    insert into public.brand_memberships (workspace_id, user_id, role)
      values (v_workspace_id, p_actor_user_id, 'member')
      on conflict on constraint brand_memberships_pkey do update set
        role = 'member', revoked_at = null;
  end if;

  update cosign_private.brand_workspace_invitations invitation set
    status = 'accepted', accepted_by_user_id = p_actor_user_id,
    accepted_at = pg_catalog.now(), updated_at = pg_catalog.now(),
    version = invitation.version + 1
    where invitation.id = v_invitation.id returning * into v_invitation;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    p_actor_user_id, 'brand_workspace_invitation_accepted',
    'brand_workspace_invitation', v_invitation.id, v_invitation.request_id,
    pg_catalog.jsonb_build_object('workspace_id', v_workspace_id, 'role', 'member')
  );
  return query select v_invitation.id, v_invitation.workspace_id, v_invitation.role;
end;
$$;
revoke all on function public.accept_brand_workspace_invitation(text, uuid)
  from public, anon, authenticated;
grant execute on function public.accept_brand_workspace_invitation(text, uuid)
  to service_role;

comment on table cosign_private.brand_workspace_invitations is
  'Owner-issued, one-time Brand workspace invitations. Only SHA-256 token hashes are stored; raw tokens are emailed by a trusted staging worker.';
comment on function public.list_brand_workspace_team(uuid) is
  'Owner-only roster and invitation list. Member email addresses are disclosed only to active workspace owners.';
comment on function public.issue_brand_workspace_invitation(uuid, uuid, text, text, uuid, text) is
  'Service-role-only RPC called by brand-team-invitations after validating the authenticated owner; accepts SHA-256 of a one-time token.';
comment on function public.accept_brand_workspace_invitation(text, uuid) is
  'Service-role-only RPC called after the invite Edge Function validates the current bearer user; requires a verified auth email matching the invitation.';

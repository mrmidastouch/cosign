-- A Staff account is a separately granted identity used only for switching
-- between Creator and Brand section navigation. It does not grant access to
-- private records or actions; those remain protected by their own capabilities.
-- Test: staff_workspace_access.sql and test-signup-role-race.sh.

create table cosign_private.staff_accounts (
  user_id uuid primary key references auth.users (id) on delete cascade,
  granted_at timestamptz not null default now(),
  granted_by uuid references auth.users (id) on delete set null,
  revoked_at timestamptz,
  revoked_by uuid references auth.users (id) on delete set null
);
alter table cosign_private.staff_accounts enable row level security;
revoke all on cosign_private.staff_accounts from public, anon, authenticated, service_role;
comment on table cosign_private.staff_accounts is
  'Separately provisioned Staff account identity. Only a trusted database owner may grant or revoke access; never use client metadata or signup roles.';

create function cosign_private.prevent_staff_role_collision()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if tg_table_name = 'brand_workspaces' then
    v_user_id := new.created_by_user_id;
  else
    v_user_id := new.user_id;
  end if;

  -- Match both signup RPCs' lock so trusted Staff provisioning cannot race a
  -- Creator or Brand identity assignment in another transaction.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || v_user_id::text, 0)
  );

  if exists (
    select 1 from cosign_private.staff_accounts staff
    where staff.user_id = v_user_id and staff.revoked_at is null
  ) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.prevent_staff_role_collision()
  from public, anon, authenticated, service_role;

create trigger creator_accounts_staff_role_guard
  before insert or update of user_id on public.creator_accounts
  for each row execute function cosign_private.prevent_staff_role_collision();
create trigger brand_workspaces_staff_role_guard
  before insert or update of created_by_user_id on public.brand_workspaces
  for each row execute function cosign_private.prevent_staff_role_collision();
create trigger brand_memberships_staff_role_guard
  before insert or update of user_id, revoked_at on public.brand_memberships
  for each row execute function cosign_private.prevent_staff_role_collision();

create function cosign_private.guard_staff_account_role()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and old.user_id <> new.user_id then
    raise exception 'staff_account_identity_immutable' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || new.user_id::text, 0)
  );

  if new.revoked_at is null and (
    exists (
      select 1 from public.creator_accounts account
      where account.user_id = new.user_id
    ) or exists (
      select 1 from public.brand_memberships membership
      where membership.user_id = new.user_id
    ) or exists (
      select 1 from public.brand_workspaces workspace
      where workspace.created_by_user_id = new.user_id
    )
  ) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_staff_account_role()
  from public, anon, authenticated, service_role;
create trigger staff_accounts_role_guard
  before insert or update on cosign_private.staff_accounts
  for each row execute function cosign_private.guard_staff_account_role();

create function cosign_private.audit_staff_account_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid;
  v_action text;
  v_revoked_at timestamptz;
  v_granted_at timestamptz;
begin
  if tg_op = 'DELETE' then
    v_user_id := old.user_id;
    v_action := 'staff_account_removed';
    v_revoked_at := old.revoked_at;
    v_granted_at := old.granted_at;
  elsif tg_op = 'INSERT' then
    v_user_id := new.user_id;
    v_action := case when new.revoked_at is null
      then 'staff_account_granted' else 'staff_account_created_revoked' end;
    v_revoked_at := new.revoked_at;
    v_granted_at := new.granted_at;
  else
    v_user_id := new.user_id;
    v_action := case
      when old.revoked_at is not null and new.revoked_at is null then 'staff_account_granted'
      when old.revoked_at is null and new.revoked_at is not null then 'staff_account_revoked'
      else 'staff_account_updated'
    end;
    v_revoked_at := new.revoked_at;
    v_granted_at := new.granted_at;
  end if;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    auth.uid(), v_action, 'staff_account', v_user_id,
    pg_catalog.jsonb_build_object(
      'active', v_revoked_at is null,
      'granted_at', v_granted_at,
      'revoked_at', v_revoked_at,
      'database_actor', session_user
    )
  );
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function cosign_private.audit_staff_account_change()
  from public, anon, authenticated, service_role;
create trigger staff_accounts_audit
  after insert or update or delete on cosign_private.staff_accounts
  for each row execute function cosign_private.audit_staff_account_change();

-- This reveals only the caller's own current Staff status. The table remains
-- private and has no API grants; sensitive staff operations use separate checks.
create function public.has_current_staff_account()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null and exists (
    select 1 from cosign_private.staff_accounts staff
    where staff.user_id = auth.uid() and staff.revoked_at is null
  );
$$;
revoke all on function public.has_current_staff_account()
  from public, anon, service_role;
grant execute on function public.has_current_staff_account() to authenticated;

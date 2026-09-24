-- Identity and role foundation for Cosign.
-- Forward intent: establish globally unique public handles, private role records,
-- owner-scoped appearance preferences, and an audit sink before onboarding RPCs.
-- Backfill: none; the connected project has no public tables or migrations.
-- RLS: enabled on every table; consequential writes remain server-only.
-- Indexes: handle uniqueness, profile owner, brand membership user, audit subject.
-- Repair: restore from backup or apply a forward migration; do not drop identity
-- records from a populated environment to roll back this migration.

create schema if not exists cosign_private;
revoke all on schema cosign_private from public, anon, authenticated;

create type public.cosign_profile_kind as enum ('creator', 'brand');

create table public.profiles (
  id uuid primary key default gen_random_uuid(),
  kind public.cosign_profile_kind not null,
  handle text not null,
  display_name text not null,
  avatar_path text,
  bio text,
  owner_user_id uuid not null references auth.users (id) on delete restrict,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_handle_trimmed check (
    handle = btrim(handle) and char_length(handle) between 1 and 80
  ),
  constraint profiles_display_name_trimmed check (
    display_name = btrim(display_name) and char_length(display_name) between 1 and 120
  ),
  constraint profiles_identity_owner_key unique (id, kind, owner_user_id)
);

create unique index profiles_handle_case_insensitive_key
  on public.profiles (lower(handle));
create index profiles_owner_user_id_idx on public.profiles (owner_user_id);
create index profiles_published_kind_idx
  on public.profiles (kind, published_at desc)
  where published_at is not null;

create table public.creator_accounts (
  user_id uuid primary key references auth.users (id) on delete restrict,
  profile_id uuid not null unique,
  profile_kind public.cosign_profile_kind not null default 'creator'
    check (profile_kind = 'creator'),
  onboarding_state text not null default 'in_progress'
    check (onboarding_state in ('in_progress', 'complete')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint creator_accounts_profile_owner_fk
    foreign key (profile_id, profile_kind, user_id)
    references public.profiles (id, kind, owner_user_id)
    on delete restrict
);

create table public.brand_workspaces (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null unique,
  profile_kind public.cosign_profile_kind not null default 'brand'
    check (profile_kind = 'brand'),
  created_by_user_id uuid not null references auth.users (id) on delete restrict,
  contact_email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint brand_workspaces_profile_owner_fk
    foreign key (profile_id, profile_kind, created_by_user_id)
    references public.profiles (id, kind, owner_user_id)
    on delete restrict
);

create table public.brand_memberships (
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete restrict,
  role text not null,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (workspace_id, user_id),
  constraint brand_memberships_role_nonempty check (char_length(btrim(role)) > 0)
);
create index brand_memberships_user_active_idx
  on public.brand_memberships (user_id, workspace_id)
  where revoked_at is null;

create table public.user_preferences (
  user_id uuid primary key references auth.users (id) on delete cascade,
  appearance text check (appearance in ('light', 'dark', 'system')),
  updated_at timestamptz not null default now()
);

create table public.audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users (id) on delete set null,
  action text not null,
  subject_type text not null,
  subject_id uuid not null,
  request_id uuid,
  details jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  constraint audit_events_action_nonempty check (char_length(btrim(action)) > 0),
  constraint audit_events_subject_nonempty check (char_length(btrim(subject_type)) > 0),
  constraint audit_events_details_object check (jsonb_typeof(details) = 'object')
);
create index audit_events_subject_idx
  on public.audit_events (subject_type, subject_id, occurred_at desc);
create index audit_events_actor_idx
  on public.audit_events (actor_user_id, occurred_at desc);

create function cosign_private.set_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger profiles_updated_at
  before update on public.profiles
  for each row execute function cosign_private.set_updated_at();
create trigger creator_accounts_updated_at
  before update on public.creator_accounts
  for each row execute function cosign_private.set_updated_at();
create trigger brand_workspaces_updated_at
  before update on public.brand_workspaces
  for each row execute function cosign_private.set_updated_at();
create trigger user_preferences_updated_at
  before update on public.user_preferences
  for each row execute function cosign_private.set_updated_at();

alter table public.profiles enable row level security;
alter table public.creator_accounts enable row level security;
alter table public.brand_workspaces enable row level security;
alter table public.brand_memberships enable row level security;
alter table public.user_preferences enable row level security;
alter table public.audit_events enable row level security;

revoke all on public.profiles from public, anon, authenticated;
revoke all on public.creator_accounts from public, anon, authenticated;
revoke all on public.brand_workspaces from public, anon, authenticated;
revoke all on public.brand_memberships from public, anon, authenticated;
revoke all on public.user_preferences from public, anon, authenticated;
revoke all on public.audit_events from public, anon, authenticated;

-- Only intentionally public profile columns are exposed to clients. The owner
-- auth UUID is never part of the public read grant.
grant select (
  id, kind, handle, display_name, avatar_path, bio,
  published_at, created_at, updated_at
) on public.profiles to anon, authenticated;
grant select on public.creator_accounts to authenticated;
grant select on public.brand_workspaces to authenticated;
grant select on public.brand_memberships to authenticated;
grant select on public.user_preferences to authenticated;
grant insert (user_id, appearance), update (appearance)
  on public.user_preferences to authenticated;

create policy profiles_published_read on public.profiles
  for select to anon, authenticated
  using (published_at is not null);
create policy profiles_owner_read on public.profiles
  for select to authenticated
  using (owner_user_id = (select auth.uid()));

create policy creator_accounts_owner_read on public.creator_accounts
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy brand_memberships_self_read on public.brand_memberships
  for select to authenticated
  using (user_id = (select auth.uid()));
create policy brand_workspaces_active_member_read on public.brand_workspaces
  for select to authenticated
  using (
    exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = brand_workspaces.id
        and membership.user_id = (select auth.uid())
        and membership.revoked_at is null
    )
  );

create policy user_preferences_owner_read on public.user_preferences
  for select to authenticated
  using (user_id = (select auth.uid()));
create policy user_preferences_owner_insert on public.user_preferences
  for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy user_preferences_owner_update on public.user_preferences
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

comment on table public.audit_events is
  'Server-written audit events; no anon or authenticated table privileges.';

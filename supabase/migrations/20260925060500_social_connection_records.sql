-- Provider-owned creator account records for scoped application selection.
-- Forward intent: distinguish a verified connection from a typed handle and
-- provide a server-only future adapter write boundary.
-- Backfill: none; no provider connections have been established.
-- RLS: creators read their own safe connection metadata; no client writes.
-- Indexes: owner/state lookup and active provider-identity uniqueness.
-- Repair: preserve historical disconnected rows; use a forward migration.
-- Test: social_connection_records.sql covers owner visibility and no writes.

create type public.cosign_social_platform as enum (
  'tiktok', 'tiktok_shop', 'instagram', 'facebook', 'youtube'
);
create type public.cosign_social_connection_state as enum (
  'authorization_pending', 'connected', 'sync_pending', 'healthy',
  'permission_limited', 'disconnected', 'revoked', 'provider_unavailable'
);
grant usage on type public.cosign_social_platform,
  public.cosign_social_connection_state to authenticated;

create table public.creator_social_connections (
  id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null
    references public.creator_accounts (user_id) on delete restrict,
  platform public.cosign_social_platform not null,
  provider_account_id text,
  display_handle text,
  state public.cosign_social_connection_state not null
    default 'authorization_pending',
  ownership_verified_at timestamptz,
  last_synced_at timestamptz,
  disconnected_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint creator_social_connections_owner_key unique (id, creator_user_id),
  constraint creator_social_connections_verified_identity check (
    state not in ('connected', 'sync_pending', 'healthy',
      'permission_limited', 'disconnected', 'revoked')
    or (provider_account_id is not null
      and char_length(btrim(provider_account_id)) > 0
      and ownership_verified_at is not null)
  ),
  constraint creator_social_connections_handle_nonempty check (
    display_handle is null or char_length(btrim(display_handle)) > 0
  )
);
create index creator_social_connections_owner_state_idx
  on public.creator_social_connections (creator_user_id, state, platform);
create unique index creator_social_connections_active_provider_key
  on public.creator_social_connections (platform, provider_account_id)
  where provider_account_id is not null
    and state not in ('disconnected', 'revoked');
create trigger creator_social_connections_updated_at
  before update on public.creator_social_connections
  for each row execute function cosign_private.set_updated_at();

alter table public.creator_social_connections enable row level security;
revoke all on public.creator_social_connections
  from public, anon, authenticated;
grant select (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at, last_synced_at, disconnected_at,
  created_at, updated_at
) on public.creator_social_connections to authenticated;
create policy creator_social_connections_owner_read
  on public.creator_social_connections for select to authenticated
  using (creator_user_id = (select auth.uid()));

comment on table public.creator_social_connections is
  'Provider-verified account identity; only a trusted server adapter writes it. No tokens or raw OAuth secrets belong here.';

-- Keep provider account identifiers out of client-facing social connection
-- reads. Brand members may still read selected connection evidence via RLS.
-- Forward intent: authenticated clients read only the listed columns; trusted
-- provider adapters and security-definer functions retain server-side access.
-- Backfill: none. RLS: existing owner/selected-Brand policies still apply.
-- Repair: a forward grant migration if a new safe evidence column is needed.
-- Test: social_connection_column_privacy.sql checks grants and RLS visibility.

revoke select on table public.creator_social_connections from authenticated;
grant select (
  id, creator_user_id, platform, display_handle, state,
  ownership_verified_at, last_synced_at, disconnected_at,
  created_at, updated_at
) on public.creator_social_connections to authenticated;

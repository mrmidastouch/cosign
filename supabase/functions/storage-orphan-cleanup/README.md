# Orphaned Cosign media cleanup

This default-off worker removes only Cosign image objects that are unregistered,
unreferenced by profile, campaign-image, or profile/campaign example data, and
older than 90 days. It accepts no object paths or bucket names from callers.
Registered profile media, Brand logos, work samples, registered Shop images,
and legacy Shop image paths are preserved.

The worker is restricted to the exact non-production Staging project or local
Supabase on port `54321`. It rejects Production regardless of environment
flags. A Staging-only GitHub Actions scheduler is present in source and defaults
off; keep both gates disabled until the retention window and cleanup policy are
approved and the isolated Staging behavior is accepted.

## Configuration

- `COSIGN_BACKEND_ENV=staging` for the exact Staging project, or
  `COSIGN_BACKEND_ENV=development` for disposable local Supabase.
- `COSIGN_ORPHAN_MEDIA_CLEANUP_ENABLED=true` (default off).
- `COSIGN_ORPHAN_MEDIA_CLEANUP_WORKER_SECRET`: random secret with at least 32
  characters, sent as a Bearer token.
- `SUPABASE_URL` and the service key configuration.
- GitHub Actions variable `COSIGN_STAGING_ORPHAN_MEDIA_CLEANUP_ENABLED=true`
  and secret `COSIGN_ORPHAN_MEDIA_CLEANUP_WORKER_SECRET` are required before
  the scheduled caller can run. The Edge Function must also be configured and
  deployed with its separate `COSIGN_ORPHAN_MEDIA_CLEANUP_ENABLED=true` gate.

Invoke with `POST` and an optional JSON body such as `{"batch_size":25}`. The
batch is capped at 50. The response contains counts only; object names, profile
IDs, and campaign IDs are never returned or logged. Each candidate is claimed
in the database before deletion. The claim blocks concurrent media registration
and uploads to that path, and a five-minute lease permits retry after failures.

The migration `20261028000500_orphan_media_cleanup.sql` must be applied to the
non-production database before deploying this function. Source presence does
not enable cleanup or authorize deployment to Production.

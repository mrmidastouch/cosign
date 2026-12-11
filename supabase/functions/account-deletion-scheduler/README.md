# Account deletion scheduler

This Staging-only scheduled entry point calls
`cosign_private.schedule_ready_account_deletions()`. It can move eligible,
user-confirmed requests into the scheduled state after every database policy
gate is approved and the database's default-off deletion switches are enabled.
An owner-approved cancellation deadline must be explicitly recorded before a
request can be scheduled. Confirming a request alone assigns no deadline. This
function does not begin erasure, delete Auth users, change Storage objects, or
return account/request details.

The handler is default-off and pinned to the exact Staging Supabase project. It
requires a dedicated 32-character worker secret and a Staging service key. The
database RPC independently checks `deletion_execution_enabled`,
`deletion_worker_ready`, the non-placeholder policy version, all approved
retention gates, and a fresh deletion preflight. A call while any database gate
is closed is a no-op.

## Staging configuration

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_ACCOUNT_DELETION_SCHEDULER_ENABLED=true`
- `COSIGN_ACCOUNT_DELETION_SCHEDULER_SECRET`: random secret with at least 32
  characters; store only in the Edge Function and GitHub Actions secrets
- `SUPABASE_URL=https://uezrfdruqotvwzlzglqi.supabase.co`
- Supabase service-role/secret key configuration
- GitHub Actions variable `COSIGN_STAGING_ACCOUNT_DELETION_SCHEDULER_ENABLED=true`
- GitHub Actions secret `COSIGN_ACCOUNT_DELETION_SCHEDULER_SECRET`

Do not set the database policy switches or scheduler gates until the deletion
worker, retention matrix, and controlled Staging acceptance are complete. This
function is not deployed or scheduled by adding its source files.

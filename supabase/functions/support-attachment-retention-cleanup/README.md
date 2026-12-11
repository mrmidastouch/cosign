# Support attachment retention cleanup

This worker removes only expired objects in `private-support-attachments` and
their metadata. It processes the server-stamped upload-intent expiry for
abandoned uploads and the approved `retention_expires_at` for registered
screenshots. The retention period remains an owner/legal decision. The
attachment feature and worker both stay off until that policy is approved and
configured.

The endpoint accepts no object names or bucket IDs from callers. It claims a
bounded batch in Postgres, re-checks each claim and expiry immediately before
deletion, removes the private Storage object, and then removes metadata with an
audit event. Claims use a five-minute lease so interrupted failures can retry.
Only a high-entropy Bearer secret can invoke it; Supabase service credentials
are used internally and are never returned or logged.

The function is restricted in source to the exact Cosign Staging project or a
local Supabase instance on port `54321`. Production is rejected. Configuration
requires:

- `COSIGN_BACKEND_ENV=staging` or `development`.
- `COSIGN_SUPPORT_ATTACHMENT_CLEANUP_ENABLED=true` (default off).
- `COSIGN_SUPPORT_ATTACHMENT_CLEANUP_WORKER_SECRET`, at least 32 characters.
- `SUPABASE_URL` and a service key.

Invoke using `POST` and an optional body such as `{"batch_size":25}`. The batch
is capped at 50, and the response contains counts only. Do not enable this
worker or set the attachment policy's `cleanup_ready` until the retention
period is approved and the behavior has been accepted in an isolated
non-production environment.

The ordered disposable migration chain must apply
`20261113001400_support_ticket_private_attachments.sql` followed by
`20261113001500_support_attachment_retention_cleanup.sql` before the worker
can run. Source presence does not apply migrations, configure secrets, enable
uploads, or authorize Production deployment.

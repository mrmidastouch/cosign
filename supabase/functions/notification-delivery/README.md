# Notification delivery worker

This endpoint drains the private `notification_delivery_outbox` for generic
email updates through Brevo. It refuses to claim jobs unless delivery is
explicitly enabled and the backend environment matches its exact Supabase
project. Staging is pinned to the configured Staging host; production is
pinned to the configured production host.

## Required staging configuration

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_NOTIFICATION_DELIVERY_ENABLED=true` (required; default is disabled)
- `COSIGN_NOTIFICATION_WORKER_SECRET`: a random secret with at least 32 characters
- `COSIGN_EMAIL_PROVIDER=brevo`
- `BREVO_API_KEY`
- `COSIGN_WORK_EMAIL_FROM`: a sender address verified in Brevo
- `COSIGN_WORK_EMAIL_SENDER_NAME` (optional; defaults to `Cosign`)
- `COSIGN_SITE_ORIGIN`: the HTTPS staging site origin
- Supabase `SUPABASE_URL` and service key configuration

The notification outbox migration is applied and verified in the non-production
Staging project. The `notification-delivery` function is deployed with Supabase
JWT verification disabled so its custom worker-secret check is authoritative.
The Staging provider, verified sender, HTTPS site origin, and worker secret are
configured. The same `COSIGN_NOTIFICATION_WORKER_SECRET` is stored in Supabase
Staging, the `join-cosign/cosign` GitHub Actions repository secrets, and macOS
Keychain under `Cosign Staging Notification Worker Secret` / `cosign-staging`.
The default-off workflow `.github/workflows/staging-notification-email.yml`
invokes only the pinned Staging endpoint every five minutes, but
`COSIGN_STAGING_NOTIFICATION_EMAIL_ENABLED` is unset and the shared delivery
flag remains off. An authenticated probe returned `503 delivery_not_configured`
before claiming jobs; no email was sent. Enable it only after controlled
Staging inbox acceptance. The endpoint has no browser CORS and accepts no
notification content in the request. The workflow has an independent enable
flag from APNs push delivery. For Production, set
`COSIGN_BACKEND_ENV=production` and enable delivery only after the exact
production project, verified sender, and legal/product requirements have been
reviewed. The worker rejects either environment when its backend label and
Supabase host do not match the configured project.

Email delivery is off by default. It requires a role-scoped user opt-in, an
enabled event category, a confirmed Auth email, and current access to the
underlying in-app notification. Web and iOS preference controls and client
calls are implemented. No email is queued for users who have not opted in.
Each message uses generic copy and links only to `/app`; it does not contain
message text, campaign/deal identifiers, or private paths.

Retries use a five-minute claim lease, a maximum of eight attempts, and capped
exponential backoff. Database uniqueness prevents duplicate outbox jobs for
the same notification/channel, and claim leases prevent concurrent sends. Each
job derives an opaque, stable UUID key for Brevo's request idempotency metadata;
retries reuse that key, and Brevo's `duplicate_parameter` response is recorded
as prior provider acceptance. Brevo documents a 30-minute idempotency window.
Retries that occur after that window can be treated as new requests, so an
ambiguous provider timeout followed by a very late retry may still result in a
duplicate email. Provider acceptance means Brevo accepted the request; it does
not prove inbox delivery.

APNs has its own opt-in worker and per-device retry ledger. Configure and deploy
it separately using `supabase/functions/push-delivery/README.md`; enabling email
does not enable push.

## Local verification

Run `node --test supabase/functions/notification-delivery/tests/*.test.mjs`.
These tests do not call Brevo or Supabase and do not send email. The disposable
PostgreSQL migration harness also runs
`supabase/tests/notification_delivery_outbox.sql`, which verifies opt-in queueing,
confirmed-email and access gating, claim-token ownership, retry backoff, terminal
failure handling, and service-only grants. It rolls back all fixtures and does
not call Brevo.

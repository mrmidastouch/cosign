# APNs push delivery worker

This scheduled Edge Function drains the private `notification_delivery_outbox`
push channel and sends generic alerts through Apple Push Notification service.
It accepts only `POST` requests with the shared notification worker secret; it
does not enable browser CORS or accept recipient/content fields. Configuration
and project/environment pins are checked before any job is claimed.

## Required Staging configuration

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_APNS_DELIVERY_ENABLED=true` (the APNs-only default-off delivery
  gate; it does not enable the separate email worker)
- `COSIGN_NOTIFICATION_WORKER_SECRET`: high-entropy secret of at least 32
  characters, stored only in Supabase secrets and the trusted scheduler
- `APNS_KEY_ID`: Apple APNs key ID
- `APNS_TEAM_ID`: Apple Developer team ID
- `APNS_AUTH_KEY_P8`: APNs `.p8` private key contents
- `COSIGN_APNS_BUNDLE_ID`: exact bundle identifier used by registered devices
- `COSIGN_APNS_ENVIRONMENT=development` for Staging device registrations
- Supabase `SUPABASE_URL` and service-role/secret key configuration

The worker requires the APNs-only delivery flag, the exact Staging Supabase project
(`uezrfdruqotvwzlzglqi.supabase.co`), and the APNs development environment to
agree. It rejects other Supabase projects, including the known Production
project, before claiming jobs. Production has a separate strict
project/environment pin and must remain disabled until a separately reviewed
production rollout.

Migration `20261023000100_apns_push_delivery_worker.sql` is applied in Staging,
and the `push-delivery` function is deployed with Supabase JWT verification
disabled so the function can validate its own worker secret. The same
high-entropy `COSIGN_NOTIFICATION_WORKER_SECRET` is stored in Supabase Staging,
the `join-cosign/cosign` GitHub Actions repository secrets, and macOS Keychain
under `Cosign Staging Notification Worker Secret` / `cosign-staging`. The
workflow `.github/workflows/staging-push-delivery.yml` calls only the pinned
Staging endpoint, has no Supabase service key, and remains disabled because
`COSIGN_STAGING_PUSH_DELIVERY_ENABLED` is unset. The APNs delivery flag is also
unset. The separate email worker remains gated by its own master flag, provider
secrets, and scheduler; none is enabled. An authenticated probe returned
`503 delivery_not_configured` before claiming jobs; no push was sent. Enable the
workflow only after controlled APNs device acceptance. Manual workflow dispatch
uses the same gate. The worker accepts `POST` with
`Authorization: Bearer <secret>`; its request body is ignored.

## Delivery behavior

The worker sends no message body, campaign/deal title, or other notification
content. The alert copy is selected from the event type. The custom `cosign`
payload contains only notification/event IDs, campaign/deal UUIDs, and the
validated internal destination path needed for the app's existing authorized
route resolution.

Jobs use a five-minute lease and at most eight attempts with capped exponential
backoff. A private per-device ledger stores a token fingerprint, not a second
copy of the APNs token. If delivery partially succeeds, later attempts skip
devices already accepted by APNs. A token is removed after an APNs invalidation
response only when the current owner/device/environment/bundle/token tuple
still matches, so a token rotated during an in-flight request is preserved.
If delivery stops unexpectedly, the claim lease expires and makes pending
targets recoverable. The database claim is idempotent and suppresses sends when
consent, category preference, recipient access, or device registration is no
longer valid.

## Local verification

Run `node --test supabase/functions/push-delivery/tests/*.test.mjs`. The tests
sign a local ephemeral APNs JWT, mock HTTP responses, and verify the scheduled
caller remains disabled and Staging-pinned; they do not contact Apple or send a
push. The disposable PostgreSQL migration harness also
runs `supabase/tests/apns_push_delivery.sql`, which verifies owner/device
scoping, claim ownership, route metadata, partial retry idempotency, backoff,
and safe token invalidation. It rolls back all fixtures and never contacts
Apple. Use only the documented empty disposable database URL for that harness.

The worker is deployed to Staging, but that does not mean delivery is enabled.
Controlled device acceptance, a trusted schedule enablement, and a signed
TestFlight provisioning/release path remain outstanding. Production needs its
own separately reviewed credentials, environment, and rollout.

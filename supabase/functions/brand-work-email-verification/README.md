# Brand work-email verification

The Edge Function accepts the Cosign Staging backend with
`COSIGN_BACKEND_ENV=staging`. Local development requires both the backend and
site origin to be loopback. The web preview flag defaults off:
`NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=false`.

For the Brevo integration, first verify a sender address in Brevo and configure
its sending domain there. Brevo currently requires phone verification before
the account can send its first message. Once that is complete, configure these
Edge Function secrets in the staging project only:

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_SITE_ORIGIN=https://<staging-site-origin>` (origin only, no path)
- `COSIGN_EMAIL_PROVIDER=brevo`
- `BREVO_API_KEY=<Brevo API key>`
- `COSIGN_WORK_EMAIL_FROM=<verified sender email address>`
- `COSIGN_WORK_EMAIL_SENDER_NAME=Cosign` (optional; defaults to `Cosign`)

The iOS client marks its send request with `target: "ios"`. The
function then sends the one-time token to the bundle-matched app callback
`com.join-cosign.ios://auth/brand-work-email-verification#token=…`; web requests
in Staging and development use the configured site route. The app validates
the callback and redeems the single-use token on its configured backend.

### iOS Release rollout

- The iOS build uses `COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION=YES` with
  `COSIGN_ENABLE_IOS_WORKSPACES=YES` and a validated Production backend. The
  verification setting defaults to `NO`.
- The Production Edge Function requires `COSIGN_BACKEND_ENV=production`, the
  approved Production Supabase HTTPS project or branded origin, a configured
  non-loopback HTTPS site origin, and
  `COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION=true`. An absent setting leaves
  the endpoint closed. Production sends generate only the iOS callback.
- Before rollout, deploy the reviewed function and challenge migrations, set
  the approved transactional sender, then verify send, link redemption, and
  Brand setup completion on a signed iPhone using a controlled inbox.

The function also supports the previous Resend configuration during migration:
set `COSIGN_EMAIL_PROVIDER=resend` and `RESEND_API_KEY`. With no explicit
provider setting, a configured Brevo key takes precedence over Resend. An
explicit provider selection never silently falls back to a different service.

Supabase injects the project URL and API keys into the function runtime. The
function reads the publishable/secret key maps first and accepts the legacy
single-key variables for local/older runtimes. Never add those key values to
this repository, web environment files, or a client bundle.

The provider payload and selection behavior have a no-network Node test:
`node --test supabase/functions/brand-work-email-verification/tests/work-email-delivery.test.mjs`.
Do not enable the staging preview until the Brevo sender is verified, the
staging Edge Function secrets are set, and the function is deployed.

Apply `20261017000500_brand_work_email_challenges.sql` and deploy this function
to staging before enabling the preview flag in a staging web build. The link
contains a random token in the URL fragment; only its SHA-256 hash is stored.
Sending rechecks the authenticated user. Link consumption uses only the
high-entropy one-time token, rechecks the current saved Brand draft email,
expiry, and single-use state, and never reads, creates, or changes an Auth
session before it calls the private proof-recording RPC.

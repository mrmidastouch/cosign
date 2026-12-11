# INTEGRATIONS_STOP_GATES

## Supabase
Status: planned shared backend. Required for Auth, Postgres, RLS, Storage, Realtime/functions/jobs as selected.

**Agent stop:** if project does not exist or is not connected, tell Razi exactly how to create/select it, install/connect Supabase MCP when useful, and wait. Never invent project URL/keys.

## Apple
The owner-specified production bundle ID `com.join-cosign.ios` is registered under Apple team `DFJXDBVT57` with Associated Domains, Sign in with Apple, and Push Notifications capabilities. The Sign in with Apple Services ID is `com.join-cosign.auth`, configured for `join-cosign.com` and both Supabase hosts with their matching callback URLs. Supabase Apple providers are enabled in Staging and Production for both IDs. Native/web callback acceptance is still outstanding.

The Apple AuthKey with ID `3R7U33KSRT` is stored in macOS Keychain under service `com.join-cosign.apple-sign-in` and account `AuthKey_3R7U33KSRT`. The generated OAuth client-secret JWT is configured in both Supabase projects and expires after six months (renew by 2027-04-25). Do not put the private key or JWT in the repository or owner-handoff file.

The website already has an Apple provider entry path through Supabase OAuth: it requests email/name identity scopes, uses the PKCE callback route, limits return paths to safe internal destinations, and keeps provider errors generic. Its focused website checks and typecheck pass. The local developer preview now enables Apple through the ignored `web/.env.development.local` flag; a fresh local auth render shows both Apple and Google buttons. This does not enable Production or verify an Apple callback. Deploy to HTTPS and complete a real callback round trip before enabling Production. Native iOS Sign in with Apple now requests `.email` and `.fullName`, sends a hashed one-time nonce to Apple, validates the returned identity token, and exchanges it with Supabase using the raw nonce. QA Preview is enabled for owner QA; Release remains disabled until signed-device account-round-trip acceptance passes. Focused source/config guards plus QA Preview `build` and `build-for-testing` passed previously; acceptance still needs a signed-device account round trip.

APNs key `2A38F9VVLF` (`Cosign APNs Replacement 2026`) is active with the Apple-approved `Team Scoped (All Topics)` scope, covering Sandbox and Production. It replaced key `THRF8W3RNN`, which was revoked after its private material was exposed in a tool result. The replacement `.p8` is stored outside the repository with owner-only permissions and uploaded only to Supabase Staging; no Production push secret was changed. The Staging `push-delivery` Edge Function is deployed with custom worker-secret auth and JWT verification disabled. The secret is stored in Supabase Staging, GitHub Actions, and macOS Keychain; delivery flags and the trusted scheduler variable remain off. An authenticated probe returned `503 delivery_not_configured`, no job was claimed, and no push was sent. A signed provisioning profile, TestFlight build, release upload path, and APNs device acceptance remain unverified. Configure the TikTok Universal Link/AASA against the final signing identity.

## Google auth
Status: Identity-only Google OAuth is configured in the dedicated Google Cloud
project `Cosign Auth` (`cosign-auth`). The account `officialrazibusiness@gmail.com`
owns the project. Separate Staging and Production Web OAuth clients are
configured with their corresponding Supabase Auth callback URLs. Supabase's
Google provider is enabled in both environments. The Production Auth site URL
is `https://join-cosign.com`; the website callback is configured. The native
redirect allowlists now include the selected app ID in Staging and Production
before native Google, signup-confirmation, or recovery acceptance:
`com.join-cosign.ios://auth/oauth`,
`com.join-cosign.ios://auth/signup-confirmation`, and
`com.join-cosign.ios://auth/recovery`.

The consent audience is External / Testing, and the owner account is listed as
a test user. The public consent details and verified-domain requirements are
not complete, so the Production website must keep the Google button hidden
until the consent app can be published and the live sign-in path is accepted.
The Staging/Preview button may be used for owner-only QA. On 2026-11-02,
Staging's local Site URL was aligned to `http://localhost:3100`, and the
`localhost:3100` and `127.0.0.1:3100` callback aliases were confirmed on its
redirect allowlist. Starting sign-in reached Google's account screen using
the expected Staging Supabase callback; completing the account sign-in and
Cosign callback is still required before recording acceptance. Only `openid`,
`email`, and `profile` are requested. Gmail, Drive, Calendar, and other user
data APIs remain disabled; no Cloud billing or trial was enabled. OAuth client
secrets remain only in the corresponding Supabase Auth provider settings and
must never be copied into this repository or the ignored owner handoff file.

## TikTok / TikTok Shop
The Login Kit connection path is implemented in source for native iOS and web:
authenticated one-time owner-bound start/cancel, native authorization-code +
PKCE exchange, exact static web callback, server-side `open_id` verification,
AES-256-GCM encrypted token storage, refresh-aware disconnect/revocation, safe
display-name reads, and export allowlisting. Its migration/RPCs are applied in
Staging, and `tiktok-connection` is deployed there with the platform JWT
precheck disabled; the handler authenticates user requests itself and accepts
TikTok's unauthenticated callback. The provider remains disabled until its
environment is configured. No provider authorization or Staging data write was
performed during deployment. The exact API, environment requirements, and
review gates are in
`supabase/functions/tiktok-connection/README.md`.

On 2026-11-12, the owner approved the read-only `video.list` scope for Staging
in addition to Login Kit's `user.info.basic`. Both scopes were selected in the
existing `Cosign Staging QA` sandbox draft, but TikTok rejected Apply changes
because the draft still lacks required app icon, category, description, Terms
URL, and Privacy URL fields. No provider setting was saved. The public Terms
and Privacy routes still identify themselves as pre-launch notices, so they
must not be submitted as official policies. The public AASA route returns 404.
Only Web is selected; selecting iOS also requires a public App Store URL and
Bundle ID. Production was not changed, and no TikTok credentials were copied.

On 2026-11-07, the owner reported completing TikTok Developer sign-in, and the
in-app browser URL showed the Cosign app's Pending page. The intended
Meta/TikTok login is `cosignteam@yahoo.com`; the authenticated profile email
could not be independently read, so account identity is not marked verified.
Portal access does not mean the sandbox draft was submitted or the provider app
was approved.

Remaining provider setup: owner/counsel must approve the final Terms and
Privacy copy; then publish the legal pages, save the Sandbox form, provision
the Sandbox client key/secret and Staging encryption key in the intended
Staging environment, register both exact callbacks, deploy the AASA route,
regenerate signing profiles if required, and run controlled web/iOS OAuth
acceptance before enabling the flag. The AASA route and iOS entitlement exist
in source; the domain currently returns 404 for AASA. Do not turn on Production
or request additional scopes as part of this setup.
The approved
basic scope returns a display name, not a verified username; the public profile
does not invent a handle. Any extra scope needed for usernames requires separate
TikTok configuration and review.

TikTok Shop Partner/API access remains separate and explicitly open. Do not
claim Shop authorization, verified GMV, or other provider-backed performance
from a basic Login Kit connection or from local fixtures.

The Creator-performance function source now has a separate default-off,
Staging-pinned scheduled action. It leases at most one due connection per run
and calls the same token-refresh, provider-feed validation, and snapshot path as
the Creator's explicit refresh. Migration `20261103000100_tiktok_scheduled_performance_sync.sql` is applied and read back in Staging. The function deployment, dedicated worker secret, and controlled Staging acceptance remain outstanding. The GitHub Actions workflow is disabled unless
`COSIGN_STAGING_TIKTOK_PERFORMANCE_SYNC_ENABLED` is explicitly set. It sends no
email or push notifications; no provider has been called by this source change.

## Creator analytics
The Brand discovery **Brief fit** indicator is a local, explainable comparison
of published campaign requirements with saved Creator profile fields. It is
not performance analytics, never reorders profiles, and does not need a social
provider connection. Web and iOS use the same inputs and weights; incomplete
inputs keep the aggregate estimate unavailable.

Provider-backed performance reporting is not enabled. TikTok lifetime video
metrics and YouTube's 28-day per-video Analytics report now have owner-consented
source paths, including server-side token storage, refresh, disconnect cleanup,
and native/web presentation. Both remain default-off pending provider setup,
migration/function deployment, consent acceptance, and controlled-account
verification. Instagram/Meta fields and access must be verified against the
current approved API configuration before being shown. The UI must label
provider, metric definition, date range, and refresh time, and must not combine
provider metrics into an unlabeled total. No scraped or fixture values may
appear in production; GMV, conversion, ROI, demographics, and predicted
performance remain off. See
`docs/33_CREATOR_ANALYTICS_SOURCE_DECISION.md`.

## First-party workspace usage analytics
This is separate from Creator performance analytics and the Community friend-sharing feature. The web and native iOS implementations are opt-in and default off; both use the same authenticated preference and event RPCs. It records only allowlisted workspace route categories and high-level outcomes; there are no message bodies, campaign/deal identifiers, raw URLs, payment fields, auth tokens, provider metrics, or free-form payloads. The event table denies direct client access and accepts events only through an authenticated owner/role-checked RPC. Staff reporting returns aggregates only, requires AAL2 plus the `product_analytics:read` capability, and suppresses groups with fewer than five accounts. Turning consent off deletes that owner's collected events.

The source migration is `20261022000200_first_party_product_analytics.sql`; it has been applied and verified in the non-production Staging project only. The new route allowlist migration `20261023001100_product_analytics_friend_shared_route.sql` is also applied and verified in Staging; collection remains opt-in and no analytics event was submitted during this pass. A dedicated daily retention Edge Function and GitHub Actions workflow now exist in source. Both are default-off; the function is pinned to Staging, requires its own worker secret, invokes only `public.prune_product_analytics_events()`, and does not return event rows or the deletion count. Staging still needs the function deployment, secret, and explicit workflow enablement/acceptance. Before production collection, provision the staff capability only for intended operators and get founder/counsel approval of retention and consent language. This does not unlock numeric social-performance reporting, which still needs verified provider authorization and provenance.

## Meta / Instagram
The Instagram Business Login path is implemented for native iOS and the web Creator connected-accounts page. It requests only `instagram_basic`, verifies the returned Instagram identity server-side, stores the long-lived credential encrypted in the private schema, and returns only the verified handle/status to the Creator account settings. It does not publish content or read performance insights. Disconnect removes Cosign's stored credential; the user must also revoke provider access in Instagram if they want Meta's authorization revoked immediately.

The web path uses an owner-bound, single-use, ten-minute OAuth attempt and a pinned callback/completion URL. Browser origins are exact-allowlisted; the website never receives the app secret or access token. Its preview flag is default-off and limited to local development or the exact Staging Supabase project. On 2026-11-09, the Instagram connection, performance, and campaign-post-sync Edge Functions were deployed to Staging with their platform JWT prechecks off to match their internal user-auth checks. The functions remain default-off and no Instagram account was connected. A read-only Staging migration-ledger query confirmed `20261024000200` through `20261024000400`, `20261028000200`, `20261030000100`, and `20261103000200` are applied. Read-only route probes reached the handlers and returned the expected method/disabled responses. The public website OAuth route is still local/unhosted. The 2026-11-19 QA setup stored `COSIGN_INSTAGRAM_APP_SECRET` and a new base64-encoded 32-byte `COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY` in the named non-production Staging project. The app secret appeared in a browser accessibility tool result during setup; the Owner considers it contained and instructed us to proceed with this Staging-only value for now. No rotation was performed. Instagram remains default-off and no OAuth grant or account connection was made. The exact app ID/config/callback and allowed-origin settings, tester eligibility, and provider-side access still need verification before controlled acceptance. Then verify connect, cancel, expired state, identity mismatch/duplicate account, disconnect, and Meta deauthorization/data-deletion callbacks.

Meta Ads reporting/permissions must be separately reviewed against the exact metrics and provider authorization required; Instagram profile connection does not grant those capabilities.

## YouTube / Facebook
YouTube source code supports owner-consented Google OAuth, verified channel
ownership, encrypted server-side credentials, explicit refresh, a 28-day
per-video Analytics report, and disconnect cleanup. The web Performance route
uses a short-lived owner-bound return to the authenticated workspace; its
origin is configured by exact allowlist and rechecked before redirect. It is
not enabled. As of 2026-11-12, the dedicated Staging Google OAuth client,
YouTube Data API v3 and Analytics API, read-only scopes, exact native callback,
test-user entry, Staging Edge Function secrets, and exact Staging web-origin
allowlist are configured. The channel-selection migration and all three
functions (`youtube-connection`, `youtube-performance`, and
`youtube-campaign-post-sync`) are deployed to Staging. No channel is connected
and all YouTube switches remain off. Controlled-account acceptance remains:
connect and select an owned channel, verify the 28-day report and public-post
matching, then disconnect and confirm provider revocation. The web callback
schema migration `20261030000400_youtube_web_oauth_return.sql` is applied in
Staging; deployment alone does not enable the provider flow.
Facebook has no Creator performance source in the current release scope; do not
represent a Facebook profile connection as an analytics authorization.

## Payments
Stripe Staging Test mode is configured: the PaymentIntent and webhook Edge Functions and `payment_intent.succeeded` endpoint are deployed, with Test credentials, webhook signing secret, and the intent-creation Staging/Test flags stored in Staging. A correctly signed synthetic success event without Cosign obligation metadata returned HTTP 200 and was ignored, changing no ledger or payment state. The Staging-only Test collection flag `COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED` and Test publishable key are configured. No valid signed Staging obligation or bound Test PaymentIntent currently exists, so no checkout can be accepted yet; use a legitimate existing obligation and do not invent one. Production collection and all payout switches remain off. No Live-mode charge, transfer, or payout was initiated. Before live collection, approve the Connect account/funds-flow model, merchant of record, fees, payout timing, refunds/disputes, tax, and retention.

## Email
Needed for auth verification/recovery, optional legal/transactional notices, and support. The private notification outbox migration is applied in Staging. The support mailbox `support@join-cosign.com` is active through Namecheap and forwards to `officialrazibusiness@gmail.com`; app-generated sender payloads direct replies to that address. The Brevo sending subdomain `mail.join-cosign.com` is authenticated with its TXT, two DKIM CNAMEs, and DMARC monitoring record; `notifications@mail.join-cosign.com` is a verified sender. Supabase Staging Auth now uses Brevo SMTP (`smtp-relay.brevo.com:587`) and a confirmation email was delivered to the owner inbox in a one-time Staging test. Its link was left unopened, so signup confirmation and recovery round trips remain unverified; hosted signup/recovery remain fail-closed behind `COSIGN_AUTH_EMAIL_DELIVERY_VERIFIED`. Production SMTP/templates and callback acceptance remain open. The `notification-delivery` Staging Edge Function is deployed with custom worker-secret auth. Its shared secret is stored in Supabase Staging, GitHub Actions, and macOS Keychain; delivery flags and `COSIGN_STAGING_NOTIFICATION_EMAIL_ENABLED` remain off. An authenticated probe returned `503 delivery_not_configured` before claiming jobs, and no email was sent. Controlled Staging inbox acceptance is still required before enabling the scheduler.

## Account export and deletion requests
Web and iOS settings plus owner-authorized account-lifecycle RPCs are implemented in source. The request/export and account-deletion schema migrations through `20261029001300` are applied and ledger-verified in Staging. The retryable Storage, relational-de-identification, and Auth-erasure worker and trusted scheduler were deployed to Staging on 2026-11-04; dedicated secrets and every destructive switch remain absent/off. Web local development can use the exact Staging project from a loopback origin with its explicit preview flag; hosted Staging still requires a trusted HTTPS origin. Export is an explicit field-allowlisted JSON response. Destructive deletion remains unavailable until the retention matrix, provider-disconnection rules, and operations path are reviewed and the separate worker gates are deliberately configured. Production was not changed.

## Push notifications
The iOS client has consent- and OS-permission-gated, owner-scoped APNs token registration, token refresh, account-transfer, foreground reconciliation, pre-signout revocation, and notification-tap routing in source. The server worker, generic deep-link payload, and per-device idempotent retry ledger are deployed to Staging. The ledger stores a token fingerprint rather than a second device token, skips devices already delivered after a partial retry, and removes a dead token only if the owner/device/environment/bundle/token still exactly matches. Migrations `20261022000400_apns_device_registration.sql`, `20261022000500_support_ticket_notifications.sql`, `20261022000600_apns_device_account_switch.sql`, and delivery migration `20261023000100_apns_push_delivery_worker.sql` are applied and verified in non-production Staging. Replacement APNs key `2A38F9VVLF` is configured in Staging for the development environment; the iOS Release build setting now selects Production separately. The former key `THRF8W3RNN` is revoked. Delivery flags and the GitHub schedule variable remain unset. An authenticated probe reached the worker's `delivery_not_configured` gate before claiming jobs; no push was sent. Controlled device acceptance remains open. Web push remains out of scope unless explicitly added.

The exact-deal Brand handoff reader in `20261022000700_brand_contract_card_by_deal.sql` was also applied through the Staging SQL Editor and read back with the expected authenticated-only grants. Its version was reconciled into `supabase_migrations.schema_migrations` before applying the 2026-10-23 Staging migration batch. Production was not touched.

## E-sign/contracts
Founder wants in-app typed signature/initials + date with generated contract. The local lifecycle now persists Brand send, Creator review, typed signature evidence, current contract hashes, audit history, and a separate signed-to-start transition. The private agreement invalidation migration `20261023001200_deal_contract_realtime_invalidation.sql` is applied and ledger-verified in non-production Staging. On 2026-11-03, a live Staging Realtime transport smoke test subscribed the existing synthetic Creator and Brand QA accounts to their own private notification channels and sent the empty `deal_contract_changed` invalidation to both; both clients received it. Read-only owner-scoped queries found no deal shared by those accounts, so the lifecycle-trigger-to-participant path remains unaccepted. No deal or contract rows changed. Contract signing remains hard-off: the migration installs no approved policy row or enabled config. Before enabling, counsel must approve the template, consent wording, accepted signature method and legal sufficiency, and the retention schedule; retention enforcement, approver identity, review reference, and timestamp must be supplied in the privileged policy record. Stripe is a separate pending provider gate. See `Contracts.dealLifecycle` in `docs/27_API_CONTRACTS.md` for the exact RPC/config contract. No hosted DB is to be used to enable this path before review.

## Website hosting/domain
`join-cosign.com` is the registered domain. The founder's current preference is Netlify. The repository uses Next.js App Router, SSR, Route Handlers, middleware/proxy, Server Actions, and image optimization; Netlify's current Next.js adapter documentation lists support for those features, so Vercel is not required. The Netlify project, commercial plan, production HTTPS, and Namecheap DNS are not configured. Confirm the plan and spend limits before deployment. Keep production Auth signup/recovery gated until HTTPS and email callback acceptance are complete.

# INTEGRATIONS_STOP_GATES

## Supabase
Status: planned shared backend. Required for Auth, Postgres, RLS, Storage, Realtime/functions/jobs as selected.

**Agent stop:** if project does not exist or is not connected, tell Razi exactly how to create/select it, install/connect Supabase MCP when useful, and wait. Never invent project URL/keys.

## Apple
Status: account/capabilities may not exist yet.
Needs: Xcode signing team, bundle ID, Sign in with Apple configuration if used, APNs, Associated Domains/universal links, TestFlight/App Store Connect.

**Agent stop:** human Apple account actions.

## Google auth
Status: not assumed configured.
Needs: OAuth clients/callbacks for web/iOS/Supabase.

## TikTok / TikTok Shop
Status: account linking and Shop partner/API access must be verified. TikTok Shop API partner access is explicitly open.

**Allowed before access:** adapters/interfaces, connection UI states, truthful unavailable state, test fixtures clearly marked development-only.

**Forbidden:** production “verified GMV” from fake/local values.

## Meta / Instagram
Status: requires supported OAuth/scopes and Meta approval appropriate to the feature. Meta Ads reporting/permissions must map to real authorized data.

## YouTube / Facebook
Status: provider authorization/scopes to be confirmed for account ownership and available metrics.

## Payments
Status: OPEN, Stripe vs founder’s alternative. Core product builds to `PaymentProvider` interface/state model only until selected.

## Email
Needed for auth verification/recovery, optional legal/transactional notices, support. Provider/domain authentication is open.

## Push notifications
APNs for iOS; web push optional/later unless explicitly scoped. Requires Apple capabilities/keys/certs and server delivery integration.

## E-sign/contracts
Founder wants in-app typed signature/initials + date with generated contract. Final implementation must preserve audit/version evidence and be reviewed for legal sufficiency. Provider/library remains open unless selected.

## Website hosting/domain
Shared public/legal/support site plus authenticated web app. Domain/hosting provider is not locked in this pack. DNS changes are a human stop gate.

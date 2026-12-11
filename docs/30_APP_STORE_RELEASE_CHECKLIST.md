# APP_STORE_RELEASE_CHECKLIST

## Apple account and identifiers
- Paid Apple Developer Program enrollment before TestFlight/App Store release.
- Stable bundle identifier and signing team.
- Sign in with Apple capability if offered.
- Push Notifications/APNs capability.
- Associated Domains for universal links when web domain is live.
- App privacy answers must match actual data practices.

## Product readiness
- No fictional production campaigns/earnings/messages/ratings.
- Keep the signed-out `Explore the app` preview for development and QA. Before beta, verify that it cannot be enabled in either release target: iOS Release defaults the flag to `NO`, and web production hard-disables the route. Product access must require a real account and sign-in (`REL-053`).
- No fake live payment/analytics/signature claims.
- Privacy/Terms/support URLs live and correct.
- A valid `PrivacyInfo.xcprivacy` is bundled and matches actual data collection and required-reason API use; update it before enabling iOS account collection.
- Owner-authorized data export and deletion-request/review flows are implemented in source. The deletion schema migrations through `20261029001300` are applied and ledger-verified in Staging. The retryable Storage, relational de-identification, and Auth-erasure worker and trusted scheduler are deployed to Staging; dedicated secrets and all destructive switches remain absent/off pending retention, provider-disconnection, and operational review. See `docs/31_ACCOUNT_LIFECYCLE_READINESS.md`.
- Support contact staffed/owned.
- Critical failure matrix tests pass.
- Dark/light/accessibility reviewed.
- Review prompt uses system API and positive milestone/cooldown policy.
- Payment/social provider states accurately describe what is live.

## TestFlight
Use staged internal/external testing. Collect crash/feedback/support events without leaking secrets/private content. Test fresh accounts, existing accounts, creator/brand roles, staff permissions, slow/offline networks, notifications, deep links, and account deletion.

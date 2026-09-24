# CURRENT_STATE

## Phase
Foundation projects created; shared backend is verified read-only and its first identity migrations are prepared locally.

## Confirmed project direction
- Native iOS app plus shared website.
- iOS is the only mobile platform in initial scope.
- Shared Supabase backend is the planned source of truth.
- Prototype is reference material only; do not migrate its HTML implementation.
- Current design direction should be preserved at approximately 99% conceptual parity.
- Payment processor remains open.
- TikTok Shop API/partner access remains open.

## Verified environment and repository status (2026-09-23)
- The 38-file documentation pack is version-controlled under `docs/`.
- GitHub authentication and read access to `https://github.com/mrmidastouch/cosign.git` are verified. The remote had no branches at the time of the foundation audit.
- Xcode 27.0, the iOS 27 SDK, Swift 6.1, Node 24, and npm 11 are installed.
- XcodeGen generates `ios/Cosign.xcodeproj` from `ios/project.yml`. The unsigned iOS app compiles for the generic iOS Simulator destination. No simulator device was installed at audit time; no runtime UI test was performed.
- `web/` is a Next.js/TypeScript project. `npm run build` succeeds and prerenders the initial public page.
- The project-scoped Supabase MCP connection is verified against project `hecmarjdbxnconcipnxp`. Its `public` schema and migration history were empty at inspection. OAuth currently grants `projects:read,database:read`; database writes and application keys are not configured.
- Supabase CLI 2.117.0 is pinned in the repository. Two versioned migrations for identity/RLS and atomic creator/brand signup are prepared but not applied remotely. They pass tests in a disposable local PostgreSQL 17 database with a Supabase Auth stand-in. The real Supabase API/Auth integration remains untested.
- Apple signing team, production bundle identifier, provider credentials, payment processor, domain, and final legal text remain unverified or open.
- The referenced walkthrough screenshots and complete logo pack were not present in the provided `COSIGN` documentation folder. Two separate Cosign PNGs from Downloads are used in the web foundation, but screen-level design parity cannot yet be reviewed.

## What works
- iOS project generation and unsigned compilation.
- Website production build and a truthful prelaunch public page.

## Partial only
- The iOS launch view is a foundation placeholder, not approved onboarding or a completed screen.
- The website page is a foundation preview, not the full public route set or authenticated product.
- Neither client has backend persistence, permissions, auth, or cross-device behavior.

## Human setup status
GitHub access is connected. Supabase OAuth succeeded with `projects:read,database:read`; database/function write scopes were not granted. A previous broader scope request was rejected by automatic approval review because it included persistent write access. Do not assume other accounts, provider credentials, domains, Apple Developer enrollment, or deployment infrastructure exist until verified.

## Do now
1. Review and authorize applying the two prepared identity migrations to project `hecmarjdbxnconcipnxp`; grant only the database write scope needed for that operation.
2. Apply the versioned migrations, verify live RLS and signup functions, and then connect iOS/web clients through public application configuration.
3. Obtain the approved walkthrough screenshots and full logo pack before claiming any screen has visual parity.

## Do not do yet
- Do not select/install a payment processor.
- Do not claim live social analytics.
- Do not create production payouts.
- Do not publish legal pages as final legal advice.
- Do not ship Training content that does not exist.
- Do not add widgets or Android.
- Do not present the foundation launch views as completed product features.

## Open blockers
- Supabase database write access for applying the prepared, locally tested migrations; live API/Auth behavior is not yet verified.
- Approved screenshot and full logo-pack access for screen parity review.
- Apple signing and simulator device configuration for device/runtime testing and release.
- Payment processor selection.
- TikTok Shop partner/API access.
- Automatic post tracking/content calendar implementation.
- Final top-two rank names/thresholds for invite-only campaigns.
- Staff/team permission details beyond the staff preview switch decision.
- Final legal copy and payment/legal model.

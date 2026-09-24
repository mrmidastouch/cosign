# CURRENT_STATE

## Phase
Foundation projects created; shared backend connection is the next gate.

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
- A project-scoped Supabase MCP URL is saved in Codex and read-only OAuth completed successfully through `codex mcp login`. The running Codex task has not refreshed its tool catalog, so project access has not yet been verified with a table/schema query. No application keys or live client authentication are configured.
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
GitHub access is connected. Supabase OAuth succeeded with `projects:read,database:read`; Codex must reload to expose the newly configured MCP tools to this task. Database/function write scopes were not granted. Do not assume other accounts, provider credentials, domains, Apple Developer enrollment, or deployment infrastructure exist until verified.

## Do now
1. Reload Codex so the running task can discover the newly configured Supabase MCP server.
2. Verify the intended project and inspect its current schema read-only.
3. Prepare versioned migration/RLS and auth foundations locally. Request project write access only when a concrete migration is ready for review.
4. Obtain the approved walkthrough screenshots and full logo pack before claiming any screen has visual parity.

## Do not do yet
- Do not select/install a payment processor.
- Do not claim live social analytics.
- Do not create production payouts.
- Do not publish legal pages as final legal advice.
- Do not ship Training content that does not exist.
- Do not add widgets or Android.
- Do not present the foundation launch views as completed product features.

## Open blockers
- Supabase tool-catalog refresh and read-only project verification for canonical backend work; write access is not granted.
- Approved screenshot and full logo-pack access for screen parity review.
- Apple signing and simulator device configuration for device/runtime testing and release.
- Payment processor selection.
- TikTok Shop partner/API access.
- Automatic post tracking/content calendar implementation.
- Final top-two rank names/thresholds for invite-only campaigns.
- Staff/team permission details beyond the staff preview switch decision.
- Final legal copy and payment/legal model.

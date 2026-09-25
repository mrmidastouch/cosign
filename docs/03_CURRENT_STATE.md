# CURRENT_STATE

## Phase
Foundation projects created; shared identity and signup migrations are applied to the connected Supabase project.

## Confirmed project direction
- Native iOS app plus shared website.
- iOS is the only mobile platform in initial scope.
- Shared Supabase backend is the planned source of truth.
- Prototype is reference material only; do not migrate its HTML implementation.
- Current design direction should be preserved at approximately 99% conceptual parity.
- Payment processor remains open.
- TikTok Shop API/partner access remains open.

## Verified environment and repository status (2026-09-25)
- The 38-file documentation pack is version-controlled under `docs/`.
- GitHub authentication and read access to `https://github.com/mrmidastouch/cosign.git` are verified. The remote had no branches at the time of the foundation audit.
- Xcode 27.0, the iOS 27 SDK, Node 24, and npm 11 are installed.
- XcodeGen generates `ios/Cosign.xcodeproj` from `ios/project.yml`. The unsigned iOS app compiles for the generic iOS Simulator destination. No simulator device was installed at audit time; no runtime UI test was performed.
- `web/` is a Next.js/TypeScript project. `npm run build` succeeds and prerenders the public landing, creators, brands, and how-it-works pages.
- The project-scoped Supabase MCP connection is verified against project `hecmarjdbxnconcipnxp` with database write access. Three migrations are applied remotely: `20260924141354_identity_foundation`, `20260924141413_begin_signup`, and `20260924145802_restrict_signup_rpc`. The six new public tables have RLS enabled and were empty at verification. Anonymous users cannot execute either signup RPC; authenticated users can.
- The live public API allows anonymous reads of explicit public profile columns. Anonymous `select=*` on profiles is denied because it includes private columns; anonymous reads of audit events and brand workspaces are denied. `scripts/check-anon-api.mjs` reproduces these checks using the publishable key.
- Supabase CLI 2.117.0 is pinned in the repository. All twelve local migrations pass tests in a disposable PostgreSQL 17 database with Supabase Auth and Storage metadata stand-ins. The real Supabase API/Auth and Storage upload flows remain untested.
- The project dashboard shows email Auth enabled with confirmation required; Apple and Google are disabled. The website has Supabase browser/server client utilities and signup RPC calls, but no public signup route is exposed yet.
- The iOS project now pins Supabase Swift 2.55.2 and compiles an identity service for the same signup RPCs. The unsigned generic iOS Simulator build succeeds; no runtime device test has been run.
- The iOS launch placeholder now uses the available Cosign mark and the expanded visual contract's light canvas, logo tile, and text hierarchy. It remains a truthful prelaunch view; Auth actions are not exposed. No Simulator device is installed for runtime or screenshot review, and the final app icon asset is still missing.
- Web and iOS have email Auth service calls that distinguish a returned session from pending confirmation. Web has a PKCE code callback route, but its email template and redirect allowlist are not configured or tested with a real confirmation email. No public screen invokes the flow.
- A fourth migration for typed, owner-private creator and brand onboarding drafts is prepared locally and passes PostgreSQL RLS and revision tests. Web and iOS draft services compile. The migration is not applied to the connected project, so draft persistence is not live.
- A fifth local-only migration adds an index for owner-scoped brand workspace lookup and replaces the two authenticated profile read policies with one equivalent policy while keeping anonymous published reads separate. The disposable PostgreSQL suite passes owner, outsider, and anonymous visibility checks. Neither the fourth nor fifth migration is applied to Supabase.
- A sixth local-only migration defines one canonical campaign record with versioned briefs and separate Shop, UGC, and Meta Ads detail tables. An owner-only RPC creates idempotent drafts with an audit event. RLS hides drafts, private listings, and unpublished versions from public Board reads; a partial unique index enforces one active public listing per brand/type. Published briefs/details are immutable. Typed web and iOS draft-creation calls compile.
- A seventh local-only migration adds owner-only, version-checked, idempotent draft saves for all three campaign types. Each successful save stores a complete new version with its category detail and one audit event. The disposable database suite verifies retries, stale edits, ownership, type matching, invalid input rollback, and unchanged public reads; web and unsigned iOS builds pass. No editor screen invokes the saves; publication and live campaign UI are still absent.
- An eighth local-only migration adds an owner-only, retry-safe pause/resume operation for new campaign applications. It checks the published version and current intake state, writes an audit event, and leaves the campaign listing and published brief visible. Local role, conflict, retry, and public-read tests pass; web and iOS callers compile. No live intake control UI exists yet.
- A ninth local-only migration defines provider-owned creator social-connection records with owner-only reads and no client write path; it does not connect any provider or mark a typed handle as verified. A tenth local-only migration adds version-pinned public-campaign application submission, selected-account records, an own receipt lookup, a brand-only applicant queue, and a private notification outbox. The disposable suite verifies account ownership/platform, intake and closing-date gates, retries, one application per creator/campaign/version, role privacy, revoked-brand-member access, and outbox deduplication. Web and iOS services compile, but no provider is connected, no live campaign can be published, no notification worker delivers events, and no application UI is exposed.
- An eleventh local-only migration adds final creator and brand profile details plus owner-only, revision-checked, retry-safe onboarding completion RPCs. Creator completion requires a provider-verified initial social connection; brand completion requires a verified media record for its logo and validates the work email format without representing that email or business as verified. Optional creator avatars also require a verified media record. Successful completion publishes the profile and freezes the draft. Local authorization, validation, retry, audit, and public-read tests pass; web and iOS calls compile. No provider link or user-facing onboarding flow exists yet, so neither completion path is exposed in the product.
- A twelfth local-only migration creates two private profile image buckets with 5 MB JPEG/PNG/WebP limits, identity-owner upload and preview policies, published-profile read rules, and a retry-safe registration RPC that confirms Storage object ownership before recording a draft-usable path. Web and iOS upload/registration clients compile. Disposable SQL tests cover owner/outsider access, missing or wrong-owner objects, retries, audit, and anonymous visibility before/after publication. Real Storage API upload and signed URL behavior still need hosted verification after migration approval.
- Web and iOS can load one fixed campaign version with its examples and category details: the latest version for brand draft resume or the published version for public reading. Both clients compile, and the database suite checks version visibility through RLS. These client reads have not been exercised against the hosted API because the campaign migrations are not applied there.
- Web and iOS now share the documented onboarding validation limits for identity, campaign types, creator niches/signature/work links, and brand details. Local-only server completion is prepared, but no public onboarding screen is wired yet.
- Signup clients now distinguish creator profile IDs from brand workspace IDs and resolve the brand profile ID through the owner-readable workspace record before draft use. The local migration test verifies that relationship; no live Auth account has exercised it end to end.
- Web and iOS can now load the signed-in owner's creator onboarding identity and brand workspaces from the shared RLS-protected tables for future draft resume. The live schema was checked for the required columns; no real signed-in account has tested this path yet.
- Web and iOS now compile against the existing `user_preferences` table for owner-scoped appearance load/save. The server confirms saves, but no user-facing setting invokes the service yet and no live signed-in account has exercised it.
- Client backend configuration now requires an explicit `development`, `staging`, or `production` environment and matching Supabase project. The iOS app has no default URL/key in its built Info.plist; web's example env file no longer supplies the connected project. The configuration checks pass locally, but a separate development/staging project has not been set up.
- Apple signing team, production bundle identifier, provider credentials, payment processor, domain, and final legal text remain unverified or open.
- The referenced walkthrough screenshots and complete logo pack were not present in the provided `COSIGN` documentation folder. Two separate Cosign PNGs from Downloads are used in the web foundation, but screen-level design parity cannot yet be reviewed.
- The founder supplied a replacement `05_DESIGN_PARITY.md` with 71 detailed reference-screen contracts. Its `design-reference/screenshots/` image set is not in this repository or the supplied `COSIGN` folder, so visual measurements can guide implementation but side-by-side parity remains unverified.
- The four public web previews use the replacement contract's pale lavender canvas, purple CTA range, softer borders, and rounded card family. They have been checked at desktop and phone widths, but they are not marked screenshot-parity complete.

## What works
- iOS project generation and unsigned compilation.
- Website production build and truthful prelaunch landing, creators, brands, and how-it-works pages.
- Web onboarding validation tests and unsigned iOS Simulator compilation.

## Partial only
- The iOS launch view is a design-derived prelaunch placeholder, not approved onboarding or a completed screen.
- The website has four foundation public pages, not the full public route set or authenticated product.
- Neither client has a complete sign-in or signup flow; the new backend records and permissions are not yet exercised end to end by a real account.

## Human setup status
GitHub access and Supabase database writes are connected. Do not assume other accounts, provider credentials, domains, Apple Developer enrollment, or deployment infrastructure exist until verified.

## Do now
1. Exercise real Supabase email Auth and signup RPC behavior end to end in a controlled test account.
2. Apply the nine reviewed local-only migrations when authorized, then complete the role-specific web and iOS flows on the shared backend.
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
- Live API/Auth behavior is not yet verified with a real account.
- The fourth through twelfth production migrations require authorization before they can be applied.
- Campaign publication needs verified Shop product-media storage and a final server validation pass before exposing listings publicly.
- Application account rules need structured multi-account requirements before accepting briefs that ask for several accounts on one deal; provider linking and brand notification delivery are also pending.
- Approved screenshot and full logo-pack access for screen parity review.
- Apple signing and simulator device configuration for device/runtime testing and release.
- Payment processor selection.
- TikTok Shop partner/API access.
- Automatic post tracking/content calendar implementation.
- Final top-two rank names/thresholds for invite-only campaigns.
- Staff/team permission details beyond the staff preview switch decision.
- Final legal copy and payment/legal model.

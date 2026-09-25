# CURRENT_STATE

## Phase
Foundation projects created; all twelve migrations are applied to the connected Supabase project.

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
- The project-scoped Supabase MCP connection is verified against project `hecmarjdbxnconcipnxp` with database write access. All twelve migrations are applied remotely, and `supabase/migrations/` filenames match the live migration versions. The connected project has 21 Cosign public tables and four private operational tables; all have RLS enabled. The public mutation RPCs are executable by authenticated users, not anonymous users.
- The live public API allows anonymous reads of explicit public profile columns. Anonymous `select=*` on profiles is denied because it includes private columns; anonymous reads of audit events and brand workspaces are denied. `scripts/check-anon-api.mjs` reproduces these checks using the publishable key.
- Supabase CLI 2.117.0 is pinned in the repository. All twelve migrations pass tests in a disposable PostgreSQL 17 database with Supabase Auth and Storage metadata stand-ins. The real Supabase API/Auth and Storage upload flows remain untested.
- The project dashboard shows email Auth enabled with confirmation required; Apple and Google are disabled. The website has Supabase browser/server client utilities and signup RPC calls, but no public signup route is exposed yet.
- The iOS project now pins Supabase Swift 2.55.2 and compiles an identity service for the same signup RPCs. The unsigned generic iOS Simulator build succeeds; no runtime device test has been run.
- The iOS launch placeholder now uses the available Cosign mark and the expanded visual contract's light canvas, logo tile, and text hierarchy. It remains a truthful prelaunch view; Auth actions are not exposed. No Simulator device is installed for runtime or screenshot review, and the final app icon asset is still missing.
- Web and iOS have email Auth service calls that distinguish a returned session from pending confirmation. Web has a PKCE code callback route, but its email template and redirect allowlist are not configured or tested with a real confirmation email. No public screen invokes the flow.
- Migrations four and five add typed, owner-private creator and brand onboarding drafts plus an owner lookup index and tighter profile read policies. Web and iOS draft and identity services compile. No public screen exposes draft persistence yet.
- Migrations six through eight define canonical, versioned Shop, UGC, and Meta Ads campaigns with owner draft creation/saving, RLS, immutable published briefs, and retry-safe pause/resume controls for new applications. The disposable suite covers authorization, stale edits, retries, type matching, and public visibility. Web and iOS service calls compile, but no campaign editor, publication path, or live intake UI is exposed.
- Migrations nine and ten define provider-owned social connection records and version-pinned campaign applications, selected-account records, an own receipt lookup, brand-only applicant queues, and a private notification outbox. Local tests cover account ownership/platform, intake and closing-date gates, retries, one application per creator/campaign/version, role privacy, revoked-member access, and outbox deduplication. No provider is connected, no live campaign can be published, no notification worker delivers events, and no application UI is exposed.
- Migration eleven adds final creator and brand profile details plus owner-only, revision-checked, retry-safe onboarding completion RPCs. Creator completion requires a provider-verified initial social connection; brand completion requires a registered logo media record. Optional creator avatars also require a registered media record. Work email is format-checked but not represented as verified. Local authorization, validation, retry, audit, and public-read tests pass; web and iOS calls compile. Neither completion path is exposed in the product yet.
- Migration twelve creates two private profile image buckets with 5 MB JPEG/PNG/WebP limits, identity-owner upload and preview policies, published-profile read rules, and a retry-safe registration RPC that confirms Storage object ownership. Web and iOS upload/registration clients compile. Local SQL tests cover owner/outsider access, missing or wrong-owner objects, retries, audit, and anonymous visibility before/after publication. Hosted Storage API uploads and signed URLs still need testing with real accounts.
- Live schema verification found 21 public and four private Cosign tables, all RLS-enabled; two private Storage buckets; five Cosign Storage object policies; and zero profile, campaign, application, media-record, or Storage-object rows. All twelve migration versions are present. Supabase's security advisor flags the deliberately inaccessible private/audit tables that have RLS without policies and twelve intentional authenticated `SECURITY DEFINER` API functions. The performance advisor reports index and policy efficiency suggestions to review as real query traffic develops.
- Web and iOS can load one fixed campaign version with its examples and category details: the latest version for brand draft resume or the published version for public reading. Both clients compile, and the database suite checks version visibility through RLS. These client reads have not been exercised against the hosted API with a real account.
- Web and iOS now share the documented onboarding validation limits for identity, campaign types, creator niches/signature/work links, and brand details. Server completion is available in the connected project, but no public onboarding screen is wired yet.
- Signup clients now distinguish creator profile IDs from brand workspace IDs and resolve the brand profile ID through the owner-readable workspace record before draft use. The local migration test verifies that relationship; no live Auth account has exercised it end to end.
- After the signup RPC returns, web and iOS now read the saved profile and confirm its role, handle, and display name before treating signup as successful. This catches a retry that returned an existing identity with different details; the form directs the user to reload and resume. Five mocked web service tests cover both roles, matching and mismatched retries, and failed read-back. Hosted authenticated behavior remains untested.
- Web and iOS can now load the signed-in owner's creator onboarding identity and brand workspaces from the shared RLS-protected tables for future draft resume. The live schema was checked for the required columns; no real signed-in account has tested this path yet.
- Web and iOS now resolve role-specific onboarding resume from the owner's live identity, profile publication state, and saved draft. Multiple brand workspaces require an explicit choice; inconsistent completion state is surfaced rather than silently entering a Desk. Six web tests cover the resolver's signed-out, draft, completion, and workspace-boundary paths, and the unsigned generic iOS Simulator build passes. Neither product UI invokes it yet, and no hosted Auth account has exercised it.
- The web client and service functions now use TypeScript types generated from the hosted public schema. The production build passes with typed table and RPC calls. This checked signatures and null handling at compile time; it does not replace hosted Auth or API behavior tests.
- Web and iOS now compile against the existing `user_preferences` table for owner-scoped appearance load/save. The server confirms saves, but no user-facing setting invokes the service yet and no live signed-in account has exercised it.
- Client backend configuration now requires an explicit `development`, `staging`, or `production` environment and matching Supabase project. The iOS app has no default URL/key in its built Info.plist; web's example env file no longer supplies the connected project. The configuration checks pass locally, but a separate development/staging project has not been set up.
- Apple signing team, production bundle identifier, provider credentials, payment processor, domain, and final legal text remain unverified or open.
- The referenced walkthrough screenshots and complete logo pack were not present in the provided `COSIGN` documentation folder. Two separate Cosign PNGs from Downloads are used in the web foundation, but screen-level design parity cannot yet be reviewed.
- The founder supplied a replacement `05_DESIGN_PARITY.md` with 71 detailed reference-screen contracts. Its `design-reference/screenshots/` image set is not in this repository or the supplied `COSIGN` folder, so visual measurements can guide implementation but side-by-side parity remains unverified.
- The four public web previews use the replacement contract's pale lavender canvas, purple CTA range, softer borders, and rounded card family. They have been checked at desktop and phone widths, but they are not marked screenshot-parity complete.
- Reusable web and SwiftUI role-choice screens now follow the replacement contract's narrow column, small wordmark, equal Creator/Brand cards, selected indicator, and single Continue action. The web component was checked in a temporary browser preview at desktop and 390 px phone widths; selection and disabled Continue behavior were verified. The unsigned iOS generic Simulator build passes. These components are not routed into public signup yet, and missing reference screenshots prevent a parity claim.
- Reusable web and SwiftUI appearance-choice screens now show side-by-side miniature Desk previews and full light/dark palettes. Both screens wait for an injected server save to confirm the selected preference before continuing, and display a retryable error if it fails. The web component was checked at desktop and 390 px phone widths, including dark selection and phone overflow; the unsigned iOS generic Simulator build passes. Neither component is mounted in public signup yet, and no real signed-in account has tested the preference service through this screen.
- Separate Creator and Brand identity-entry components now collect name and globally unique Cosign handle on web and iOS. They accept the resolved appearance choice so dark mode carries into this step. They use the existing local validation and await a confirmed create callback before advancing; the native wrappers call the role-specific signup service, while web consumers must inject that service. A duplicate handle and a failed save have visible recovery states. The Creator web form was checked in temporary browser previews at desktop and 390 px phone widths, including empty-field feedback and the dark palette; the unsigned iOS generic Simulator build passes. These components are not routed into public signup, and the signup RPCs still need a live authenticated account test.
- An authenticated web `/onboarding` entry point now connects role choice, owner-scoped resume lookup, saved appearance, and role-specific identity creation through the shared Supabase client. It shows loading, retry, back navigation, and truthful saved/in-progress states. It is unlinked and returns 404 unless `COSIGN_ENABLE_ONBOARDING_PREVIEW=true` is explicitly set with valid backend configuration; the route also requires a server-verified Auth user. The closed and missing-config routes and a mock-service Creator/Brand screen sequence were checked in the browser. The authenticated route has not been exercised with a real account. Later onboarding screens remain unfinished, so this preview gate must stay closed in production.
- The native iOS app now has the corresponding onboarding coordinator behind `COSIGN_ENABLE_ONBOARDING_PREVIEW=YES`. It checks the existing Auth session before showing role, appearance, and identity screens; owner-scoped resume results prevent duplicate identity creation. The default build is configured to show the prelaunch placeholder, and the compiled Info.plist confirms the preview setting is `NO`. The unsigned generic Simulator build passes. No Simulator device or signed-in runtime test has verified the native flow, and the preview setting must remain off for release.
- After role identity creation, both web and iOS now ensure an owner-scoped first onboarding draft exists before showing saved progress. An existing draft and its screen are preserved; a concurrent first insert is reconciled by reading the winning draft. Save responses must confirm the profile, screen, and next revision. Six web service tests cover creation, reuse, concurrent insert, unresolved conflict, unrelated failure, and mismatched server response. No hosted account has exercised this path yet.
- REF-052 makes Brand “About the brand” optional. Web and iOS validation now accept a missing or blank About. Migration thirteen (`20260925093000_brand_about_optional.sql`) makes the final details column nullable and updates completion to store blank text as null; the disposable PostgreSQL suite covers completion, retry, publication, and audit for missing and blank descriptions. The web production build and unsigned iOS generic Simulator build pass. This migration is committed but **not applied to the connected Supabase project** pending separate founder approval under the Supabase stop gate. Until then, the live completion RPC still requires About, and generated TypeScript database types still reflect the live schema. The preview gates remain closed.
- REF-053 also makes the Brand success goal optional. Migration fourteen (`20260925094500_brand_goal_optional.sql`) makes the final goal nullable and normalizes blank text to null, while web and iOS validation allow a missing goal. The disposable PostgreSQL suite covers null/blank completion and retry. This migration is prepared locally but **not applied to the connected Supabase project** pending founder approval; the live completion RPC still requires the goal until it is applied. The generated TypeScript schema types will need regeneration after both migrations are live.
- The gated web onboarding route now opens a Brand business-profile form at `BR-ONB-001` for newly created or resumed single-workspace drafts. It reads the saved Brand name from the owned profile, uploads and registers the required logo before allowing Continue, validates work email, exact years, and industry, and saves optional website/About plus the next screen through the revision-checked draft service. The field selections use the REF-051/052 layout as a provisional adaptation; source screenshots are still missing. The next Brand intent and review screens are not built, and the route remains closed by default. A real authenticated Storage upload and end-to-end draft save have not been exercised yet.
- The native gated onboarding flow now has the corresponding Brand business-profile screen and owner-profile name read. Its Photos picker preserves PNG/JPEG/WebP bytes or converts other supported photos to JPEG, then registers the uploaded logo before the path enters a draft. Both clients retain the same upload plan and registration request for a retry after an uncertain response. The generated iOS project and unsigned generic Simulator build pass without warnings; no installed Simulator/device or live authenticated Storage test has exercised this screen.
- The gated web flow also has `BR-ONB-002` campaign intent with exactly TikTok Shop, UGC, and Meta Ads choices and an optional success goal. It writes the next revision and advances to the review placeholder only after the server confirms `BR-ONB-003`. No live account has exercised this path.
- The gated iOS flow now also resumes and saves `BR-ONB-002` campaign intent, with the same three campaign types, optional goal, revision confirmation, and Back behavior. The unsigned generic Simulator build passes. Brand review and completion remain unexposed on both clients, and neither intent screen has been exercised with a real account or compared with the missing reference screenshot.

## What works
- iOS project generation and unsigned compilation.
- Website production build and truthful prelaunch landing, creators, brands, and how-it-works pages.
- Web onboarding validation tests and unsigned iOS Simulator compilation.
- Web onboarding resume tests against mocked server results.

## Partial only
- The iOS launch view is a design-derived prelaunch placeholder, not approved onboarding or a completed screen.
- The website has four foundation public pages, not the full public route set or authenticated product.
- Neither client has a complete sign-in or signup flow; the new backend records and permissions are not yet exercised end to end by a real account.

## Human setup status
GitHub access and Supabase database writes are connected. Do not assume other accounts, provider credentials, domains, Apple Developer enrollment, or deployment infrastructure exist until verified.

## Do now
1. Exercise real Supabase email Auth and signup RPC behavior end to end in a controlled test account.
2. Complete role-specific web and iOS flows on the shared backend, starting with controlled hosted Auth and Storage tests.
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

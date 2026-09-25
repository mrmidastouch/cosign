# Cosign

Native iOS app and shared website for creator and brand work. Product decisions and implementation contracts are in [docs](docs/README.md). Read the decision ledger and relevant subsystem specifications before changing product behavior.

## Repository status

This repository is in the foundation phase. The first twelve versioned migrations are applied to Supabase project `hecmarjdbxnconcipnxp`; migrations thirteen through nineteen are tested locally and await separate production approval. The client signup flows, payments, and provider integrations are not live.

## iOS

The Xcode project is generated from `ios/project.yml` with XcodeGen:

```sh
cd ios
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Cosign.xcodeproj -scheme Cosign -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The bundle identifier in the project is provisional. Signing, the release identifier, and the final app icon require the Apple and asset setup gates in the documentation.

The native project pins the official Supabase Swift SDK and builds an identity service for the same signup operations as web. The generated app has **no default Supabase URL or key**. Supply `COSIGN_BACKEND_ENVIRONMENT` (`development`, `staging`, or `production`), `COSIGN_SUPABASE_URL`, and `COSIGN_SUPABASE_PUBLISHABLE_KEY` as Xcode build settings for a configured build. A client service throws a configuration error if these are missing or the project does not match the named environment. Only the connected project `hecmarjdbxnconcipnxp` may be labeled `production`; local and staging builds require their own backend. The design-derived prelaunch view uses the available Cosign mark but does not expose unfinished authentication or onboarding actions.

Both clients have email signup, sign-in, and sign-out service calls. Signup distinguishes a confirmed session from a pending email confirmation. The calls are not wired to public screens yet; redirect URLs, callback handling, and the full onboarding flow must be completed before they are exposed.
The web app includes a PKCE code callback at `/auth/callback`. Its email template and redirect allowlist still need configuration, and the callback has not been exercised with a real confirmation email.
Both clients have helpers for the documented onboarding field limits. Identity signup calls use those checks, but draft review is not yet wired to a screen. The database and future authenticated completion operation remain authoritative.

## Web

The shared website starts in `web/`:

```sh
cd web
npm ci
npm run build
npm run test:onboarding
npm run test:resume
npm run dev
```

The current public landing, creators, brands, and how-it-works pages are foundation previews. They do not offer signup or claim that campaigns, analytics, payments, or provider integrations are live. Authenticated routes will use the same Supabase project as iOS.

Browser/server Supabase client utilities and role-specific signup calls are present in `web/src/lib/supabase/`. Copy `web/.env.example` to ignored `web/.env.local` and set the backend environment, URL, and **publishable** key explicitly. Development/staging cannot point to the connected production project, and production must point to it. Never use a secret or service-role key in a browser variable. The public site intentionally does not expose signup until the complete onboarding flow is verified.

## Database

The Supabase CLI is pinned in the root `package.json`; migrations live in `supabase/migrations/`. The first twelve migrations are applied to the connected project. Their filenames match the live migration history verified in the Supabase dashboard on 2026-09-25. Migrations thirteen through twenty are prepared and tested locally, but have not been approved or applied to the hosted project. The first three establish private creator and brand identity and authenticated signup RPCs. The next two add private onboarding drafts and tighten profile access.

The campaign migrations define versioned Shop, UGC, and Meta Ads briefs, owner draft creation and saves, application intake controls, provider-owned social connection records, and version-pinned applications with a private notification outbox. Migrations eleven and twelve add role-specific onboarding completion and private profile-media Storage buckets with owner upload and published-profile read policies. The eight prepared migrations make Brand About and success goal optional, require trusted work-email proof before Brand completion, verify Shop product images, add safe public Board-card and detail readers, align direct campaign RLS with Brand publication, and provide a paginated owner/member Brand Campaigns list. The disposable PostgreSQL suites cover authorization, retries, revisions, and public visibility; they can be run with `COSIGN_TEST_DATABASE_URL='...' npm run db:test:identity` and `COSIGN_TEST_DATABASE_URL='...' npm run db:test:campaign` against an empty test database.

The live dashboard migration history confirms all twelve hosted versions. Earlier schema checks confirmed RLS on every Cosign table, two private 5 MB image buckets, five Storage object policies, and authenticated-only access to mutation RPCs. The Supabase MCP OAuth refresh currently fails. The hosted Auth/signup, campaign, and Storage upload paths have not been exercised with a real account. The gated web onboarding, Creator Board, and Brand Campaigns previews use prepared services but remain closed by default. Provider linking, campaign publication, notification delivery, and complete onboarding UI remain to be built.

The web Supabase clients use `web/src/lib/supabase/database.types.ts`, generated from the connected project's public schema. Regenerate it after applying database migrations and check the web build to catch changed table and RPC signatures.

The creator signup RPC returns a profile ID. The brand signup RPC returns a workspace ID; both client identity services also resolve its associated profile ID for brand draft persistence. This relationship is covered by the disposable database test, but has not been exercised with a real Supabase Auth account.
Both clients can load the signed-in owner's creator identity and owned brand workspaces to choose the right role-specific draft after a device or session change. The query relies on the existing RLS rules and is not yet connected to a public screen.
Both clients now resolve onboarding resume from those server records: an incomplete identity returns its saved draft and screen, a completed identity opens the matching role, and multiple brand workspaces require an explicit choice. The web resume tests cover signed-out, saved-draft, completion, and workspace-boundary cases. No public UI invokes the resolver yet, and it has not been exercised with a real hosted Auth account.
Both clients also have owner-scoped appearance preference services backed by the already-applied `user_preferences` table. Appearance selection is not yet exposed to users.

The foundation tests run against an **empty, disposable** PostgreSQL database. They create a local stand-in for Supabase Auth, then test handle collisions, signup retries, audit events, draft revision and role boundaries, and access for visitors, owners, members, revoked members, and outsiders. They do not replace a full Supabase integration test.

```sh
npm ci
COSIGN_TEST_DATABASE_URL='host=/path/to/socket port=5432 dbname=empty_cosign_test' npm run db:test:identity
```

Do not run the local Auth stand-in (`supabase/tests/local_auth_stub.sql`) against a Supabase project.

With a configured `web/.env.local`, run a read-only anonymous API smoke test against the connected project:

```sh
node --env-file=web/.env.local scripts/check-anon-api.mjs
```

It checks that only explicit public profile columns are readable. A `select=*` request is denied because it includes private profile columns. It also checks that anonymous users cannot read audit events or brand workspaces.

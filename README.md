# Cosign

Native iOS app and shared website for creator and brand work. Product decisions and implementation contracts are in [docs](docs/README.md). Read the decision ledger and relevant subsystem specifications before changing product behavior.

## Repository status

This repository is in the foundation phase. Three versioned identity and signup migrations have been applied to Supabase project `hecmarjdbxnconcipnxp` and verified against its migration history. The client signup flows, payments, and provider integrations are not live.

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
npm run dev
```

The current public landing, creators, brands, and how-it-works pages are foundation previews. They do not offer signup or claim that campaigns, analytics, payments, or provider integrations are live. Authenticated routes will use the same Supabase project as iOS.

Browser/server Supabase client utilities and role-specific signup calls are present in `web/src/lib/supabase/`. Copy `web/.env.example` to ignored `web/.env.local` and set the backend environment, URL, and **publishable** key explicitly. Development/staging cannot point to the connected production project, and production must point to it. Never use a secret or service-role key in a browser variable. The public site intentionally does not expose signup until the complete onboarding flow is verified.

## Database

The Supabase CLI is pinned in the root `package.json`; migrations live in `supabase/migrations/`. The first two migrations define private creator and brand identity, access rules, and authenticated signup entry points. A third migration removes the hosted project's default anonymous `EXECUTE` grant from both signup functions. All three are applied to the connected project; their filenames match the live migration versions.

A fourth migration prepares separate, typed creator and brand onboarding drafts with owner-only RLS, revision numbers, and unpublished-only writes. It is **local only** pending authorization to apply another production migration. Web and iOS draft services compile against its contract but are not exposed by the current screens.

A fifth local-only migration adds a covering index for owned brand workspace lookup and keeps anonymous published-profile reads separate from the authenticated public-or-owner rule. The full disposable PostgreSQL suite checks the resulting RLS behavior. Neither migration is applied to the connected project.

A sixth local-only migration prepares canonical versioned campaign records, type-specific Shop/UGC/Meta Ads details, a retry-safe owner draft RPC, and public-versus-private RLS. Published versions cannot be edited in place. Typed web and iOS calls compile but no screen invokes them. It is not applied to the connected project. The campaign test suite runs after the identity suite on an empty disposable database with `COSIGN_TEST_DATABASE_URL='...' npm run db:test:campaign`.

A seventh local-only migration adds owner-authorized, retry-safe saves for complete Shop, UGC, and Meta Ads draft snapshots. Each save advances the version and writes category details and one audit event atomically; stale versions and changed retries fail. Public readers still see only the published version. Web and iOS services compile against the contract, but no editor screen invokes them and the migration is not applied to the connected project. The same campaign test suite covers all three save operations.

Web and iOS also have category-specific snapshot loaders that use one selected campaign version throughout the brief, example, and detail reads. They can request the latest draft or the public published version under the campaign RLS rules. The hosted API path awaits the local-only migrations.

An eighth local-only migration adds audited, retry-safe pause/resume controls for new campaign applications. Pausing intake does not hide the published listing or alter active campaign work. Web and iOS callers compile; no screen invokes the control yet. The campaign test suite verifies its state and access rules in a disposable database.

Ninth and tenth local-only migrations prepare server-owned social connection records and version-pinned public campaign applications. A creator can submit once per published campaign version using eligible provider-verified account records, and reconcile an unknown result through a narrow receipt lookup. Active brand members can inspect the applicant queue and only the accounts selected for it. A private outbox records one new-applicant notification intent without claiming delivery. No provider connection, publication flow, notification worker, or application screen is live; web and iOS service calls compile and the disposable database suite covers the authorization and retry rules.

An eleventh local-only migration prepares role-specific onboarding completion. It validates the current draft revision, requires a provider-verified connection for creators and verified media records for required brand logos or optional creator avatars, writes finalized public profile details and one audit event, and makes completion retries safe. Brand work email is stored as unverified contact data. Web and iOS service calls compile; provider linking, user-facing completion screens, and production migration approval are still pending.

A twelfth local-only migration prepares private creator and brand image buckets, owner-scoped uploads, published-profile reads, and a retry-safe server check that registers only a Storage object owned by the caller. Web and iOS image upload clients compile. The disposable database suite verifies SQL access rules; real Storage API uploads and signed previews remain untested until the migration is approved and applied.

The creator signup RPC returns a profile ID. The brand signup RPC returns a workspace ID; both client identity services also resolve its associated profile ID for brand draft persistence. This relationship is covered by the disposable database test, but has not been exercised with a real Supabase Auth account.
Both clients can load the signed-in owner's creator identity and owned brand workspaces to choose the right role-specific draft after a device or session change. The query relies on the existing RLS rules and is not yet connected to a public screen.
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

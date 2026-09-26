# Cosign

Cosign is a creator and brand work platform with a native iOS app, a shared website, and one Supabase backend. The founder-approved product rules and screen specifications live in [`docs/`](docs/README.md); read [`docs/01_AGENTS.md`](docs/01_AGENTS.md) before changing product behavior.

## Project status

This repository is **not launch-ready**. It contains a tested foundation and substantial gated product flows:

- The hosted Supabase project `hecmarjdbxnconcipnxp` is verified through migration 41. Migrations 42–43 add Creator friend connections and private friend chat locally; they have not been applied to the hosted project and their preview gate stays off.
- All 43 migration suites pass on a disposable PostgreSQL 17 database, including private access checks and the application-capacity concurrency check.
- The web app has 135 passing service and validation tests, passes TypeScript and production builds, and its read-only public API smoke check confirms private-table denials.
- The unsigned iOS app builds for the generic Simulator destination. Simulator runtime testing, Apple signing, and screenshot-based design review have not been completed.
- GitHub Actions runs the disposable PostgreSQL migration/race suite, web tests/typecheck/production build, and unsigned iOS Simulator build on changes to `codex/foundation`; the first hosted run has not yet completed.
- Product routes that depend on unhosted migrations or unverified setup remain disabled by default. Do not enable them for production until their hosted schema, real-account behavior, and release checks pass.

Hosted email signup, onboarding, campaign storage uploads, and migration-backed product flows still need real-account verification. The Creator Community now includes local friend search, requests, profiles, blocking, private reports, and private one-to-one messages with in-app alerts. Circles, shared analytics, native parity, push/email alerts, and the operator review queue remain unfinished. The Supabase MCP connection is currently connected in this Codex task to Cosign (`hecmarjdbxnconcipnxp`); no reconnection is needed right now. If it expires, open the project-scoped [Supabase MCP link](https://mcp.supabase.com/mcp?project_ref=hecmarjdbxnconcipnxp&features=docs%2Caccount%2Cdatabase%2Cdebugging%2Cdevelopment%2Cfunctions%2Cbranching), select Codex, sign into Supabase if prompted, authorize access to the Cosign project, then return to this task and say “done”.

Other launch gates include verified Brand work email, social-provider access, push/email delivery, approved reference screenshots and logo assets, a configured site domain, Apple Developer setup, final legal copy, and the payment processor/legal model. Do not claim these are live or decide open business questions in code.

## Web

```sh
cd web
npm ci
npm run typecheck
npm run build
node --experimental-strip-types --test tests/*.test.mjs
npm run dev
```

The full web test command runs the `.mjs` tests directly with Node 24. Keep the onboarding, Auth, campaign, inbox, and deal preview flags off until their prerequisites are verified. Configure local Supabase values in the ignored `web/.env.local` using a development or staging project; the browser must use a publishable key, never a service-role key. See [`web/.env.example`](web/.env.example).

## Database tests

Use a new, empty, disposable PostgreSQL 17 database. The migration tests install local stand-ins for Supabase Auth and Storage metadata; never run these tests against a Supabase project or any database with data you need.

```sh
COSIGN_TEST_DATABASE_URL='postgresql://user:password@localhost:5432/empty_cosign_test' npm run db:test:campaign
```

`db:test:campaign` runs the identity and campaign suites through migration 43, then tests a concurrent application-capacity race. `db:test:identity` runs the smaller identity-only suite. `scripts/check-anon-api.mjs` is a read-only hosted smoke check; run it only with the intended project's URL and publishable key:

```sh
node --env-file=web/.env.local scripts/check-anon-api.mjs
```

## iOS

The Xcode project is generated from `ios/project.yml` with XcodeGen:

```sh
cd ios
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Cosign.xcodeproj -scheme Cosign -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The bundle identifier is provisional. Build settings require an explicit backend environment, Supabase URL, and publishable key for configured builds. Never put the service-role key in iOS or browser code. Signing, Apple capabilities, production bundle registration, and TestFlight require the Apple-account setup described in [`docs/01_AGENTS.md`](docs/01_AGENTS.md).

## Working rules

- Follow the decision ledger, current state, security and privacy contracts, and design-parity specification in `docs/`.
- Keep server authorization and RLS authoritative; never replace them with hidden controls or client-only state.
- Do not invent provider verification, live metrics, payouts, signatures, legal terms, or successful API actions.
- Add migrations instead of manually changing hosted schema. Apply production changes only to the confirmed Cosign project after the required approval and schema/history checks.
- Keep `docs/03_CURRENT_STATE.md` accurate as work is verified.

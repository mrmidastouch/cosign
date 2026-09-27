# Cosign

Cosign is a creator and brand work platform with a native iOS app, a shared website, and one Supabase backend. The founder-approved product rules and screen specifications live in [`docs/`](docs/README.md); read [`docs/01_AGENTS.md`](docs/01_AGENTS.md) before changing product behavior.

## Project status

This repository is **not launch-ready**. It contains a tested foundation and substantial gated product flows:

- A read-only Supabase MCP check on 2026-09-26 confirmed the intended project and hosted migration history through migration 41. Migrations 42–56 are local only; the earlier production authorization covered 4–12, so dependent feature gates remain off. The refreshed MCP connection was used read-only; no hosted settings or schema were changed.
- Supabase Auth currently has email signup and email confirmation enabled, Apple and Google providers disabled, Site URL set to `http://localhost:3000`, and no redirect URLs in the allowlist. The local demo runs on port 3001, so email confirmation cannot yet return to the demo. Do not add a production redirect or enable sign-in providers without the required owner approval and provider credentials.
- The complete local PostgreSQL 17 migration suite through 56 and the application-capacity race test passed on 2026-09-26 using a disposable cluster configured for mmap shared memory. The last fully green hosted CI run, [36230641887](https://github.com/mrmidastouch/cosign/actions/runs/36230641887), covered migrations 42–52; a later run did not start because GitHub reported an Actions billing/spending-limit problem.
- The web app has a single `npm test` command for its Node and onboarding/auth/profile test suites, plus separate TypeScript and production-build checks. Auth contrast regression checks cover light/dark text, field and button boundaries, and focus visibility. Public routes have page-specific share metadata, sitemap and crawler rules; absolute URLs require a trusted `COSIGN_SITE_ORIGIN` at build time.
- The shared `Cosign Demo` Xcode scheme builds and runs on the iPhone 18 Pro Simulator. The first introduction slide, signed-out entry, and read-only Creator/Brand app tour have been visually checked there. VoiceOver, real-account acceptance, Apple signing, and full screenshot-based design review remain open.
- Product routes that depend on unhosted migrations or unverified setup remain disabled by default. Do not enable them for production until hosted schema, controlled-account behavior, and release checks pass.

Hosted email signup, onboarding, media, campaign, deal, and notification flows still need controlled-account acceptance. The local Creator Community, Circles, support/report review, contract drafts, profile editors, and rank screens are implemented but gated where their migrations or operator setup are not hosted.

Other launch gates include verified Brand work email, social-provider access, push/email delivery, approved reference screenshots and logo assets, a configured site domain, Apple Developer setup, final legal copy, and the payment processor/legal model. Do not claim these are live or decide open business questions in code.

## Web

```sh
cd web
npm ci
npm test
npm run typecheck
npm run build
npm run dev
```

The full web test command runs the `.mjs` suite and compiles the onboarding, resume, signup, draft, and public-profile contract tests. Keep the onboarding, Auth, campaign, inbox, and deal preview flags off until their prerequisites are verified. Configure local Supabase values in the ignored `web/.env.local` using a development or staging project; the browser must use a publishable key, never a service-role key. See [`web/.env.example`](web/.env.example).

## Database tests

Use a new, empty, disposable PostgreSQL 17 database. The migration tests install local stand-ins for Supabase Auth and Storage metadata; never run these tests against a Supabase project or any database with data you need.

```sh
COSIGN_TEST_DATABASE_URL='postgresql://user:password@localhost:5432/empty_cosign_test' npm run db:test:campaign
```

`db:test:campaign` runs the identity, campaign, product, and security-definer suites through migration 56, then tests a concurrent application-capacity race on the disposable database. `db:test:identity` runs the smaller identity-only suite. `scripts/check-anon-api.mjs` is a read-only hosted smoke check; run it only with the intended project's URL and publishable key:

```sh
node --env-file=web/.env.local scripts/check-anon-api.mjs
```

## iOS

To see the current app without an account, open [`ios/Cosign.xcodeproj`](ios/Cosign.xcodeproj) in Xcode, select **Cosign Demo** and an iPhone Simulator, then press **Run**. The Demo scheme opens directly into the read-only Creator tour; use **Back to sign in** to return to the signed-out screen. The tour lets you switch between Creator and Brand tabs; it labels example content and does not save or send anything. The demo launch argument exists only in this development scheme; release builds do not include this accountless entry. Real signup and authenticated workspaces stay closed until hosted confirmation and account checks pass.

The `Cosign Demo` scheme includes a UI regression test for both intro slides, opening the demo, switching workspaces, and returning without repeating the introduction. In Xcode, choose **Product → Test** (⌘U) to run it.

To see the website locally, run `npm run dev -- --port 3001` from `web/` and open `http://127.0.0.1:3001/demo`. The web demo also switches between Creator and Brand and needs no account.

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

# Cosign

Cosign is a creator and brand work platform with a native iOS app, a shared website, and one Supabase backend. The founder-approved product rules and screen specifications live in [`docs/`](docs/README.md); read [`docs/01_AGENTS.md`](docs/01_AGENTS.md) before changing product behavior.

## Project status

This repository is **not launch-ready**. It contains a tested foundation and substantial gated product flows:

- A read-only Supabase MCP check on 2026-09-28 confirmed the intended project and hosted migration history through migration 41. Migrations 42–56 and the newer local Creator/Brand role-guard migration (`20260928022503`) remain unapplied; the earlier production authorization covered 4–12 only. The refreshed MCP connection was used read-only; no hosted settings or schema were changed.
- Hosted Supabase Auth has email signup and email confirmation enabled, Apple and Google providers disabled, Site URL set to `http://localhost:3000`, and an empty redirect allowlist. Production sign-in remains gated until the approved site origin, redirects, and confirmation mail are configured. The separate local Supabase config now allows loopback web callbacks and the provisional iOS callback for development only.
- The local PostgreSQL 17 migration suite through 56 and application-capacity race test passed on 2026-09-26 using a disposable cluster configured for mmap shared memory. That run predates the new role-guard migration and concurrent role/handle race tests; their shell wiring passes syntax checks, but SQL execution has not been verified locally because no PostgreSQL service or Podman VM is available (only 2.8 GiB is free on the data volume). The last fully green hosted CI run, [36230641887](https://github.com/mrmidastouch/cosign/actions/runs/36230641887), covered migrations 42–52; later CI runs did not start because GitHub reported an Actions billing/spending-limit problem.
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

The full web test command runs the `.mjs` suite and compiles the onboarding, resume, signup, draft, and public-profile contract tests. Keep the onboarding, Auth, campaign, inbox, and deal preview flags off for hosted environments until their prerequisites are verified. The signed-out website demo also requires `COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW=true`; use this only in local or explicitly opted-in review environments, and keep it false for beta. Configure local Supabase values in the ignored `web/.env.local`; the browser must use a publishable key, never a secret or service-role key. See [`web/.env.example`](web/.env.example).

### Local email-auth development

This flow uses a disposable Supabase stack on your Mac. It does not change the hosted Cosign project and does not send real email.

1. Install a Docker-compatible runtime and the Supabase CLI. Supabase documents Docker Desktop and OrbStack for macOS. From the repository root, run `npx supabase start`.
2. Copy the local API URL and **publishable** key printed by the CLI into `web/.env.local` (copy `web/.env.example` first). Use `NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321`, `NEXT_PUBLIC_COSIGN_BACKEND_ENV=development`, and `COSIGN_SITE_ORIGIN=http://127.0.0.1:3000`. Set `COSIGN_ENABLE_ONBOARDING_PREVIEW=true` and `COSIGN_ENABLE_EMAIL_AUTH_PREVIEW=true`; enable recovery only when testing password resets. Leave unrelated feature flags false.
3. Run the website from `web/` with `npm run dev` and open `http://127.0.0.1:3000/auth?mode=signup`. Enter a disposable test address and password. Local confirmations are captured in the local email inbox at `http://127.0.0.1:54324`; open the confirmation message there and follow its link back to the website.
4. Use `http://127.0.0.1:3001` only when intentionally running the second local web port; it is separately allowlisted. To retain the signed-out product tour during local review, set `COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW=true` in ignored `web/.env.development.local`. The local Auth config also allows the provisional `com.example.cosign://auth/**` callback declared by the iOS Preview build.

The Supabase CLI prints both a publishable key and a secret key. Only the `sb_publishable_…` value belongs in the web or iOS client. Never copy a secret key, `service_role` key, or database password into either app. Local Auth callbacks are configured in [`supabase/config.toml`](supabase/config.toml); restart the local stack with `npx supabase stop` followed by `npx supabase start` after changing that file.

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

The `Cosign Demo` scheme includes a UI regression test for both intro slides, the immediate transition to account access, the unavailable signup explanation, Creator and Brand destinations, and returning without repeating the introduction. In Xcode, choose **Product → Test** (⌘U) to run it.

To see the website locally, enable the accountless demo flag in `web/.env.development.local`, run `npm run dev -- --port 3001` from `web/`, and open `http://127.0.0.1:3001/demo`. The web demo also switches between Creator and Brand and needs no account.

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

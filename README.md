# Cosign

Cosign is a creator and brand work platform with a native iOS app, a shared website, and one Supabase backend. The founder-approved product rules and screen specifications live in [`docs/`](docs/README.md); read [`docs/01_AGENTS.md`](docs/01_AGENTS.md) before changing product behavior.

## Project status

This repository is **not launch-ready**. It contains a tested foundation and substantial gated product flows:

- A read-only Supabase dashboard check on 2026-09-29 confirmed the healthy `main` production project `hecmarjdbxnconcipnxp` and hosted migration history through migration 41 (`deal_deliverable_submissions`). Migrations 42–59 remain local only, including the Creator/Brand role guard (`20260928022503`), Staff access (`20260928185852`), and active-Staff authorization (`20260928190000`). Razi approved applying migrations 42–59. A fresh project-scoped Codex OAuth login completed, but the already-running task's Supabase MCP tools still return “MCP authentication required”; no hosted schema or configuration has changed. Fully quit and reopen Codex, reopen this task, then verify hosted schema and migration history immediately before applying the approved migrations. Supabase notes that an MCP client may need restarting after authorization.
- [GitHub Actions run #183](https://github.com/mrmidastouch/cosign/actions/runs/36526694416) for `ea0665d` failed before any steps started; the `ios`, `database`, and `web` jobs all ended without steps. GitHub reports a recent account payment failure or that the Actions spending limit must be increased. Local web and iOS checks pass, but hosted CI remains blocked until the account owner resolves the billing setting.
- Production signup and authenticated acceptance remain gated until a trusted HTTPS site origin, Supabase confirmation/recovery redirects and email templates are configured and tested with controlled Creator and Brand accounts. Local Supabase callbacks are configured for development only.
- The founder's domain, hosting, and account-setup steps are in [`docs/34_DOMAIN_AND_AUTH_LAUNCH_STEPS.md`](docs/34_DOMAIN_AND_AUTH_LAUNCH_STEPS.md). A purchased domain is needed before hosted signup and the public beta, not for local demos or continued implementation.
- The full local PostgreSQL 17 migration suite through migration 59 passed on 2026-09-28, including application-capacity, cross-role signup, Staff-role, and case-insensitive handle race tests. This is local verification; the approved migrations 42–59 still need application, hosted schema verification, and controlled-account acceptance.
- Web regression suites, TypeScript checking, and the optimized production build pass. Automated appearance checks cover light and dark states across public/auth pages and major workspace flows; this is not a complete manual accessibility certification. Public routes have page-specific share metadata, sitemap and crawler rules; absolute URLs require a trusted `COSIGN_SITE_ORIGIN` at build time.
- The shared `Cosign Demo` Xcode scheme and UI regression pass on iPhone 18 Pro and iPhone 17e simulators in Light and Dark. VoiceOver, controlled-account acceptance, Apple signing, and full screenshot-based design review remain open.
- Product routes that depend on unhosted migrations or unverified setup remain disabled by default. The accountless tour is for local QA only: the iOS Release configuration defaults it off, and the web forcibly disables it in production even if its preview flag is accidentally enabled.

Hosted email signup, onboarding, media, campaign, deal, and notification flows still need controlled-account acceptance. Creator Community, Circles, support/report review, contract drafts, profile editors, and rank screens are implemented locally but gated where their migrations, provider setup, or operator readiness are not verified.

Other launch gates include a production domain and DNS, verified Brand work email, social-provider access, push/email delivery, approved reference screenshots and logo assets, Apple Developer setup, final legal copy, and the payment processor/legal model. Do not claim these are live or decide open business questions in code.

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

`db:test:campaign` runs the identity, campaign, product, and security-definer suites through migration 59, then tests a concurrent application-capacity race on the disposable database. `db:test:identity` runs the smaller identity-only suite. `scripts/check-anon-api.mjs` is a read-only hosted smoke check; run it only with the intended project's URL and publishable key:

```sh
node --env-file=web/.env.local scripts/check-anon-api.mjs
```

## iOS

To see the current app without an account, open [`ios/Cosign.xcodeproj`](ios/Cosign.xcodeproj) in Xcode, select **Cosign Demo** and an iPhone Simulator, then press **Run**. The Demo scheme opens directly into the read-only Creator tour; use **Back to sign in** to return to the signed-out screen. The tour lets you switch between Creator and Brand tabs; it labels example content and does not save or send anything. The demo launch argument exists only in this development scheme; release builds do not include this accountless entry.

To connect Xcode's **Cosign Demo** sign-in to the same Supabase project as the website, run `python3 ios/scripts/configure-local-backend.py` from the repository root. It copies only the website's public publishable key and approved project URL into a gitignored Xcode config. The sign-in screen can then use the shared backend; this does not enable signup or password recovery, create an account, or change hosted settings. Signup and authenticated workspaces stay closed until hosted confirmation and account checks pass. A clean checkout without the local config remains disconnected by default.

The `Cosign Demo` scheme includes a UI regression test for both intro slides, the immediate transition to account access, the unavailable signup explanation, Creator and Brand destinations, and returning without repeating the introduction. In Xcode, choose **Product → Test** (⌘U) to run it.

To see the website locally, enable the accountless demo flag in `web/.env.development.local`, run `npm run dev -- --port 3001` from `web/`, and open `http://127.0.0.1:3001/demo`. The web demo also switches between Creator and Brand and needs no account.

The Xcode project is generated from `ios/project.yml` with XcodeGen:

```sh
cd ios
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Cosign.xcodeproj -scheme Cosign -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The bundle identifier is provisional. Xcode's local Preview and Release builds can read the website's public backend configuration from the ignored `ios/Cosign/Config/Supabase.local.xcconfig`; CI and clean checkouts stay empty and fail closed. Never put a Supabase secret or service-role key in iOS or browser code. Signing, Apple capabilities, production bundle registration, and TestFlight require the Apple-account setup described in [`docs/01_AGENTS.md`](docs/01_AGENTS.md).

## Working rules

- Follow the decision ledger, current state, security and privacy contracts, and design-parity specification in `docs/`.
- Keep server authorization and RLS authoritative; never replace them with hidden controls or client-only state.
- Do not invent provider verification, live metrics, payouts, signatures, legal terms, or successful API actions.
- Add migrations instead of manually changing hosted schema. Apply production changes only to the confirmed Cosign project after the required approval and schema/history checks.
- Keep `docs/03_CURRENT_STATE.md` accurate as work is verified.

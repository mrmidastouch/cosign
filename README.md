# Cosign

Cosign is a creator and brand work platform with a native iOS app, a shared website, and one Supabase backend. The founder-approved product rules and screen specifications live in [`docs/`](docs/README.md); read [`docs/01_AGENTS.md`](docs/01_AGENTS.md) before changing product behavior.

## Project status

This repository is **not launch-ready**. It contains a tested foundation and substantial product flows, with external account setup and real-user acceptance still outstanding:

- With the founder's explicit approval, migrations 42–60 have been applied to the healthy production project `hecmarjdbxnconcipnxp`. Hosted migration history now ends at `20260930000556`; hosted schema, Staff access restrictions, and migration history were verified afterward. The new Staff tables are empty, and no Auth settings or user accounts were changed. See [`docs/03_CURRENT_STATE.md`](docs/03_CURRENT_STATE.md) for the verification details.
- On 2026-09-30, the fresh PostgreSQL 17.11 disposable migration/security suite passed through migration 60, including username and signup/application race checks. The full web suite (381 checks), TypeScript, and optimized production build passed; the iPhone 18 Pro Light/Dark onboarding/workspace UI test passed 1/1, as did the unsigned arm64 iOS Release Simulator build. See [`docs/03_CURRENT_STATE.md`](docs/03_CURRENT_STATE.md) for scope and limitations.
- GitHub Actions runs [36661777727](https://github.com/mrmidastouch/cosign/actions/runs/36661777727), [36661896915](https://github.com/mrmidastouch/cosign/actions/runs/36661896915), and [36662196283](https://github.com/mrmidastouch/cosign/actions/runs/36662196283) failed before any job steps because the repository owner's account has a payment issue or exhausted Actions spending limit. The last verified run was for commit `5859ea2`; post-push status for `8bbeff3` and `2b4a37f` could not be checked because this environment cannot reach GitHub's API. Resolve the billing gate in GitHub Settings → Billing & plans before relying on hosted CI.
- Production signup and authenticated acceptance remain gated until a trusted HTTPS site origin, Supabase confirmation/recovery redirects and email templates are configured, and controlled Creator and Brand accounts complete end-to-end acceptance. Apple and Google provider credentials and Brand work-email challenge delivery also need founder-owned setup.
- Domain, hosting, and account-setup steps are in [`docs/34_DOMAIN_AND_AUTH_LAUNCH_STEPS.md`](docs/34_DOMAIN_AND_AUTH_LAUNCH_STEPS.md). A purchased domain is needed before hosted signup and public beta, not for local demos or continued implementation.
- The shared `Cosign Demo` Xcode scheme and UI regression pass on iPhone 18 Pro and iPhone 17e simulators in Light and Dark. VoiceOver certification, controlled-account acceptance, Apple signing/TestFlight, and full screenshot-based design review remain open.
- Product routes that depend on unverified account setup remain disabled by default. The accountless tour is for local QA only: the iOS Release configuration defaults it off, and the web forcibly disables it in production even if its preview flag is accidentally enabled.

Hosted signup and real-account onboarding still need controlled-account acceptance. Creator Community, Circles, support/report review, contract drafts, profile editors, and rank screens are implemented locally and have hosted schema, but remain gated where provider setup, email delivery, or operator readiness is not verified. The Staff capability tables currently have no provisioned accounts.

Other launch gates include a production domain and DNS, verified Brand work email, social-provider access, push/email delivery, approved reference screenshots and logo assets, Apple Developer setup, final legal copy, and the payment processor/legal model. The current iOS bundle identifier is the placeholder `com.example.cosign`. Do not claim these are live or decide open business questions in code.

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

`db:test:campaign` runs the identity, campaign, product, and security-definer suites through migration 60, then tests signup uniqueness and concurrent application-capacity races on the disposable database. `db:test:identity` runs the smaller identity-only suite. `scripts/check-anon-api.mjs` is a read-only hosted smoke check; run it only with the intended project's URL and publishable key:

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
